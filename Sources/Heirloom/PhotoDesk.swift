import AppKit
import SwiftUI

/// The state behind 照片: which photos are on the page, where in time it starts, what was
/// searched for, and the one that is open.
@MainActor
final class PhotoDesk: ObservableObject {
    private weak var model: AppModel?
    let pictures: PictureStore

    init(model: AppModel) {
        self.model = model
        pictures = PictureStore(model: model)
        ready = model.interactive && UserDefaults.standard.bool(forKey: Self.readyKey)
    }

    /// Whether the Mac mini can list photos. Until it can, 照片 is Immich's own page.
    @Published private(set) var ready: Bool
    private static let readyKey = "photosPage"

    /// Told by every reading of the Mac mini's state.
    func learn(version: String) {
        let can = DropOffDesk.atLeast(version, "0.7.0")
        guard can != ready else { return }
        model?.objectWillChange.send()
        ready = can
        UserDefaults.standard.set(can, forKey: Self.readyKey)
    }

    @Published private(set) var months: [PhotoMonth] = []
    @Published private(set) var lines: [PhotoWall.Line] = []
    @Published private(set) var cards: [PhotoCard] = []
    @Published private(set) var problem: HeirloomError?
    @Published private(set) var loading = false
    /// The year the page starts at; nil for the newest photos.
    @Published private(set) var year: Int?
    /// Counts up whenever the page starts somewhere else, so that it starts at its top.
    @Published private(set) var start = 0
    @Published var words = ""
    /// What the photos on the page were searched for; nil for the timeline.
    @Published private(set) var searched: String?
    @Published var open: OpenPhoto?

    /// The line at the top of the page, to come back to.
    var top: String?
    /// What is on the screen now. With the first line in sight the page is at its top, and
    /// starts there again with the cards above it.
    func see(_ ids: [String]) {
        let seen = Set(ids)
        guard let at = lines.firstIndex(where: { seen.contains($0.id) }) else { return }
        top = at == 0 ? nil : lines[at].id
    }
    /// The timeline as it was left for a search.
    private struct Left { let year: Int?, photos: [LibraryPhoto], pieces: [[LibraryPhoto]], next: Int, top: String? }
    private var left: Left?
    private var photos: [LibraryPhoto] = []
    private var pieces: [[LibraryPhoto]] = []
    private var next = 0
    private var nextPage: Int?
    private var width = 0.0
    private var task: Task<Void, Never>?
    private var looking: Task<Void, Never>?
    private var asked = Date.distantPast
    /// The months the page on screen was made from.
    private var shown: [PhotoMonth] = []

    var total: Int { months.reduce(0) { $0 + $1.count } }
    var years: [(year: Int, count: Int)] {
        months.reduce(into: []) { years, month in
            if years.last?.year == month.year { years[years.count - 1].count += month.count } else { years.append((month.year, month.count)) }
        }
    }
    var hasMore: Bool { searched == nil ? next < months.count : nextPage != nil }
    /// Near the end of what is here: the next photos are asked for before the page runs out.
    var trigger: String? { hasMore ? lines.dropLast(min(8, max(lines.count - 1, 0))).last?.id : nil }

    // MARK: Coming and going

    func appear() {
        guard let model, model.interactive || model.isDemo else { return }
        if model.isDemo {
            if months.isEmpty { showDemo() }
            return
        }
        // Already on its way, from before the page was opened.
        if loading, task != nil { return }
        // Photos taken since the last visit, without moving a page the user is in the middle of.
        guard months.isEmpty || problem != nil || Date().timeIntervalSince(asked) > 300, open == nil, searched == nil, year == nil else { return }
        reload()
    }

    /// Gets the newest photos ready before anybody opens the page, so it is there at once.
    func prepare() {
        guard let model, model.interactive, !model.isDemo, ready, task == nil, months.isEmpty, problem == nil else { return }
        reload()
        Task { [task] in
            await task?.value
            for photo in photos.prefix(24) { _ = await pictures.picture(photo, .small) }
        }
    }

    func reload() {
        asked = Date()
        if searched != nil { search(); return }
        problem = nil
        loading = lines.isEmpty
        task?.cancel()
        task = Task {
            do {
                guard let client = model?.client else { loading = false; return }
                let fresh = try await client.json("/api/v1/photos/timeline", slow: true)["months"].array.compactMap(PhotoMonth.init)
                guard !Task.isCancelled else { return }
                if fresh != months || cards.isEmpty { months = fresh; loadCards(client) }
                model?.butler.recount()
                if fresh != shown || photos.isEmpty {
                    shown = fresh
                    begin(at: year)
                    await fetch()
                }
                guard !Task.isCancelled else { return }
                loading = false
            } catch { fail(error) }
        }
    }

    private func fail(_ error: Error) {
        guard !Task.isCancelled else { return }
        loading = false
        problem = error as? HeirloomError ?? .offline
    }

