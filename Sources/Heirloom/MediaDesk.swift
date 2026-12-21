import AVFoundation
import SwiftUI

/// The state behind 影音: the videos of the disk, the set that is open, the one that plays,
/// and how far each was watched.
@MainActor
final class MediaDesk: ObservableObject {
    private weak var model: AppModel?

    init(model: AppModel) {
        self.model = model
        watched = model.interactive ? (UserDefaults.standard.dictionary(forKey: Self.watchedKey) as? [String: [Double]] ?? [:]).filter { $0.value.count == 3 } : [:]
        ready = model.interactive && UserDefaults.standard.bool(forKey: Self.readyKey)
    }

    /// Whether the Mac mini can list videos.
    @Published private(set) var ready: Bool
    private static let readyKey = "mediaPage"

    func learn(version: String) {
        let can = DropOffDesk.atLeast(version, "0.9.0")
        guard can != ready else { return }
        ready = can
        UserDefaults.standard.set(can, forKey: Self.readyKey)
    }

    @Published private(set) var sets: [MediaSet] = []
    @Published private(set) var problem: HeirloomError?
    @Published private(set) var loading = false
    /// Whether the Mac mini can make copies of films macOS does not play.
    @Published private(set) var converts = false
    @Published var words = ""
    /// The set whose videos are on the page.
    @Published private(set) var openID: String?
    @Published private(set) var playing: Playing?
    @Published var showsAllHome = false
    /// Seconds watched, seconds in all, and when, by id.
    @Published private(set) var watched: [String: [Double]]
    private static let watchedKey = "mediaWatched"
    private var asked = Date.distantPast
    private var task: Task<Void, Never>?
    private var readAgain: Task<Void, Never>?

    var open: MediaSet? { openID.flatMap { id in sets.first { $0.id == id } } }

    func sets(_ kinds: MediaSet.Kind...) -> [MediaSet] {
        let words = words.trimmingCharacters(in: .whitespaces)
        return sets.filter { set in
            kinds.contains(set.kind) && (words.isEmpty || set.name.localizedStandardContains(words) || set.files.contains { $0.name.localizedStandardContains(words) })
        }
    }

    /// Films begun and not finished, the last one first.
    var begun: [(set: MediaSet, file: MediaFile)] {
        guard words.isEmpty else { return [] }
        let files = Dictionary(sets.flatMap { set in set.files.map { ($0.id, (set, $0)) } }, uniquingKeysWith: { a, _ in a })
        return watched.filter { Self.unfinished($0.value) }.sorted { $0.value[2] > $1.value[2] }.compactMap { files[$0.key] }.prefix(5).map { ($0.0, $0.1) }
    }

    /// Long enough to be worth coming back to, begun, and not at its closing titles.
    nonisolated static func unfinished(_ seen: [Double]) -> Bool { seen[1] >= 600 && seen[0] >= 60 && seen[0] < seen[1] * 0.95 }

    func share(_ file: MediaFile) -> Double? {
        guard let seen = watched[file.id], seen[1] > 0, seen[0] > 5 else { return nil }
        return min(seen[0] / seen[1], 1)
    }

    // MARK: Reading

    func appear() {
        guard let model, !model.isDemo else { if sets.isEmpty { showDemo() }; return }
        guard ready, sets.isEmpty || problem != nil || Date().timeIntervalSince(asked) > 300 else { return }
        reload()
    }

    /// The list and the first pictures are there before anybody opens the page.
    func prepare() {
        guard let model, model.interactive, !model.isDemo, ready, task == nil, sets.isEmpty, problem == nil else { return }
        reload()
        Task { [task] in
            await task?.value
            let first = sets(.home).prefix(8) + sets(.film).prefix(12)
            for set in first { _ = await model.photos.pictures.picture(at: set.cover.picturePath) }
        }
    }

