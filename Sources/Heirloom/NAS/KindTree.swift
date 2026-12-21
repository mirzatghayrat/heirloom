import Foundation
import ScanCore

/// What a file is, for looking at the disk by kind. The Mac mini sorts with the same lists.
enum StuffKind: Int, CaseIterable, Sendable {
    case video, photo, audio, document, backup, other

    var id: String {
        switch self {
        case .video: "video"
        case .photo: "photo"
        case .audio: "audio"
        case .document: "document"
        case .backup: "backup"
        case .other: "other"
        }
    }

    var title: String {
        switch self {
        case .video: String(localized: "视频")
        case .photo: String(localized: "照片")
        case .audio: String(localized: "音频")
        case .document: String(localized: "文档")
        case .backup: String(localized: "电脑备份")
        case .other: String(localized: "其他")
        }
    }

    private static let byEnding: [String: StuffKind] = {
        let lists: [(StuffKind, String)] = [
            (.video, "mp4 mov m4v mkv avi wmv flv f4v webm mts m2ts mpg mpeg 3gp rmvb rm vob ogv insv lrf"),
            (.photo, "jpg jpeg png heic heif gif webp tif tiff bmp avif raw dng cr2 cr3 nef arw raf rw2 orf insp"),
            (.audio, "mp3 m4a m4b aac wav flac aif aiff ogg opus wma ape caf amr"),
            (.document, "pdf doc docx pages xls xlsx numbers ppt pptx key txt md rtf rtfd csv epub mobi azw3 odt ods odp wps et dps"),
        ]
        return Dictionary(uniqueKeysWithValues: lists.flatMap { kind, all in all.split(separator: " ").map { (String($0), kind) } })
    }()

    /// By its name alone; what makes a backup is the folder it is in, which a name cannot tell.
    static func of(_ name: String, bytes: Int64) -> StuffKind {
        let ending = (name as NSString).pathExtension.lowercased()
        // A small .ts is a program's text, not a film.
        if ending == "ts" { return bytes >= 1_000_000 ? .video : .other }
        return byEnding[ending] ?? .other
    }

    /// Whether a file of a folder belongs to this kind. Where the folder decides, all of it does.
    func holds(_ item: BrowseItem, in path: String) -> Bool {
        if item.isDir || self == .backup || self == .other && path.hasPrefix("Photos/") { return true }
        return Self.of(item.name, bytes: item.bytes) == self
    }
}

/// The folder tree once more for every kind of file: `/视频/资料/搬家中转/…` holds only what is
/// video below that folder. The map draws it like any other tree.
enum KindTree {
    struct Row {
        var parent: Int
        var name: String
        var own: [(kind: StuffKind, bytes: UInt64, files: UInt32)]
    }

    /// Reads `/api/v1/tree/kinds`: rows of `[parent, name, [[kind, own_bytes, own_files], …]]`,
    /// each after its parent, the first being the root.
    static func read(_ j: JSON, pruneBelow: UInt64) throws -> FileTree {
        let kinds = j["kinds"].array.map { name in StuffKind.allCases.first { $0.id == name.string } ?? .other }
        let nodes = j["nodes"].array
        guard !nodes.isEmpty, !kinds.isEmpty else { throw HeirloomError.server(200, "bad_tree") }
        let rows = try nodes.enumerated().map { index, node in
            let cells = node.array, parent = cells.first?.int ?? -1
            guard cells.count >= 3, index == 0 ? parent == -1 : (0..<index).contains(parent) else { throw HeirloomError.server(200, "bad_tree") }
            var name = cells[1].string ?? ""
            if parent == 0, let shown = RemoteTree.displayNames[name] { name = shown }
            return Row(parent: parent, name: name, own: cells[2].array.compactMap { cell in
                let own = cell.array
                guard own.count >= 3, let kind = own[0].int, kinds.indices.contains(kind) else { return nil }
                return (kinds[kind], UInt64(max(0, own[1].double ?? 0)), UInt32(clamping: max(0, own[2].int ?? 0)))
            })
        }
        return build(rows, pruneBelow: pruneBelow, scannedAt: j["scanned_at"].string.flatMap(HeirloomTime.iso) ?? Date())
    }

    static func build(_ rows: [Row], pruneBelow: UInt64, scannedAt: Date) -> FileTree {
        var buckets = [VolumeScanner.LiveBucket(parent: -1, name: "", bytes: 0, files: 0)]
        for kind in StuffKind.allCases {
            var own = [(bytes: UInt64, files: UInt32)](repeating: (0, 0), count: rows.count)
            for (index, row) in rows.enumerated() {
                for part in row.own where part.kind == kind { own[index].bytes += part.bytes; own[index].files += part.files }
            }
            var below = own.map(\.bytes)
            for index in stride(from: rows.count - 1, through: 1, by: -1) { below[rows[index].parent] += below[index] }
            guard let all = below.first, all > 0 else { continue }
            // Only the folders that hold something of this kind.
            var place = [Int32](repeating: -1, count: rows.count)
            for (index, row) in rows.enumerated() where below[index] > 0 {
                place[index] = Int32(buckets.count)
                buckets.append(.init(parent: index == 0 ? 0 : place[row.parent], name: index == 0 ? kind.title : row.name,
                                     bytes: own[index].bytes, files: own[index].files))
            }
        }
        return FileTree(live: buckets, rootPath: RemoteTree.rootPath, pruneBelow: pruneBelow, scannedAt: scannedAt, entryCount: rows.count)
    }
}

extension HeirloomClient {
    func kinds(minBytes: UInt64) async throws -> JSON {
        try await json("/api/v1/tree/kinds?min_bytes=\(minBytes)", slow: true)
    }
}