    // MARK: The timeline

    /// Starts the page at a year, or at the newest photos. From there it only ever grows
    /// downwards, so nothing that is being looked at moves.
    func go(to year: Int?) {
        words = ""
        searched = nil
        problem = nil
        left = nil
        if model?.isDemo == true { showDemo(); return }
        loading = true
        task?.cancel()
        begin(at: year)
        task = Task {
            await fetch()
            if !Task.isCancelled { loading = false }
        }
    }

    private func begin(at year: Int?) {
        self.year = year == months.first?.year ? nil : year
        next = months.firstIndex { $0.year == year } ?? 0
        photos = []
        pieces = []
        lines = []
        top = nil
        start += 1
    }

    /// After something went wrong: the page again, or just what was missing at its end.
    func retry() {
        guard !lines.isEmpty else { reload(); return }
        problem = nil
        more()
    }

    func more() {
        guard hasMore, !loading, problem == nil else { return }
        loading = true
        task = Task {
            await fetch()
            if !Task.isCancelled { loading = false }
        }
    }

    /// Whole months at a time, until there is enough to scroll through for a while.
    private func fetch() async {
        do {
            guard let client = model?.client else { return }
            if searched != nil { try await fetchFound(client); return }
            var added = 0
            while added < 150, next < months.count {
                let month = months[next]
                let new = LibraryPhoto.list(try await client.json("/api/v1/photos/timeline/month?month=\(month.key)", slow: true))
                guard !Task.isCancelled else { return }
                next += 1
                added += new.count
                add(new)
            }
        } catch { fail(error) }
    }

    private func add(_ new: [LibraryPhoto]) {
        guard !new.isEmpty else { return }
        photos += new
        pieces.append(new)
        if searched == nil { lines += PhotoWall.lines(new, width: width) } else { arrange() }
    }

    func fit(_ width: Double) {
        guard abs(width - self.width) > 0.5 else { return }
        self.width = width
        arrange()
    }

    private func arrange() {
        lines = searched == nil ? pieces.flatMap { PhotoWall.lines($0, width: width) } : PhotoWall.rows(photos, width: width).map(PhotoWall.Line.row)
    }

    // MARK: Searching

    func search() {
        let asking = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asking.isEmpty else { clearSearch(); return }
        if model?.isDemo == true { showDemo(searching: asking); return }
        task?.cancel()
        if searched == nil, !lines.isEmpty { left = Left(year: year, photos: photos, pieces: pieces, next: next, top: top) }
        begin(at: nil)
        searched = asking
        nextPage = 1
        problem = nil
        loading = true
        task = Task {
            await fetch()
            if !Task.isCancelled { loading = false }
        }
    }

    func clearSearch() {
        words = ""
        guard searched != nil else { return }
        if model?.isDemo == true { showDemo(); return }
        guard let left else { go(to: nil); return }
        // Back to where the search was started from, without asking for anything again.
        self.left = nil
        task?.cancel()
        loading = false
        problem = nil
        searched = nil
        year = left.year
        photos = left.photos
        pieces = left.pieces
        next = left.next
        top = left.top
        arrange()
        start += 1
    }

    private func fetchFound(_ client: HeirloomClient) async throws {
        guard let words = searched, let page = nextPage else { return }
        let json = try await client.json("/api/v1/photos/search?q=\(Paths.query(words))&page=\(page)", slow: true)
        guard !Task.isCancelled else { return }
        nextPage = json["next"].int.flatMap { $0 > page ? $0 : nil }
        let known = Set(photos.map(\.id))
        add(LibraryPhoto.list(json).filter { !known.contains($0.id) })
    }

    // MARK: Looking back

