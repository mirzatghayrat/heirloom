import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What kind of thing waits in Drop-off, for the chips at the top of the page.
enum DropKind: String, CaseIterable, Identifiable, Sendable {
    case media, documents, archives, installers, folders, other

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .media: "照片视频"
        case .documents: "文档"
        case .archives: "压缩包"
        case .installers: "安装包"
        case .folders: "文件夹"
        case .other: "其他"
        }
    }

    var symbol: String {
        switch self {
        case .media: "photo.on.rectangle"
        case .documents: "doc.text"
        case .archives: "doc.zipper"
        case .installers: "shippingbox"
        case .folders: "folder"
        case .other: "doc"
        }
    }

    private static let installerExts: Set<String> = ["dmg", "pkg", "mpkg", "exe", "msi", "apk", "ipa", "xapk"]
    private static let archiveExts: Set<String> = ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "iso"]
    private static let documentExts: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages",
                                                 "numbers", "key", "txt", "md", "rtf", "csv", "epub", "mobi"]

    static func of(_ item: BrowseItem) -> DropKind {
        if item.isDir { return .folders }
        let ext = (item.name as NSString).pathExtension.lowercased()
        if installerExts.contains(ext) { return .installers }
        if archiveExts.contains(ext) { return .archives }
        if documentExts.contains(ext) { return .documents }
        if FileKind.of(item.name).isMedia { return .media }
        if let type = UTType(filenameExtension: ext), type.conforms(to: .text) || type.conforms(to: .presentation)
            || type.conforms(to: .spreadsheet) { return .documents }
        return .other
    }
}

/// One move of a few things out of Drop-off, kept so it can be undone.
struct DropMove: Equatable, Sendable {
    let names: [String]
    let target: String
}

/// Where things have been put before, by kind, so the page can suggest a place.
/// Kept on this Mac only.
struct PlaceMemory: Equatable {
    private(set) var counts: [String: [String: Int]]

    init(counts: [String: [String: Int]] = [:]) { self.counts = counts }

    static func load() -> PlaceMemory {
        PlaceMemory(counts: UserDefaults.standard.dictionary(forKey: "dropOffPlaces") as? [String: [String: Int]] ?? [:])
    }

    func save() { UserDefaults.standard.set(counts, forKey: "dropOffPlaces") }

    mutating func remember(_ kind: DropKind, in target: String, times: Int = 1) {
        counts[kind.rawValue, default: [:]][target, default: 0] += times
    }

    /// The place this kind went most, once it has gone there at least twice.
    func suggestion(for kind: DropKind) -> String? {
        guard let best = counts[kind.rawValue]?.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }),
              best.value >= 2 else { return nil }
        return best.key
    }
}

/// Which of the names can move into a folder that already holds `existing`: the rest
/// would replace something, so they stay where they are.
func planMove(_ names: [String], into existing: Set<String>) -> (move: [String], blocked: [String]) {
    var move: [String] = [], blocked: [String] = []
    var taken = existing
    for name in names {
        if taken.contains(name) { blocked.append(name) } else { move.append(name); taken.insert(name) }
    }
    return (move, blocked)
}

/// The Drop-off page: what waits there, sorted by kind, with duplicates found by the
/// Mac mini, and moves into folders that ask first and never replace anything.
@MainActor
final class DropOffDesk: ObservableObject {
    @Published var items: [BrowseItem] = []
    @Published var loading = false
    @Published var kind: DropKind?
    @Published var query = ""
    @Published var selection: Set<String> = []
    /// Names in Drop-off that already exist elsewhere on the disk → where.
    @Published var duplicates: [String: [String]] = [:]
    @Published var duplicatesReady = false
    @Published var canTrash = false
    @Published var canImport = false
    /// A step waiting for a yes.
    @Published var pending: Pending?
    @Published var working = false
    @Published var lastMove: DropMove?
    @Published var places = PlaceMemory.load()
    @Published var preview: URL?

    enum Pending: Equatable {
        case move([String], to: String)
        case trash([String])
        case importPhotos([String])
    }

    private weak var model: AppModel?
    private var duplicateRetries = 0

    init(model: AppModel) { self.model = model }

    // MARK: What is shown

