import SwiftUI

/// The three parts of the Drop-off page.
enum TidyTab: String, CaseIterable, Identifiable {
    case arrived, photos, duplicates

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .arrived: "刚拷进来的"
        case .photos: "认出的照片"
        case .duplicates: "重复的文件"
        }
    }
}

/// Photos recognised on the disk and files stored more than once. The Mac mini does the
/// looking; this holds what it found, what is picked, and asks before anything moves.
@MainActor
final class TidyDesk: ObservableObject {
    @Published var tab: TidyTab = .arrived
    @Published var found: FoundPhotos?
    @Published var duplicates: DuplicateFiles?
    @Published var choices = DuplicateChoices()
    @Published var run: TrashRun?
    /// Why there is nothing to show, when the Mac mini could not be asked.
    @Published var problem: HeirloomError?
    @Published var confirming = false
    @Published var working = false
    /// Groups switched on or off by hand; the rest follow their kind.
    @Published private var switched: [String: Bool] = [:]

    private weak var model: AppModel?
    private var watching: Task<Void, Never>?

    init(model: AppModel) { self.model = model }

    // MARK: What is picked

    func isOn(_ group: FoundPhotos.Group) -> Bool { switched[group.id] ?? (group.kind != .unsure) }

    func flip(_ group: FoundPhotos.Group) { switched[group.id] = !isOn(group) }

    var pickedGroups: [FoundPhotos.Group] { found?.groups.filter(isOn) ?? [] }

    /// What would be connected now: without what sits on a source the photo library cannot see yet.
    var pickedCount: Int { pickedGroups.reduce(0) { $0 + $1.ready } }

    var picks: [(group: DuplicateFiles.Group, keep: Int)] { choices.picks(duplicates?.groups ?? []) }

    var pickedFiles: Int { picks.reduce(0) { $0 + $1.group.files } }

    var pickedBytes: Int64 { picks.reduce(0) { $0 + $1.group.bytes } }

    /// The choices stay as they were asked about while the question is open.
    func keep(_ side: Int, in group: DuplicateFiles.Group) {
        if !confirming, !working { choices.keep(side, in: group) }
    }

    func toggleBoth(_ group: DuplicateFiles.Group) {
        if !confirming, !working { choices.toggleBoth(group) }
    }

    /// A new search may number its groups differently, so what was picked before does not carry over.
    func show(_ new: FoundPhotos) {
        if new.scanID != found?.scanID { switched = [:] }
        found = new
    }

    func show(_ new: DuplicateFiles) {
        if new.scanID != duplicates?.scanID {
            choices = DuplicateChoices()
            confirming = false
        }
        duplicates = new
    }

    // MARK: Loading