    /// 历年今天 when there is one, and two years to go back to; other years every day.
    private func loadCards(_ client: HeirloomClient) {
        looking?.cancel()
        looking = Task {
            let ago = ((try? await client.json("/api/v1/photos/onthisday", slow: true))?["years"].array ?? []).compactMap(PhotoYearAgo.init)
            guard !Task.isCancelled else { return }
            var new: [PhotoCard] = []
            if var today = PhotoCard(ago) {
                today.cover = await pictures.clearest(Self.covers(today.photos)) ?? today.cover
                new.append(today)
            }
            for year in Self.picks(from: years.map(\.year), on: .today, wanted: 3 - new.count) {
                let biggest = months.filter { $0.year == year }.max { $0.count < $1.count }
                guard let biggest, let json = try? await client.json("/api/v1/photos/timeline/month?month=\(biggest.key)", slow: true),
                      !Task.isCancelled, case let all = LibraryPhoto.list(json), let first = Self.cover(all) else { continue }
                let cover = await pictures.clearest(Self.covers(all)) ?? first
                new.append(PhotoCard(kind: .year(year, count: years.first { $0.year == year }?.count ?? 0), cover: cover))
            }
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) { cards = new }
        }
    }

    /// Different years each day, the same ones all day. This year is on the page anyway.
    nonisolated static func picks(from years: [Int], on day: PhotoDay, wanted: Int) -> [Int] {
        let past = years.filter { $0 < day.year && $0 != PhotoDay.unknownYear }
        guard !past.isEmpty, wanted > 0 else { return [] }
        let turn = (day.year * 372 + day.month * 31 + day.day) * wanted
        return (0..<min(wanted, past.count)).map { past[(turn + $0) % past.count] }
    }

    /// A lying photo fills a card best; a video only when there is nothing else.
    nonisolated static func cover(_ photos: [LibraryPhoto]) -> LibraryPhoto? {
        photos.first { !$0.isVideo && (1.2...2.2).contains($0.ratio) } ?? photos.first { !$0.isVideo } ?? photos.first
    }

    /// A few to choose a cover from, the likeliest first.
    nonisolated static func covers(_ photos: [LibraryPhoto]) -> [LibraryPhoto] {
        func place(_ photo: LibraryPhoto) -> Int { ((1.2...2.2).contains(photo.ratio) ? 0 : 2) + (photo.isVideo ? 1 : 0) }
        return Array((0...3).flatMap { wanted in photos.filter { place($0) == wanted }.prefix(8) }.prefix(16))
    }

    func press(_ card: PhotoCard, from frame: CGRect) {
        switch card.kind {
        case .today:
            // The one that was pressed opens; the others are to both sides of it.
            guard !card.photos.isEmpty else { return }
            let at = card.photos.firstIndex { $0.id == card.cover.id }
            open = OpenPhoto(photos: card.photos, at: at ?? 0, from: at == nil ? nil : frame)
        case .year(let year, _): go(to: year)
        }
    }

    // MARK: One photo

    func show(_ photo: LibraryPhoto, from frame: CGRect) {
        guard let at = photos.firstIndex(of: photo) else { return }
        open = OpenPhoto(photos: photos, at: at, from: frame)
    }

    func step(_ by: Int) {
        guard var open, !open.closing else { return }
        // The photos run on past what was loaded when this one was opened.
        let onPage = photos.count >= open.photos.count && photos.prefix(open.photos.count).elementsEqual(open.photos)
        if onPage { open.photos = photos }
        if open.photos.indices.contains(open.at + by) {
            open.at += by
            open.from = nil
            self.open = open
        }
        if onPage, open.at > open.photos.count - 12 { more() }
    }

    func close() { open?.closing = true }

    /// True when the key was for this page.
    func key(_ code: UInt16) -> Bool {
        guard let open else { return false }
        switch code {
        case 123: step(-1)
        case 124: step(1)
        case 49: if open.photo.isVideo { open.player.toggle() } else { close() }
        default: return false
        }
        return true
    }

    /// Esc: the photo, then the search, then an earlier year; false when there is nothing left to leave.
    func escape() -> Bool {
        if open != nil { close() }
        else if searched != nil || !words.isEmpty { clearSearch() }
        else if year != nil { go(to: nil) }
        else { return false }
        return true
    }

    // MARK: Made up

    func showDemo(searching: String? = nil) {
        ready = true
        let demo = DemoPhotos.all
        months = DemoPhotos.months
        searched = searching
        next = months.count
        photos = searching == nil ? demo : searching == "找不到" ? [] : Array(demo.prefix(14))
        pieces = [photos]
        start += 1
        arrange()
        cards = [PhotoCard(DemoPhotos.yearsAgo)].compactMap { $0 } + DemoPhotos.years
    }

    func openDemo(_ at: Int) { open = OpenPhoto(photos: photos, at: min(at, photos.count - 1)) }
}

/// One of the pictures at the top of the page.
struct PhotoCard: Identifiable, Hashable {
    enum Kind: Hashable { case today(years: Int), year(Int, count: Int) }
    let kind: Kind
    var cover: LibraryPhoto
    var photos: [LibraryPhoto] = []
    var id: Kind { kind }

    init(kind: Kind, cover: LibraryPhoto) { (self.kind, self.cover) = (kind, cover) }

    /// 历年今天, from the newest year back; nil without any.
    init?(_ ago: [PhotoYearAgo]) {
        photos = ago.sorted { $0.year > $1.year }.flatMap(\.photos)
        guard let cover = PhotoDesk.cover(photos) else { return nil }
        self.cover = cover
        kind = .today(years: ago.count)
    }
}

/// The photo that is open, among the ones it can be paged through.
@MainActor
struct OpenPhoto {
    var photos: [LibraryPhoto]
    var at: Int
    /// Where on the page it was pressed, to grow from and shrink back to; nil once paged on.
    var from: CGRect?
    var closing = false
    let player = PhotoPlayer()
    var photo: LibraryPhoto { photos[at] }
}