    var shown: [BrowseItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return items
            .filter { kind == nil || DropKind.of($0) == kind }
            .filter { q.isEmpty || $0.name.lowercased().contains(q) }
            .sorted { $0.bytes > $1.bytes }
    }

    func count(_ kind: DropKind) -> Int { items.filter { DropKind.of($0) == kind }.count }

    var totalBytes: Int64 { items.reduce(0) { $0 + max(0, $1.bytes) } }

    var selectedItems: [BrowseItem] { items.filter { selection.contains($0.name) } }

    var duplicateItems: [BrowseItem] { items.filter { duplicates[$0.name] != nil } }

    func suggestion(for item: BrowseItem) -> String? { places.suggestion(for: DropKind.of(item)) }

    static func title(of path: String) -> String {
        RemoteTree.treePath(forServerPath: path).split(separator: "/").joined(separator: " › ")
    }

    // MARK: Loading

    func load() {
        guard let model else { return }
        if model.isDemo {
            items = DemoDisk.dropOffItems
            duplicates = DemoDisk.dropOffDuplicates
            duplicatesReady = true
            return
        }
        guard let client = model.client else { return }
        loading = true
        Task {
            defer { loading = false }
            if let listing = try? await client.browse(Paths.dropOff, fresh: true) {
                items = listing.items
                model.dropOff = listing
                selection.formIntersection(Set(items.map(\.name)))
            }
            await loadDuplicates(client)
        }
    }

