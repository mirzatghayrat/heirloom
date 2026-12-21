import SwiftUI

/// Folders and files opened inside the app, from wherever they were found. They lie over the
/// page the user came from, which waits underneath as it was.
@MainActor
final class FolderDesk: ObservableObject {
    /// One folder on the way to where the user is.
    struct Level: Identifiable {
        let id = UUID()
        /// Server path, like `Family/搬家中转/网盘下载`.
        let path: String
        var items: [BrowseItem]?
        /// What a camera writes beside its photos and films; kept out of the way until asked for.
        var sides: [BrowseItem] = []
        var showsSides = false
        var error: HeirloomError?
        /// What the arrow keys stand on, and what to come back to.
        var picked: String?

        var name: String { FolderDesk.crumbs(path).last?.title ?? path }
        var bytes: Int64 { ((items ?? []) + (showsSides ? [] : sides)).reduce(0) { $0 + max(0, $1.bytes) } }

        mutating func fill(_ all: [BrowseItem]) {
            let sides = FolderDesk.sides(all)
            self.sides = FolderDesk.sorted(all.filter { sides.contains($0.name) })
            items = FolderDesk.sorted(all.filter { !sides.contains($0.name) }) + (showsSides ? self.sides : [])
        }
    }

    /// A file being looked at, among the others the arrows go through.
    struct Look: Equatable {
        let paths: [String]
        var at: Int
        var url: URL?
        var trouble: String?
        var path: String { paths[at] }
        var name: String { FolderDesk.name(path) }
    }

    /// The folders gone through, the one on screen last. Empty while none is open.
    @Published private(set) var trail: [Level] = [] { didSet { model?.showsFolder = !trail.isEmpty } }
    @Published private(set) var look: Look?
    /// How many things stand side by side, for the arrow keys. The page knows.
    var columns = 1

    private weak var model: AppModel?

    init(model: AppModel) { self.model = model }

    var level: Level? { trail.last }

    // MARK: Folders

    func open(_ path: String) {
        let path = Self.clean(path)
        guard !path.isEmpty, level?.path != path else { return }
        NSApp?.keyWindow?.makeFirstResponder(nil)
        step(to: trail + [Level(path: path)])
        read()
    }

    /// One step back; from the first folder to the page it was opened on.
    func back() { if !trail.isEmpty { step(to: trail.dropLast()) } }

    func close() {
        if look != nil { look = nil }
        if !trail.isEmpty { step(to: []) }
    }

    /// To a folder above, by its name in the path. The one just left is marked there.
    func up(to path: String) {
        guard let here = level?.path, here != path, here.hasPrefix(path + "/") else { return }
        let left = here.dropFirst(path.count + 1).split(separator: "/").first.map(String.init)
        if let known = trail.lastIndex(where: { $0.path == path }) {
            step(to: Array(trail[...known]))
            pick(left)
        } else {
            var above = Level(path: path)
            above.picked = left
            step(to: [above])
            read()
        }
    }

    func pick(_ name: String?) {
        guard let last = trail.indices.last, trail[last].picked != name else { return }
        trail[last].picked = name
    }

    /// A press on something in the folder.
    func press(_ item: BrowseItem) {
        guard let level else { return }
        pick(item.name)
        let path = Paths.join(level.path, item.name)
        if item.isDir { open(path) } else { look(at: path, among: Self.files(level)) }
    }

    func toggleSides() {
        guard let level, let items = level.items else { return }
        fill(level.id) {
            $0.showsSides.toggle()
            $0.items = $0.showsSides ? items + level.sides : items.filter { item in !level.sides.contains(item) }
        }
    }

    func retry() {
        guard let last = trail.indices.last else { return }
        trail[last].error = nil
        read()
    }

