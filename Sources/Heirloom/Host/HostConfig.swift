import Foundation
import HostCore

/// The host's own settings, written by the checklist and read by the service
/// (`~/Library/Application Support/Heirloom/Host/config.json`, named by HEIRLOOM_CONFIG).
/// Folder names live only here, on the host: never in the code.
struct HostConfig: Codable, Equatable, Sendable {
    var port: Int = 8091
    /// Role ("photos", "family", "arslan") to where the volume is mounted.
    var volumes: [String: String]
    /// The folder on the family volume new files arrive in (its Drop-off is inside).
    var transferFolder: String?
    /// Where converted films go; created only after the owner confirmed it.
    var convertDir: String?

    enum CodingKeys: String, CodingKey {
        case port, volumes
        case transferFolder = "transfer_folder"
        case convertDir = "convert_dir"
    }

    static func load(_ layout: HostLayout) -> HostConfig? {
        guard let data = try? Data(contentsOf: layout.configFile) else { return nil }
        return try? JSONDecoder().decode(HostConfig.self, from: data)
    }

    func save(_ layout: HostLayout) throws {
        try FileManager.default.createDirectory(at: layout.root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: layout.configFile, options: .atomic)
    }
}

/// The volumes on this Mac that could be the big disk.
enum HostDisk {
    struct Candidate: Equatable, Hashable, Sendable {
        var name: String
        var path: String
        var capacity: Int64
    }

    static let roles = ["photos", "family", "arslan"]
    /// A volume this big, attached to this Mac, makes it look like the home host.
    static let hostSize: Int64 = 2_000_000_000_000

    /// Local volumes other than the startup disk.
    static func candidates() -> [Candidate] {
        Volume.all().filter { $0.local && $0.point.path.hasPrefix("/Volumes/") }.compactMap { v in
            let values = try? v.point.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey])
            return Candidate(name: values?.volumeName ?? v.point.lastPathComponent, path: v.point.path,
                             capacity: Int64(values?.volumeTotalCapacity ?? 0))
        }.sorted { $0.name < $1.name }
    }

    /// Role to volume, by name; a role no volume is named after is left out.
    static func guess(_ found: [Candidate]) -> [String: String] {
        var out: [String: String] = [:]
        let keys = ["photos": ["photo", "照片"], "family": ["family", "家庭"], "arslan": ["arslan"]]
        for role in roles {
            if let hit = found.first(where: { c in c.path != "/" && keys[role]!.contains { c.name.lowercased().contains($0) } }) {
                out[role] = hit.path
            }
        }
        return out
    }

    static func looksLikeHost(_ found: [Candidate]) -> Bool {
        found.contains { $0.capacity >= hostSize }
    }
}
