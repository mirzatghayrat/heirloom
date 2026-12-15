import Foundation
import ScanCore

/// A made-up NAS disk, for pictures of the app that show nobody's real files.
/// Used by `--snapshot … --demo on`.
enum DemoDisk {
    static let dropOffItems: [BrowseItem] = {
        let day: TimeInterval = 86400
        func item(_ name: String, _ mb: Double, _ days: Double, dir: Bool = false) -> BrowseItem {
            BrowseItem(name: name, isDir: dir, bytes: Int64(mb * 1_048_576), modified: Date().addingTimeInterval(-days * day),
                       itemsCount: dir ? 12 : nil)
        }
        return [
            item("旅行 2019", 4_200, 2, dir: true), item("IMG_2041.HEIC", 3.1, 1), item("IMG_2042.HEIC", 2.8, 1),
            item("生日.mov", 640, 3), item("合同扫描.pdf", 2.4, 5), item("发票 2025-03.pdf", 0.3, 9),
            item("账本.xlsx", 0.8, 12), item("旧电脑备份.zip", 18_400, 20), item("照片导出.rar", 2_300, 21),
            item("Setup.dmg", 520, 30), item("读书笔记.md", 0.02, 4), item("截屏 2025-06-01.png", 1.2, 6),
        ]
    }()
    static let dropOffDuplicates: [String: [String]] = [
        "发票 2025-03.pdf": ["Family/文档/发票/发票 2025-03.pdf"],
        "IMG_2042.HEIC": ["Photos/library/admin/2025/IMG_2042.HEIC"],
    ]

    static let health = [DiskHealth(.object(["smart_passed": .bool(true), "temperature_c": .number(34),
                                             "power_on_hours": .number(1079), "reallocated_sectors": .number(0),
                                             "pending_sectors": .number(0), "udma_crc_errors": .number(0)]))]

    static let home = "/资料"

    /// A folder: bytes of its own loose files (in GB), how many there are, and what is inside.
    private struct Folder {
        var name: String
        var gb: Double
        var files: UInt32
        var inside: [Folder]

        init(_ name: String, _ gb: Double = 0, files: UInt32 = 0, _ inside: [Folder] = []) {
            self.name = name
            self.gb = gb
            self.files = files > 0 ? files : UInt32(max(1, gb * 180))
            self.inside = inside
        }

        var total: Double { gb + inside.reduce(0) { $0 + $1.total } }
    }

    private static let disk = Folder("", 0.1, [
        Folder("资料", 0.4, [
            Folder("搬家中转", 0.2, [
                Folder("网盘下载", 0.6, [
                    Folder("分享来的", 80, files: 6, [
                        Folder("绝命毒师系列", 0, [Folder("绝命毒师 (2008)", 0, [Folder("Season 1", 18.6, files: 7), Folder("Season 2", 31.0, files: 13), Folder("Season 3", 30.2, files: 13), Folder("Season 4", 30.8, files: 13), Folder("Season 5", 38.4, files: 16)]), Folder("风骚律师", 180), Folder("电影", 30)]),
                        Folder("纪录片", 0, [Folder("自然", 200), Folder("历史", 150), Folder("科学", 120), Folder("人物", 80)]),
                        Folder("动画", 0, [Folder("长篇", 160), Folder("剧场版", 130), Folder("短片", 70), Folder("儿童", 50)]),
                        Folder("老电影", 380), Folder("综艺", 290), Folder("课程", 240), Folder("音乐会", 130),
                    ]),
                    Folder("电影", 0, [Folder("4K", 1200), Folder("1080p", 700), Folder("蓝光原盘", 200)]),
                    Folder("DJI", 0, [Folder("2024-06 旅行", 48), Folder("2023 夏天", 210), Folder("航拍素材", 440)]),
                    Folder("文档备份", 111, files: 214),
                    Folder("旧电脑备份", 169),
                    Folder("Personal", 153),
                ]),
                Folder("旧移动硬盘", 2, [Folder("Movies", 1600), Folder("TV", 900), Folder("Backup", 400)]),
                Folder("相机 SSD", 1, [Folder("相机导出", 1100), Folder("工程", 700)]),
            ]),
            Folder("旧电脑归档", 3, [Folder("Documents", 210), Folder("Desktop", 120), Folder("Projects", 170)]),
            Folder("Drop-off", 1.2, files: 4),
        ]),
        Folder("照片", 0.5, [
            Folder("library", 0, [Folder("2026", 310), Folder("2025", 300), Folder("2024", 280), Folder("2023", 200), Folder("更早", 250)]),
            Folder("thumbs", 48), Folder("encoded-video", 62),
        ]),
        Folder("Media", 0.2, [Folder("data", 120), Folder("backups", 60), Folder("models", 20)]),
    ])

    private static let gigabyte = 1_000_000_000.0

    static func tree(scannedAt: Date) -> FileTree {
        var buckets: [VolumeScanner.LiveBucket] = []
        func add(_ folder: Folder, parent: Int32) {
            buckets.append(VolumeScanner.LiveBucket(parent: parent, name: folder.name,
                                                    bytes: UInt64(folder.gb * gigabyte), files: folder.files))
            let index = Int32(buckets.count - 1)
            for inner in folder.inside { add(inner, parent: index) }
        }
        add(disk, parent: -1)
        return FileTree(live: buckets, rootPath: RemoteTree.rootPath, pruneBelow: AppModel.smallestKept,
                        scannedAt: scannedAt, entryCount: 2_418_306)
    }

    /// Made-up files for a folder of files, for pictures of the file view.
    static func files(in folder: String) -> [BrowseItem] {
        let day: TimeInterval = 86_400
        let base = Date(timeIntervalSince1970: 1_750_000_000)
        if folder.hasPrefix("Season") {
            return (1...7).map { n in
                BrowseItem(name: String(format: "S01E%02d.mkv", n), isDir: false, bytes: Int64(2_400_000_000 + n * 97_000_000),
                           modified: base.addingTimeInterval(Double(n) * day), itemsCount: nil)
            }
        }
        if folder == "Drop-off" {
            return ["IMG_0412.HEIC", "IMG_0413.HEIC", "旅行.mov", "合同扫描.pdf"].enumerated().map { i, name in
                BrowseItem(name: name, isDir: false, bytes: Int64(300_000_000 / (i + 1)), modified: base, itemsCount: nil)
            }
        }
        return (1...12).map { n in
            BrowseItem(name: "DSC_\(1000 + n).JPG", isDir: false, bytes: Int64(8_000_000 + n * 310_000),
                       modified: base.addingTimeInterval(Double(n) * 3600), itemsCount: nil)
        }
    }

    /// The 20 TB disk on the Mac mini.
    static var volume: VolumeInfo {
        let total: UInt64 = 20_000_000_000_000
        let available = UInt64(total) - UInt64((disk.total + 40) * gigabyte)
        return VolumeInfo(name: "家里的盘", identifier: "demo", totalBytes: total,
                          availableBytes: available, freeBytes: available)
    }

    static var disks: [DiskSummary] {
        let main = volume
        return [
            DiskSummary(target: .nas, name: main.name, total: main.totalBytes, available: main.availableBytes),
            DiskSummary(target: ScanTarget(path: "heirloom:Mac mini 内置", isVolume: true), name: "Mac mini 内置",
                        total: 512_000_000_000, available: 412_000_000_000),
        ]
    }
}