    private func step(to new: [Level]) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) { trail = new }
    }

    private func read() {
        guard let model, let level else { return }
        guard !model.isDemo, let client = model.client else {
            fill(level.id) { $0.fill(DemoDisk.files(in: level.name)) }
            return
        }
        Task {
            do {
                let listing = try await client.browse(level.path, fresh: true)
                fill(level.id) { $0.fill(listing.items); $0.error = nil }
            } catch let error as HeirloomError {
                fill(level.id) { $0.error = error }
            } catch {}
        }
    }

    /// The answer goes to the folder that asked, wherever the user is by then.
    private func fill(_ id: UUID, _ change: (inout Level) -> Void) {
        guard let at = trail.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.easeOut(duration: 0.2)) { change(&trail[at]) }
    }

    // MARK: Looking at a file

    func look(at path: String, among paths: [String]) {
        let path = Self.clean(path), all = paths.map(Self.clean)
        NSApp?.keyWindow?.makeFirstResponder(nil)
        let at = all.firstIndex(of: path)
        withAnimation(.easeOut(duration: 0.2)) { look = Look(paths: at == nil ? [path] : all, at: at ?? 0) }
        fetch()
    }

    func turn(_ by: Int) {
        guard let now = look, now.paths.indices.contains(now.at + by) else { return }
        look = Look(paths: now.paths, at: now.at + by)
        if let level, let path = look?.path, Paths.parent(path) == level.path { pick(Self.name(path)) }
        fetch()
    }

    func closeLook() { withAnimation(.easeOut(duration: 0.2)) { look = nil } }

    private func fetch() {
        guard let model, let path = look?.path else { return }
        model.withLocalURL(path, failed: { [weak self] why in
            if self?.look?.path == path { self?.look?.trouble = why }
        }) { [weak self] url in
            Task {
                // The disk is asked aside: a share that went away must not hold up the window.
                let there = await Task.detached { FileManager.default.fileExists(atPath: url.path) }.value
                guard let self, self.look?.path == path else { return }
                if there { self.look?.url = url } else { self.look?.trouble = String(localized: "这个文件不在那儿了，可能刚被挪走。") }
            }
        }
    }

    // MARK: Keys

    /// Esc. False when nothing is open here.
    func escape() -> Bool {
        if look != nil { closeLook(); return true }
        guard !trail.isEmpty else { return false }
        back()
        return true
    }

    func key(_ code: UInt16) -> Bool {
        if look != nil {
            switch code {
            case 123: turn(-1)
            case 124: turn(1)
            case 49: closeLook()
            default: return false
            }
            return true
        }
        guard let items = level?.items, !items.isEmpty else { return false }
        let at = items.firstIndex { $0.name == level?.picked }
        switch code {
        case 36, 76, 49:
            guard let at else { return false }
            press(items[at])
        case 123, 124, 125, 126:
            let step = code == 123 ? -1 : code == 124 ? 1 : code == 125 ? columns : -columns
            guard let at else { pick(items[0].name); return true }
            let next = at + step
            if items.indices.contains(next) {
                pick(items[next].name)
            } else if code == 125, at / columns < (items.count - 1) / columns {
                // Down into a last row that is shorter.
                pick(items[items.count - 1].name)
            }
        default: return false
        }
        return true
    }

    // MARK: Names and order

    struct Crumb: Equatable {
        let title: String
        let path: String
    }

    nonisolated static func crumbs(_ path: String) -> [Crumb] {
        let parts = path.split(separator: "/").map(String.init)
        return parts.indices.map { Crumb(title: Paths.displayName(parts[$0], atTop: $0 == 0), path: parts[...$0].joined(separator: "/")) }
    }

    nonisolated static func name(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }

    nonisolated static func clean(_ path: String) -> String { path.split(separator: "/").joined(separator: "/") }

    /// Folders first, then by name as the Finder sorts; what the Finder hides stays hidden.
    nonisolated static func sorted(_ items: [BrowseItem]) -> [BrowseItem] {
        items.filter { !$0.name.hasPrefix(".") }.sorted {
            $0.isDir != $1.isDir ? $0.isDir : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// The low-resolution copies, stills and notes a camera or an editor keeps under the name
    /// of the photo or film they belong to. One without its photo or film is a file like any other.
    nonisolated static func sides(_ items: [BrowseItem]) -> Set<String> {
        func stem(_ name: String) -> String { (name as NSString).deletingPathExtension.lowercased() }
        let media = items.filter { !$0.isDir && FileKind.of($0.name).isMedia }
        let names = Set(media.map { stem($0.name) } + media.map { $0.name.lowercased() })
        return Set(items.filter {
            !$0.isDir && ["lrf", "thm", "xmp", "aae"].contains(($0.name as NSString).pathExtension.lowercased()) && names.contains(stem($0.name))
        }.map(\.name))
    }

    private static func files(_ level: Level) -> [String] {
        (level.items ?? []).filter { !$0.isDir }.map { Paths.join(level.path, $0.name) }
    }
}