    func reload() {
        guard let client = model?.client else { return }
        asked = Date()
        problem = nil
        loading = sets.isEmpty
        task?.cancel()
        task = Task {
            do {
                // About 120 KB packed: the quick session, so an unreachable Mac mini says so in seconds
                // instead of after two and a half minutes.
                let json = try await client.json("/api/v1/media")
                let sorted = await Task.detached { MediaRules.sort(json["items"].array.compactMap { MediaFile($0) }) }.value
                guard !Task.isCancelled else { return }
                converts = json["can_prepare"].bool ?? false
                loading = false
                withAnimation(sets.isEmpty ? .easeOut(duration: 0.25) : nil) { sets = sorted }
                // Copies still being made, and films the Mac mini has not looked inside yet, are
                // looked at again while the page is on screen.
                if sorted.contains(where: { $0.files.contains(where: { $0.isComing || $0.direct == nil }) }) { lookAgain() }
            } catch {
                guard !Task.isCancelled else { return }
                loading = false
                problem = error as? HeirloomError ?? .offline
            }
        }
    }

    private func lookAgain() {
        readAgain?.cancel()
        readAgain = Task {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, model?.page == .media else { return }
            reload()
        }
    }

    // MARK: Sets

    func press(_ set: MediaSet) {
        if set.files.count == 1 { play(set.files[0], in: set) } else { withAnimation(.easeOut(duration: 0.22)) { openID = set.id } }
    }

    func leaveSet() { withAnimation(.easeOut(duration: 0.22)) { openID = nil } }

    // MARK: Playing

    struct Playing {
        var files: [MediaFile]
        var at: Int
        let kind: MediaSet.Kind
        let title: String
        var player: AVPlayer?
        var trouble: String?
        var file: MediaFile { files[at] }
    }

    private let machine = PhotoPlayer()
    private var watching: (player: AVPlayer, token: Any, file: String)?
    private var ended: NSObjectProtocol?
    private var start: Task<Void, Never>?

    func play(_ file: MediaFile, in set: MediaSet) {
        NSApp?.keyWindow?.makeFirstResponder(nil)
        withAnimation(.easeOut(duration: 0.22)) {
            playing = Playing(files: set.files, at: set.files.firstIndex { $0.id == file.id } ?? 0, kind: set.kind, title: set.name)
        }
        begin()
    }

    func step(_ by: Int) {
        guard var now = playing, now.files.indices.contains(now.at + by) else { return }
        halt()
        (now.at, now.player, now.trouble) = (now.at + by, nil, nil)
        playing = now
        begin()
    }

    func close() {
        halt()
        withAnimation(.easeOut(duration: 0.22)) { playing = nil }
    }

    private func halt() {
        start?.cancel()
        remember()
        if let watching { watching.player.removeTimeObserver(watching.token) }
        if let ended { NotificationCenter.default.removeObserver(ended) }
        (watching, ended) = (nil, nil)
        machine.stop()
    }

    private func begin() {
        guard let model, let file = playing?.file, !model.isDemo, let client = model.client else { return }
        start?.cancel()
        start = Task {
            if !file.plays {
                // The list already says whether the Mac mini can convert: no waiting for an answer
                // that cannot come.
                guard converts else { playing?.trouble = Self.notInstalled(file); return }
                guard await copied(file, client) else { return }
            }
            // The connected share is quicker than asking the service piece by piece; the copy
            // the Mac mini made only the service has.
            var there: URL?
            if file.plays, file.copy != .ready, let url = model.mountedURL(file.path),
               await Volume.answers(url) { there = url }
            guard !Task.isCancelled else { return }
            if let there, await run(machine.play(file.id, file: there), file) { return }
            guard !Task.isCancelled else { return }
            machine.stop()
            if await run(machine.play(file.id, at: file.videoPath, piece: 8_000_000, client), file) { return }
            if !Task.isCancelled { playing?.trouble = String(localized: "这段没能放出来。和 Mac mini 的连接不稳时会这样，过一会儿再试；也可以在访达里找到它，用别的播放器打开。") }
        }
    }

