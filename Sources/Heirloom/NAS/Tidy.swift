import Foundation

/// Where a search on the Mac mini stands.
enum SearchState: String, Sendable {
    case none, scanning, ready

    init(_ json: JSON) { self = json.string.flatMap(SearchState.init(rawValue:)) ?? .none }
}

/// Personal photos and videos the Mac mini recognised among what was copied in,
/// from `/api/v1/photos/found`.
struct FoundPhotos: Equatable, Sendable {
    enum Kind: String, Sendable { case camera, phone, action, unsure }

    struct Group: Identifiable, Equatable, Sendable {
        let id: String
        let photos: Int
        let videos: Int
        let bytes: Int64
        let models: [String]
        let from: Int?
        let to: Int?
        let samples: [String]
        /// On a source the photo library cannot see yet.
        let waiting: Int
        /// Unrecognised files that come along because the rest of their folder is recognised.
        let along: Int

        var count: Int { photos + videos }
        var ready: Int { max(0, count - waiting) }
        /// A kind this app does not know is treated as unsure, so nothing unknown is ever picked by itself.
        var kind: Kind { Kind(rawValue: id) ?? .unsure }
    }

    var state: SearchState
    var scanID: String
    var done: Int
    var total: Int
    var sources: [String]
    var groups: [Group]
    var skippedTrashed: Int
    var skippedDuplicates: Int
    var auto: Bool
    var canConnect: Bool
    var blocked: String?
    /// Sources the photo library cannot see until the Mac mini gives it access.
    var notMounted: [String]

    init(_ json: JSON) {
        state = SearchState(json["state"])
        scanID = json["scan_id"].string ?? ""
        done = json["done"].int ?? 0
        total = json["total"].int ?? 0
        sources = json["sources"].array.compactMap(\.string)
        groups = json["groups"].array.compactMap { row in
            guard let id = row["id"].string else { return nil }
            let group = Group(id: id, photos: row["photos"].int ?? 0, videos: row["videos"].int ?? 0,
                              bytes: Int64(row["bytes"].double ?? 0), models: row["models"].array.compactMap(\.string),
                              from: row["from"].int, to: row["to"].int, samples: row["samples"].array.compactMap(\.string),
                              waiting: row["waiting"].int ?? 0, along: row["along"].int ?? 0)
            return group.count > 0 ? group : nil
        }
        skippedTrashed = json["skipped"]["trashed"].int ?? 0
        skippedDuplicates = json["skipped"]["duplicates"].int ?? 0
        auto = json["auto"].bool ?? false
        canConnect = json["can_connect"].bool ?? false
        blocked = json["blocked"].string
        notMounted = json["not_mounted"].array.compactMap(\.string)
    }
}

/// Photos and videos stored more than once, from `/api/v1/duplicates`.
struct DuplicateFiles: Equatable, Sendable {
    struct Side: Equatable, Sendable {
        let label: String
        let inLibrary: Bool
    }

    struct Group: Identifiable, Equatable, Sendable {
        let id: String
        let kind: String
        let name: String
        let files: Int
        let bytes: Int64
        let sides: [Side]
        let suggested: Int

        /// What the photo library shows never goes to the Trash: Immich would drop it, albums and all.
        func canGo(_ side: Int) -> Bool { !sides[side].inLibrary }
        /// Whether either copy may go at all.
        var hasChoice: Bool { canGo(0) || canGo(1) }
    }

    var state: SearchState
    var scanID: String
    var doneBytes: Int64
    var totalBytes: Int64
    var groups: [Group]

    init(_ json: JSON) {
        state = SearchState(json["state"])
        scanID = json["scan_id"].string ?? ""
        doneBytes = Int64(json["done_bytes"].double ?? 0)
        totalBytes = Int64(json["total_bytes"].double ?? 0)
        groups = json["groups"].array.compactMap { row in
            let sides = row["sides"].array.map {
                Side(label: $0["label"].string ?? "", inLibrary: $0["in_library"].bool ?? false)
            }
            // Two named places or nothing: a group that cannot say what stays is not offered.
            guard let id = row["id"].string, sides.count == 2, sides.allSatisfy({ !$0.label.isEmpty }),
                  let files = row["files"].int, files > 0 else { return nil }
            let suggested = row["suggested"].int ?? 0
            return Group(id: id, kind: row["kind"].string ?? "", name: row["name"].string ?? "", files: files,
                         bytes: Int64(row["bytes"].double ?? 0), sides: sides, suggested: suggested == 1 ? 1 : 0)
        }
    }
}

/// How the move of duplicates to the Trash, or back, is going, from `/api/v1/duplicates/trash`.
struct TrashRun: Equatable, Sendable {
    var state: String
    var job: String
    var restoring: Bool
    var canRestore: Bool
    var done: Int
    var total: Int
    var moved: Int
    var bytes: Int64
    var skipped: Int
    var error: String?

    init(_ json: JSON) {
        state = json["state"].string ?? "none"
        job = json["job"].string ?? ""
        restoring = json["kind"].string == "restore"
        canRestore = json["can_restore"].bool ?? false
        done = json["done"].int ?? 0
        total = json["total"].int ?? 0
        moved = json["moved"].int ?? 0
        bytes = Int64(json["bytes"].double ?? 0)
        skipped = json["skipped"].array.count
        error = json["error"].string
    }

    var running: Bool { state == "running" }
}

/// What to do with each group of duplicates: keep one side, or keep both.
struct DuplicateChoices: Equatable {
    enum Choice: Equatable { case keep(Int), both }

    private var picked: [String: Choice] = [:]

    func choice(_ group: DuplicateFiles.Group) -> Choice { picked[group.id] ?? Self.start(group) }

    /// The suggestion, unless it would throw away what the photo library shows.
    private static func start(_ group: DuplicateFiles.Group) -> Choice {
        if group.canGo(1 - group.suggested) { return .keep(group.suggested) }
        return group.canGo(group.suggested) ? .keep(1 - group.suggested) : .both
    }

    func stays(_ side: Int, in group: DuplicateFiles.Group) -> Bool {
        switch choice(group) {
        case .both: true
        case .keep(let kept): kept == side
        }
    }

    mutating func keep(_ side: Int, in group: DuplicateFiles.Group) {
        guard group.canGo(1 - side) else { return }
        picked[group.id] = .keep(side)
    }

    mutating func toggleBoth(_ group: DuplicateFiles.Group) {
        picked[group.id] = choice(group) == .both ? Self.start(group) : .both
    }

    /// The groups that lose one side, and which side they keep.
    func picks(_ groups: [DuplicateFiles.Group]) -> [(group: DuplicateFiles.Group, keep: Int)] {
        groups.compactMap { group in
            if case .keep(let side) = choice(group) { return (group, side) }
            return nil
        }
    }
}
