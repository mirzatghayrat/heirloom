import Foundation
import ScanCore

/// The folder tree of the big disk, as the Mac mini's index has it, plus the disk figures.
struct RemoteTree: Sendable {
    let tree: FileTree
    let disk: VolumeInfo
    let otherDisks: [(name: String, total: UInt64, available: UInt64)]

    /// The root of every tree path. Paths in the tree read `/资料/搬家中转/…`.
    static let rootPath = "/"

    /// Volumes the app shows under another name. The server and the file shares keep the
    /// original names; the tree, the map and the lists use the display names.
    static let familyName = String(localized: "资料")
    static let photosName = String(localized: "照片")
    static let displayNames = ["Family": familyName, "Photos": photosName]
    static let serverNames = Dictionary(uniqueKeysWithValues: displayNames.map { ($1, $0) })
    /// The folder on the Family volume where things land before they are sorted. Its name on
    /// the disk stays; only what is shown follows the app's language.
    static let stagingServerName = "搬家中转"
    static let stagingName = String(localized: "搬家中转")

    /// A tree path (`/资料/搬家中转`) as the server path the browse API and shares use
    /// (`Family/搬家中转`).
    static func serverPath(forTreePath path: String) -> String {
        var parts = path.split(separator: "/").map(String.init)
        if let first = parts.first, let original = serverNames[first] { parts[0] = original }
        if parts.count > 1, parts[0] == "Family", parts[1] == stagingName { parts[1] = stagingServerName }
        return parts.joined(separator: "/")
    }

    static func treePath(forServerPath path: String) -> String {
        var parts = path.split(separator: "/").map(String.init)
        if parts.count > 1, parts[0] == "Family", parts[1] == stagingServerName { parts[1] = stagingName }
        if let first = parts.first, let shown = displayNames[first] { parts[0] = shown }
        return "/" + parts.joined(separator: "/")
    }

    /// Builds the tree from `/api/v1/tree`: rows of `[parent, name, own_bytes, own_files, mtime]`,
    /// each after its parent, the first being the root.
    init(_ j: JSON, pruneBelow: UInt64) throws {
        let rows = j["nodes"].array
        guard !rows.isEmpty else { throw HeirloomError.server(200, "bad_tree") }
        var buckets: [VolumeScanner.LiveBucket] = []
        buckets.reserveCapacity(rows.count)
        var family: Int32 = -2
        for (index, row) in rows.enumerated() {
            let cells = row.array
            guard cells.count >= 4 else { throw HeirloomError.server(200, "bad_tree") }
            let parent = Int32(cells[0].int ?? -1)
            guard index == 0 ? parent == -1 : (parent >= 0 && Int(parent) < index) else {
                throw HeirloomError.server(200, "bad_tree_order")
            }
            var name = cells[1].string ?? ""
            if parent == 0, name == "Family" { family = Int32(index) }
            if parent == family, name == Self.stagingServerName { name = Self.stagingName }
            if parent == 0, let shown = Self.displayNames[name] { name = shown }
            buckets.append(VolumeScanner.LiveBucket(parent: parent, name: name,
                                                    bytes: UInt64(max(0, cells[2].double ?? 0)),
                                                    files: UInt32(clamping: max(0, cells[3].int ?? 0))))
        }
        let scannedAt = j["scanned_at"].string.flatMap(HeirloomTime.iso) ?? Date()
        tree = FileTree(live: buckets, rootPath: Self.rootPath, pruneBelow: pruneBelow,
                        scannedAt: scannedAt, entryCount: rows.count)
        let d = j["disk"]
        let total = UInt64(max(0, d["total_bytes"].double ?? 0))
        let available = UInt64(max(0, d["available_bytes"].double ?? 0))
        disk = VolumeInfo(name: DriveName.friendly(model: d["model"].string, totalBytes: total) ?? d["name"].string ?? String(localized: "家里的盘"), identifier: "heirloom", totalBytes: total,
                          availableBytes: available, freeBytes: available)
        otherDisks = j["other_disks"].array.map { o in
            let total = UInt64(max(0, o["total_bytes"].double ?? 0))
            return (DriveName.friendly(model: o["model"].string, totalBytes: total) ?? o["name"].string ?? "",
                    total, UInt64(max(0, o["available_bytes"].double ?? 0)))
        }
    }
}

extension HeirloomClient {
    func tree(minBytes: UInt64) async throws -> JSON {
        // The tree may take minutes, so it waits long; first make sure the Mac mini answers
        // at all, within seconds. Away from home a ".local" name never resolves, and this is
        // also where the app switches to the Tailscale address.
        _ = try await data("/api/v1/health")
        do {
            return try await json("/api/v1/tree?min_bytes=\(minBytes)", slow: true)
        } catch HeirloomError.server(404, _) {
            throw HeirloomError.featureMissing(String(localized: "整块盘的地图"))
        }
    }
}

/// The name people know a drive by, from the model the Mac mini reads off it:
/// `ST22000NT001-3LS101` is an IronWolf Pro 22TB. Unknown models give nil, and the
/// server's own name is used.
enum DriveName {
    static func friendly(model: String?, totalBytes: UInt64) -> String? {
        guard let model = model?.trimmingCharacters(in: .whitespaces).uppercased(), !model.isEmpty else { return nil }
        let line: String?
        if model.hasPrefix("ST") {
            // ST, the capacity in GB, then two letters for the family.
            let letters = model.dropFirst(2).drop { $0.isNumber }.prefix(2)
            switch letters {
            case "NT", "NE": line = "IronWolf Pro"
            case "VN": line = "IronWolf"
            case "NM": line = "Exos"
            case "DM": line = "BarraCuda"
            case "VX": line = "SkyHawk"
            default: line = "Seagate"
            }
        } else if model.hasPrefix("WD") {
            line = model.contains("FFBX") ? "WD Red Pro" : model.contains("EFZX") || model.contains("EFPX") ? "WD Red Plus" : "WD"
        } else if model.hasPrefix("TOSHIBA") || model.hasPrefix("MG") {
            line = "Toshiba"
        } else {
            line = nil
        }
        guard let line else { return nil }
        let tb = (Double(totalBytes) / 1e12).rounded()
        return tb >= 1 ? "\(line) \(Int(tb))TB" : line
    }
}