    /// Asks for a copy macOS can play and waits until it is there.
    private func copied(_ file: MediaFile, _ client: HeirloomClient) async -> Bool {
        while !Task.isCancelled {
            do {
                let copy = MediaFile.copy(try await client.post(file.preparePath, [:]))
                guard !Task.isCancelled else { return false }
                note(copy, for: file.id)
                switch copy {
                case .ready: return true
                case .failed: playing?.trouble = String(localized: "Mac mini 没能转出来，这个文件可能是坏的。原片没有动。"); return false
                case .none: playing?.trouble = Self.notInstalled(file); return false
                default: try? await Task.sleep(for: .seconds(2))
                }
            } catch {
                guard !Task.isCancelled else { return false }
                playing?.trouble = switch error as? HeirloomError {
                case .server(507, _): String(localized: "硬盘剩得不多了，先不转。")
                case .server(404, _), .server(409, _), .server(501, _), .server(503, _), .notReady: Self.notInstalled(file)
                case let other?: other.title
                case nil: HeirloomError.offline.title
                }
                return false
            }
        }
        return false
    }

    nonisolated static func notInstalled(_ file: MediaFile) -> String {
        String(localized: "这种格式（\(file.ending.uppercased())）这台 Mac 放不了，要 Mac mini 先转一份，那边的转换还没装上。")
    }

    private func note(_ copy: MediaFile.Copy, for id: String) {
        if let at = playing?.files.firstIndex(where: { $0.id == id }) { playing?.files[at].copy = copy }
        guard let set = sets.firstIndex(where: { $0.files.contains { $0.id == id } }), let at = sets[set].files.firstIndex(where: { $0.id == id }),
              sets[set].files[at].copy != copy else { return }
        sets[set].files[at].copy = copy
    }

    /// Puts a player on the screen once it can play; false when it cannot.
    private func run(_ player: AVPlayer?, _ file: MediaFile) async -> Bool {
        guard let player, let item = player.currentItem else { return false }
        player.pause()
        let end = Date().addingTimeInterval(30)
        while item.status == .unknown, Date() < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(60)) }
        guard !Task.isCancelled, item.status == .readyToPlay, playing?.file.id == file.id else { return false }
        if let seen = watched[file.id], seen[0] > 20, seen[0] < seen[1] * 0.95 {
            _ = await player.seek(to: CMTime(seconds: seen[0], preferredTimescale: 600), toleranceBefore: .init(seconds: 2, preferredTimescale: 600), toleranceAfter: .zero)
        }
        guard !Task.isCancelled else { return false }
        withAnimation(.easeOut(duration: 0.2)) { playing?.player = player }
        player.play()
        let token = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 600), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.remember() }
        }
        watching = (player, token, file.id)
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let now = self.playing else { return }
                self.remember()
                if now.kind == .show || now.kind == .course { self.step(1) }
            }
        }
        return true
    }

    private func remember() {
        guard let watching, let item = watching.player.currentItem else { return }
        let at = watching.player.currentTime().seconds, whole = item.duration.seconds
        guard at.isFinite, whole.isFinite, whole > 0 else { return }
        watch(watching.file, at: at, of: whole)
    }

    func watch(_ id: String, at: Double, of whole: Double) {
        watched[id] = [at, whole, Date().timeIntervalSince1970]
        // The oldest go first; nobody comes back to the 500th film.
        if watched.count > 500, let oldest = watched.min(by: { $0.value[2] < $1.value[2] })?.key { watched[oldest] = nil }
        if model?.interactive == true, model?.isDemo != true { UserDefaults.standard.set(watched, forKey: Self.watchedKey) }
    }

    // MARK: Keys

    func key(_ code: UInt16) -> Bool {
        guard let now = playing else { return false }
        switch code {
        case 49: if let player = now.player { player.timeControlStatus == .paused ? player.play() : player.pause() }
        case 123: skip(-10)
        case 124: skip(10)
        default: return false
        }
        return true
    }

    private func skip(_ seconds: Double) {
        guard let player = playing?.player else { return }
        player.seek(to: CMTime(seconds: max(0, player.currentTime().seconds + seconds), preferredTimescale: 600))
    }

    /// Esc: the film, the set, the search; false when there is nothing left to leave.
    func escape() -> Bool {
        if playing != nil { close() } else if openID != nil { leaveSet() } else if !words.isEmpty { words = "" } else { return false }
        return true
    }

    // MARK: Made up

    func showDemo(_ files: [MediaFile] = DemoMedia.files) {
        ready = true
        converts = true
        sets = MediaRules.sort(files)
        watched = DemoMedia.watched
    }

    func openDemo(_ title: String) { openID = sets.first { $0.name == title }?.id }
    func playDemo(_ title: String) {
        guard let set = sets.first(where: { $0.name == title }) else { return }
        playing = Playing(files: set.files, at: 0, kind: set.kind, title: set.name)
    }
}

