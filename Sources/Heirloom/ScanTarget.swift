import Foundation
import ScanCore

/// What the map shows. Heirloom has one map, the big disk on the Mac mini; the Mac mini's own
/// disk is listed for its figures only.
struct ScanTarget: Hashable, Sendable {
    let path: String
    let isVolume: Bool

    static let nas = ScanTarget(path: "heirloom:nas", isVolume: true)
}

/// The saved scans: one file per disk or folder, in the app's support folder. Only the most
/// recently used few are kept, so the folder stays small however many places are scanned.
enum ScanStore {
    static let keep = 6

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Heirloom", isDirectory: true)
    }

    static func url(for target: ScanTarget, in folder: URL = folder) -> URL {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("scan-\(stableHash(target.path)).strata")
    }

    /// Saves a scan and drops the oldest saved scans beyond `keep`.
    static func save(_ tree: FileTree, to url: URL) {
        try? TreeStore.save(tree, to: url)
        let folder = url.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let scans = files.filter { $0.lastPathComponent.hasPrefix("scan-") && $0.pathExtension == "strata" }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
        for old in scans.dropFirst(keep) where old != url {
            try? FileManager.default.removeItem(at: old)
        }
    }

    /// Opening a saved scan counts as using it, so the scans in use are the ones kept.
    static func load(from url: URL) -> FileTree? {
        guard let tree = try? TreeStore.load(from: url) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return tree
    }

    /// FNV-1a: the same path always gives the same file name, across launches.
    private static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
