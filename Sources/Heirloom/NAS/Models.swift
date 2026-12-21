import Foundation

// Typed views over the Heirloom service's JSON. Every field is optional so a
// missing or renamed field shows as "—" instead of breaking the screen.

/// One node of the storage tree: a top-level category or a folder inside it.
struct StorageNode: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let key: String?
    let bytes: Double
    let children: [StorageNode]

    init(_ j: JSON, parentID: String = "") {
        name = j["name"].string ?? "—"
        key = j["key"].string
        bytes = j["bytes"].double ?? 0
        id = parentID.isEmpty ? (key ?? name) : parentID + "/" + name
        let ownID = id
        children = j["children"].array.map { StorageNode($0, parentID: ownID) }
    }

    init(id: String, name: String, key: String?, bytes: Double, children: [StorageNode]) {
        self.id = id; self.name = name; self.key = key; self.bytes = bytes; self.children = children
    }

    /// The category key this node belongs to (the first path segment).
    var rootKey: String { String(id.split(separator: "/").first ?? "") }
}

struct Status: Sendable {
    let updated: Date?
    let updatedText: String?
    let scanSeconds: Int?
    /// How often the Mac mini counts the whole disk, when the next count is, and whether one runs now.
    let indexInterval: Double?
    let nextIndexAt: Date?
    let indexRunning: Bool
    let diskTotal: Double?
    let diskUsed: Double?
    let freeGeneral: Double?
    let photoReserveLeft: Double?
    let categories: [StorageNode]
    let photoItems: Int?
    let photoPeople: Int?
    let photoNamed: Int?
    let lastUpload: Date?
    let servicesTotal: Int?
    let servicesUp: Int?
    let servicesDown: [String]
    let aliyunBytes: Double?
    let aliyunTarget: Double?
    let aliyunRate: Double?
    let backupConfigured: Bool?

    init(_ j: JSON) {
        updatedText = j["updated"].string
        updated = HeirloomTime.local(updatedText)
        scanSeconds = j["scan_seconds"].int
        indexInterval = j["index_interval_s"].double
        nextIndexAt = HeirloomTime.local(j["next_index_at"].string)
        indexRunning = j["index_running"].bool ?? false
        let d = j["disk"]
        diskTotal = d["total"].double
        diskUsed = d["used"].double
        freeGeneral = d["free_general"].double
        photoReserveLeft = d["photo_reserve_left"].double
        categories = j["categories"].array.map { StorageNode($0) }
        let p = j["photos"]
        photoItems = p["items"].int
        photoPeople = p["people"].int
        photoNamed = p["named"].int
        lastUpload = HeirloomTime.local(p["last_upload"].string)
        let s = j["services"]
        servicesTotal = s["total"].int
        servicesUp = s["up"].int
        servicesDown = s["down"].array.compactMap { $0.string ?? $0["name"].string }
        let a = j["aliyun"]
        aliyunBytes = a["bytes"].double
        aliyunTarget = a["target"].double
        aliyunRate = a["rate"].double
        backupConfigured = j["backup"]["configured"].bool
    }

    func category(_ key: String) -> StorageNode? { categories.first { $0.key == key } }
}

enum MigrationState: String, Sendable {
    case done, downloading, copied, locked, notSet = "not_set", unknown
}

struct MigrationSource: Identifiable, Sendable {
    let id: String
    let name: String
    let kind: String
    let state: MigrationState
    let bytes: Double?
    let files: Int?
    let verified: Bool
    let note: String?
    let targetBytes: Double?
    /// True when the total is only someone's guess: then there is no honest percentage.
    let targetIsEstimate: Bool
    let rate: Double?
    /// How long the average speed is measured over, in seconds.
    let rateWindow: Double?

    init(_ j: JSON) {
        id = j["id"].string ?? UUID().uuidString
        name = j["name"].string ?? "—"
        kind = j["kind"].string ?? ""
        state = MigrationState(rawValue: j["state"].string ?? "") ?? .unknown
        bytes = j["bytes"].double
        files = j["files"].int
        verified = j["verified"].bool ?? false
        note = j["note"].string
        targetBytes = j["target_bytes"].double
        targetIsEstimate = j["target_is_estimate"].bool ?? false
        rate = j["rate_bytes_per_s"].double
        rateWindow = j["rate_window_s"].double
    }

    var progress: Double? {
        guard let b = bytes, let t = targetBytes, t > 0 else { return nil }
        return min(1, b / t)
    }
}

struct Migrations: Sendable {
    let updated: Date?
    let sources: [MigrationSource]
    init(_ j: JSON) {
        updated = HeirloomTime.local(j["updated"].string)
        sources = j["sources"].array.map { MigrationSource($0) }
    }
}

struct PhotoSummary: Sendable {
    let images: Int?
    let videos: Int?
    let total: Int?
    let people: Int?
    let named: Int?
    let lastUpload: Date?
    init(_ j: JSON) {
        images = j["images"].int
        videos = j["videos"].int
        total = j["total"].int
        people = j["people"].int
        named = j["named"].int
        lastUpload = HeirloomTime.local(j["last_upload"].string)
    }
}

struct Person: Identifiable, Sendable {
    let id: String
    let name: String
    let thumbnail: String?
    init(_ j: JSON) {
        id = j["id"].string ?? UUID().uuidString
        name = j["name"].string ?? ""
        thumbnail = j["thumbnail"].string
    }
}

struct RecentAsset: Identifiable, Sendable {
    let id: String
    let isVideo: Bool
    let takenAt: Date?
    let takenAtRaw: String?
    let thumbnail: String?
    init(_ j: JSON) {
        id = j["id"].string ?? UUID().uuidString
        takenAtRaw = j["taken_at"].string
        isVideo = (j["type"].string ?? "").uppercased() == "VIDEO"
        takenAt = HeirloomTime.iso(j["taken_at"].string)
        thumbnail = j["thumbnail"].string
    }
    var previewPath: String { "/api/v1/photos/assets/\(id)/thumbnail?size=preview" }
    /// How the butler's page names it among the files on the disk.
    var butlerPreview: String { Self.mark + id }
    private static let mark = "immich:"

    /// Where the small picture is for such a name; nil when it is something else.
    static func smallPath(_ preview: String) -> String? {
        guard let id = preview.after(mark).flatMap(UUID.init(uuidString:)) else { return nil }
        return "/api/v1/photos/assets/\(id.uuidString.lowercased())/thumbnail?size=thumbnail"
    }
}

struct ButlerKey: Identifiable, Sendable {
    let id: String
    let name: String
    let access: String
    let detail: String?
    init(_ j: JSON) {
        id = j["id"].string ?? UUID().uuidString
        name = j["name"].string ?? "—"
        access = j["access"].string ?? ""
        detail = j["detail"].string
    }

    var accessLabel: String {
        switch access {
        case "read_write": String(localized: "可读可写")
        case "read_only": String(localized: "只能看")
        case "add_only": String(localized: "只能添加")
        case "ask_every_time": String(localized: "每次问你")
        default: access
        }
    }
}

struct ButlerPermissions: Sendable {
    let enabled: Bool
    let note: String?
    let keys: [ButlerKey]
    init(_ j: JSON) {
        enabled = j["enabled"].bool ?? false
        note = j["note"].string
        keys = j["keys"].array.map { ButlerKey($0) }
    }
}

/// Time parsing for the two formats the service uses.
enum HeirloomTime {
    /// "YYYY-MM-DD HH:MM" in the server's local time. The server and this Mac
    /// are in the same home, so the Mac's own time zone is used.
    static func local(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        for fmt in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd HH:mm:ss"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return iso(s)
    }

    static func iso(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}
