import Foundation

/// One entry in a folder listing from `/api/v1/browse`.
struct BrowseItem: Identifiable, Hashable, Sendable {
    let name: String
    let isDir: Bool
    let bytes: Int64
    let modified: Date?
    let itemsCount: Int?
    var id: String { name }
}

/// A folder as the Mac mini sees it. `path` is volume-relative,
/// e.g. `Family/搬家中转/网盘下载`; the empty path is the list of volumes.
struct Listing: Sendable {
    let path: String
    let name: String
    let bytes: Int64
    let scannedAt: Date?
    let items: [BrowseItem]

    init(path: String, name: String, bytes: Int64, scannedAt: Date?, items: [BrowseItem]) {
        self.path = path; self.name = name; self.bytes = bytes; self.scannedAt = scannedAt; self.items = items
    }

    init(_ j: JSON, path: String) {
        self.path = j["path"].string ?? path
        name = j["name"].string ?? (path.split(separator: "/").last.map(String.init) ?? "")
        bytes = Int64(j["bytes"].double ?? 0)
        scannedAt = j["scanned_at"].string.flatMap(HeirloomTime.local)
        items = (j["items"].array ?? []).compactMap { i in
            guard let n = i["name"].string else { return nil }
            return BrowseItem(name: n, isDir: i["kind"].string == "dir", bytes: Int64(i["bytes"].double ?? 0),
                              modified: i["modified"].string.flatMap(HeirloomTime.local),
                              itemsCount: i["items_count"].int)
        }.sorted { $0.bytes > $1.bytes }
    }
}

enum Paths {
    /// Where dragged-in files land (volume-relative).
    static let dropOff = "Family/搬家中转/Drop-off"
    /// Everything that came from old disks and clouds and still waits to be sorted.
    static let staging = "Family/搬家中转"

    static func join(_ a: String, _ b: String) -> String { a.isEmpty ? b : a + "/" + b }

    static func parent(_ p: String) -> String {
        guard let i = p.lastIndex(of: "/") else { return "" }
        return String(p[..<i])
    }

    /// What the app calls a path component. The Family volume shows as 资料.
    static func displayName(_ component: String, atTop: Bool) -> String {
        if atTop && component == "Family" { return RemoteTree.familyName }
        if atTop && component == "Photos" { return RemoteTree.photosName }
        return component
    }

    static func query(_ p: String) -> String {
        p.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? p
    }
}

extension HeirloomClient {
    func browse(_ path: String, fresh: Bool = false) async throws -> Listing {
        do {
            let j = try await json("/api/v1/browse?path=\(Paths.query(path))\(fresh ? "&fresh=1" : "")")
            return Listing(j, path: path)
        } catch HeirloomError.server(404, let code) where code != "not_found" || path.isEmpty {
            throw HeirloomError.featureMissing(String(localized: "浏览文件夹"))
        }
    }

    /// SHA-256 of files on the disk, read fresh by the Mac mini. nil = missing or not done yet.
    func hashes(_ paths: [String]) async throws -> [String: String?] {
        guard !paths.isEmpty else { return [:] }
        let q = paths.map { "path=\(Paths.query($0))" }.joined(separator: "&")
        let j: JSON
        do { j = try await json("/api/v1/files/hash?\(q)", slow: true) }
        catch HeirloomError.server(404, _) { throw HeirloomError.featureMissing(String(localized: "核对文件")) }
        var out: [String: String?] = [:]
        for p in paths { out[p] = j["hashes"][p].string }
        return out
    }
}