extension MediaFile {
    var isComing: Bool { switch copy { case .waiting, .preparing: true; default: false } }
}

/// Made-up videos, for pictures of the app that show nobody's real ones.
enum DemoMedia {
    static let files: [MediaFile] = {
        var number = 0
        func make(_ path: String, _ seconds: Double, _ gigabytes: Double, taken: PhotoDay? = nil, direct: Bool = true, copy: MediaFile.Copy = .none) -> MediaFile {
            number += 1
            return MediaFile(id: String(format: "%016x", number), path: "Family/Moving In/" + path, bytes: Int64(gigabytes * 1e9), taken: taken,
                             seconds: seconds, width: 1920, height: 1080, direct: direct, copy: copy)
        }
        var all: [MediaFile] = []
        for day in 1...14 { all.append(make(String(format: "Camera/DJI_001/DJI_202508%02d101500_%04d_D.MP4", day + 10, day), Double(40 + day * 37 % 200), 1.2)) }
        for at in 1...9 { all.append(make("Camera/100CANON/MVI_\(2100 + at).MP4", Double(30 + at * 29), 0.8, taken: PhotoDay(2018, 7, at * 3))) }
        for at in 1...6 { all.append(make("Camera/Beach Wedding/\(at).mp4", 1800, 5, taken: PhotoDay(2024, 10, 2))) }
        for at in 1...31 { all.append(make(String(format: "Old Phone/VID201906%02d120000.mp4", at % 28 + 1), 20, 0.1)) }
        for at in 1...5 { all.append(make("Old Phone/IMG_\(4000 + at).MOV", 25, 0.1, taken: PhotoDay(2022, 3, at))) }
        let films: [(String, Bool, MediaFile.Copy)] = [
            ("North of the Snowline.2021.BD.1080p.mkv", false, .ready), ("Letters from the Lighthouse.2019.BD.1080p.mkv", false, .none),
            ("The Seventh Summer.2016.HD.rmvb", false, .preparing(0.42)), ("The Ferry.2023.WEB-DL.1080p.mp4", true, .none),
            ("Long Wind.2008.BD.720p.mkv", false, .waiting), ("A Bell on the Steppe.2014.1080p.mp4", true, .none), ("Distant Hills.2011.BD.1080p.mkv", false, .ready),
        ]
        for (name, direct, copy) in films { all.append(make("Downloads/Films/" + name, 6600, 2.1, direct: direct, copy: copy)) }
        for at in 1...8 { all.append(make(String(format: "Downloads/Harbour.Lights.S01E%02d.1080p.mkv", at), 2700, 1.1)) }
        for at in 1...24 { all.append(make("Courses/Photography Course/\(at) Light.mp4", 900, 0.2)) }
        for at in 1...3 { all.append(make("Screen Recordings/Captures/Demo \(at).mp4", 300, 0.1)) }
        return all
    }()

    static let watched: [String: [Double]] = {
        let film = files.first { $0.name.hasPrefix("North of") }!, part = files.first { $0.name.contains("S01E03") }!, lesson = files.first { $0.name.hasPrefix("5 Light") }!
        return [film.id: [2520, 6600, 30], part.id: [1900, 2700, 20], lesson.id: [300, 900, 10]]
    }()

    static func look(_ file: MediaFile) -> Int { (Int(file.id.suffix(4), radix: 16) ?? 0) * 5 % 8 }
}