    /// Reads both lists, and keeps reading while the Mac mini is still working.
    func watch() {
        guard let model else { return }
        if model.isDemo {
            show(DemoDisk.foundPhotos)
            show(DemoDisk.duplicateFiles)
            return
        }
        watching?.cancel()
        watching = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, await self.read() else { return }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    func stopWatching() {
        watching?.cancel()
        watching = nil
    }

    /// True while there is more to come.
    private func read() async -> Bool {
        guard let client = model?.client else { problem = .notPaired; return false }
        do {
            let version = try await client.json("/api/v1/health")["version"].string ?? ""
            guard DropOffDesk.atLeast(version, "0.5.0") else {
                problem = .featureMissing(String(localized: "认照片和去重复"))
                return false
            }
            let photos = FoundPhotos(try await client.json("/api/v1/photos/found", slow: true))
            let copies = DuplicateFiles(try await client.json("/api/v1/duplicates", slow: true))
            let trash = TrashRun(try await client.json("/api/v1/duplicates/trash"))
            guard !Task.isCancelled else { return false }
            problem = nil
            show(photos)
            show(copies)
            report(trash)
            return photos.state == .scanning || copies.state == .scanning || run?.running == true
        } catch {
            guard !Task.isCancelled else { return false }
            problem = (error as? HeirloomError) ?? .offline
            return false
        }
    }

    /// Says how the move to the Trash ended, once, when it ends while being watched.
    /// Returns the sentence, for the tests.
    @discardableResult
    func report(_ new: TrashRun) -> String? {
        // An answer about an earlier job says nothing about the one just started.
        if let run, run.running, !run.job.isEmpty, new.job != run.job { return nil }
        let wasRunning = run?.running == true
        run = new
        guard wasRunning, !new.running else { return nil }
        let text = Self.summary(new)
        model?.flash(text)
        return text
    }

    nonisolated static func summary(_ run: TrashRun) -> String {
        if run.restoring {
            var text = String(localized: "\(Format.count(run.moved)) 个放回了原来的位置。")
            if run.skipped > 0 { text += String(localized: " \(Format.count(run.skipped)) 个没能放回，还在废纸篓里。") }
            return text
        }
        if run.error == "finder_not_allowed", run.moved == 0 {
            return String(localized: "请在 Mac mini 上允许控制访达，然后再试一次。什么都没动。")
        }
        var text = String(localized: "\(Format.count(run.moved)) 个放进了 Mac mini 的废纸篓，可以在那里放回。")
        if run.skipped > 0 { text += String(localized: " \(Format.count(run.skipped)) 个没有动，因为比对之后有变化。") }
        if run.error != nil || run.state == "stopped" { text += String(localized: " 中途停下了，剩下的没动。") }
        return text
    }

    // MARK: Asking the Mac mini

    private func send(_ path: String, _ body: [String: Any], then: @escaping (JSON) -> Void) {
        guard let model, let client = model.client, !model.isDemo, !working else { return }
        working = true
        Task {
            defer { working = false }
            do {
                then(try await client.post(path, body))
            } catch HeirloomError.server(409, _) {
                model.flash(String(localized: "硬盘上有了新变化，列表已经更新。看一眼再点。"))
            } catch {
                model.flash((error as? HeirloomError)?.title ?? String(localized: "没有成功，什么都没动"))
            }
            confirming = false
            watch()
        }
    }

    func searchPhotos() { send("/api/v1/photos/found/scan", [:]) { _ in } }

    func searchDuplicates() { send("/api/v1/duplicates/scan", [:]) { _ in } }

    func setAuto(_ on: Bool) { send("/api/v1/photos/found/auto", ["on": on]) { _ in } }

    func connect() {
        guard let found, found.canConnect, pickedCount > 0 else { return }
        send("/api/v1/photos/found/connect", ["scan_id": found.scanID, "groups": pickedGroups.map(\.id)]) { [weak self] json in
            let count = Format.count(json["connected"].int ?? 0)
            self?.model?.flash(String(localized: "\(count) 个接进了照片库，正在做缩略图，会陆续出现。"))
        }
    }

    func trash() {
        guard let duplicates, !picks.isEmpty, run?.running != true else { return }
        let body = picks.map { ["id": $0.group.id, "keep": $0.keep] as [String: Any] }
        send("/api/v1/duplicates/trash", ["scan_id": duplicates.scanID, "picks": body]) { [weak self] json in
            self?.run = TrashRun(.object(["state": .string("running"), "job": json["job"], "total": .number(Double(self?.pickedFiles ?? 0))]))
        }
    }

    /// Puts the last batch back where it came from.
    func restore() {
        guard let last = run, last.canRestore, !last.running, !last.job.isEmpty else { return }
        send("/api/v1/duplicates/restore", ["job": last.job]) { [weak self] json in
            self?.run = TrashRun(.object(["state": .string("running"), "job": json["job"], "kind": .string("restore"),
                                          "total": .number(Double(last.moved))]))
        }
    }

    func thumbnail(_ path: String) async -> NSImage? {
        guard let model, !model.isDemo, let client = model.client,
              let data = try? await client.data("/api/v1/photos/found/thumb?path=\(Paths.query(path))") else { return nil }
        return NSImage(data: data)
    }
}