    private func loadDuplicates(_ client: HeirloomClient) async {
        do {
            let json = try await client.json("/api/v1/dropoff/duplicates", slow: true)
            var found: [String: [String]] = [:]
            for row in json["items"].array {
                guard let name = row["name"].string else { continue }
                let same = row["same_as"].array.compactMap(\.string)
                if !same.isEmpty { found[name] = same }
            }
            duplicates = found
            duplicatesReady = true
            // The Mac mini is still comparing some files: ask again shortly.
            if (json["pending"].int ?? 0) > 0, duplicateRetries < 6 {
                duplicateRetries += 1
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    await loadDuplicates(client)
                }
                return
            }
            duplicateRetries = 0
        } catch {
            duplicates = [:]
            duplicatesReady = false
        }
        // The trash and photo import came with the Mac mini's service 0.3.0.
        let version = (try? await client.json("/api/v1/health"))?["version"].string ?? ""
        let ready = Self.atLeast(version, "0.3.0")
        canImport = ready
        canTrash = ready
    }

    /// Whether a version like "0.3.1" is at least `minimum`, compared number by number.
    nonisolated static func atLeast(_ version: String, _ minimum: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let b = minimum.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return !version.isEmpty
    }

    // MARK: Moving

    func ask(_ step: Pending) { withAnimation(.easeOut(duration: 0.2)) { pending = step } }

    func confirm() {
        guard let step = pending, !working else { return }
        switch step {
        case .move(let names, let target): move(names, to: target, remember: true)
        case .trash(let names): trash(names)
        case .importPhotos(let names): importPhotos(names)
        }
    }

    /// Moves things out of Drop-off into a folder. Anything whose name the folder already
    /// has stays in Drop-off, and the page says which.
    func move(_ names: [String], to target: String, remember: Bool, from source: String = Paths.dropOff) {
        guard let model, let mounts = model.mounts else { return }
        working = true
        Task {
            defer { working = false; pending = nil }
            do {
                let from = try await mounts.localURL(for: source)
                let to = try await mounts.localURL(for: target)
                let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: to.path)) ?? [])
                let plan = planMove(names, into: existing)
                var moved: [String] = []
                var failed: [String] = []
                for name in plan.move {
                    do {
                        try await Task.detached {
                            try FileManager.default.moveItem(at: from.appending(path: name), to: to.appending(path: name))
                        }.value
                        moved.append(name)
                    } catch { failed.append(name) }
                }
                if remember {
                    for name in moved {
                        if let item = items.first(where: { $0.name == name }) { places.remember(DropKind.of(item), in: target) }
                    }
                    places.save()
                    lastMove = moved.isEmpty ? nil : DropMove(names: moved, target: target)
                } else {
                    lastMove = nil
                }
                selection.subtract(moved)
                var text = moved.isEmpty ? "" : String(localized: "\(moved.count) 样已经移到 \(Self.title(of: target))。")
                if !plan.blocked.isEmpty {
                    text += String(localized: " 那里已经有同名的，没有移动：\(plan.blocked.joined(separator: Format.listComma))。")
                }
                if !failed.isEmpty { text += String(localized: " 没能移动：\(failed.joined(separator: Format.listComma))。") }
                model.flash(text.trimmingCharacters(in: .whitespaces))
                load()
            } catch let e as MountError {
                model.flash(e.message)
            } catch {
                model.flash(String(localized: "没能移动：\(error.localizedDescription)"))
            }
        }
    }

    /// Puts the last move back into Drop-off, where nothing of the same name has arrived since.
    func undo() {
        guard let last = lastMove else { return }
        lastMove = nil
        move(last.names, to: Paths.dropOff, remember: false, from: last.target)
    }

    /// Makes a folder in 资料 and returns its path, or nil if it already exists or failed.
    func makeFolder(_ name: String, in parent: String = "Family") async -> String? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let model, let mounts = model.mounts, !clean.isEmpty, !clean.contains("/"), !clean.hasPrefix(".") else { return nil }
        do {
            let root = try await mounts.localURL(for: parent)
            let url = root.appending(path: clean)
            if FileManager.default.fileExists(atPath: url.path) {
                model.flash(String(localized: "已经有「\(clean)」了，直接用它。"))
                return Paths.join(parent, clean)
            }
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            return Paths.join(parent, clean)
        } catch {
            model.flash(String(localized: "没能新建「\(clean)」：\(error.localizedDescription)"))
            return nil
        }
    }

    // MARK: Trash and photos

    /// Moves things to the Mac mini's Trash, where Finder can put them back.
    private func trash(_ names: [String]) {
        guard let model, let client = model.client else { return }
        working = true
        Task {
            defer { working = false; pending = nil }
            do {
                let json = try await client.post("/api/v1/trash", ["paths": names.map { Paths.join(Paths.dropOff, $0) }])
                let failedRows = json["results"].array.filter { $0["ok"].bool != true }
                let failed = failedRows.compactMap { $0["path"].string }
                let done = names.count - failed.count
                // The Mac mini's Finder does the move; macOS asks once there whether that is allowed.
                if failedRows.contains(where: { $0["error"].string == "finder_not_allowed" }) {
                    model.flash(String(localized: "请在 Mac mini 上允许控制访达，然后再试一次。什么都没删。"))
                    load()
                    return
                }
                var text = done > 0 ? String(localized: "\(done) 样已经放进 Mac mini 的废纸篓，需要时可以在那里放回。") : ""
                if !failed.isEmpty {
                    text += String(localized: " 没能放进去：\(failed.map { ($0 as NSString).lastPathComponent }.joined(separator: Format.listComma))。")
                }
                model.flash(text)
                selection.subtract(names)
                load()
            } catch {
                model.flash((error as? HeirloomError)?.title ?? String(localized: "没能放进废纸篓"))
            }
        }
    }

    private func importPhotos(_ names: [String]) {
        guard let model, let client = model.client else { return }
        working = true
        Task {
            defer { working = false; pending = nil }
            do {
                let json = try await client.post("/api/v1/photos/import",
                                                  ["paths": names.map { Paths.join(Paths.dropOff, $0) }])
                let results = json["results"].array
                let created = results.filter { $0["status"].string == "created" }.count
                let duplicate = results.filter { $0["status"].string == "duplicate" }.count
                let failed = results.count - created - duplicate
                var text = String(localized: "\(created) 样放进了照片库")
                if duplicate > 0 { text += String(localized: "，\(duplicate) 样照片库里本来就有") }
                if failed > 0 { text += String(localized: "，\(failed) 样没成功") }
                model.flash(text + String(localized: "。原文件还在 Drop-off。"))
            } catch {
                model.flash((error as? HeirloomError)?.title ?? String(localized: "没能放进照片库"))
            }
        }
    }

    // MARK: Preview

    /// Quick Look for one thing, when its share is connected.
    func togglePreview() {
        if preview != nil { preview = nil; return }
        guard let model, selection.count == 1, let name = selection.first else { return }
        preview = model.mountedURL(Paths.join(Paths.dropOff, name))
        if preview == nil { model.flash(String(localized: "先在设置里连上共享文件夹，才能预览。")) }
    }
}
