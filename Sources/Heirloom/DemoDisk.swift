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
            item("Road Trip 2019", 4_200, 2, dir: true), item("IMG_2041.HEIC", 3.1, 1), item("IMG_2042.HEIC", 2.8, 1),
            item("Birthday.mov", 640, 3), item("Lease Scan.pdf", 2.4, 5), item("Invoice 2025-03.pdf", 0.3, 9),
            item("Budget.xlsx", 0.8, 12), item("Old Laptop Backup.zip", 18_400, 20), item("Photo Export.rar", 2_300, 21),
            item("Setup.dmg", 520, 30), item("Reading Notes.md", 0.02, 4), item("Screenshot 2025-06-01.png", 1.2, 6),
        ]
    }()
    static let dropOffDuplicates: [String: [String]] = [
        "Invoice 2025-03.pdf": ["Family/Documents/Invoices/Invoice 2025-03.pdf"],
        "IMG_2042.HEIC": ["Photos/library/admin/2025/IMG_2042.HEIC"],
    ]

    private static func sample(_ text: String) -> JSON { (try? JSON.parse(Data(text.utf8))) ?? .null }

    static let butler = Butler(sample(##"""
    {"state":"idle","arriving":0,"asks":[
      {"id":"1","name":"Scan 2026-12.pdf","kind":"document","why":"It reads like a lease, but there’s no signature page.","choices":[
        {"id":"a","label":"文档 / Contracts","count":23,"kinds":["document"]},{"id":"b","label":"文档 / IDs","count":8,"kinds":["card"]}]},
      {"id":"2","name":"Old Laptop Desktop","count":1204,"kind":"folder","why":"1,204 files — some work, some screenshots.","choices":[
        {"id":"a","label":"Keep it whole","note":"Archived as it is","kinds":["folder"]},
        {"id":"b","label":"Sort it out","note":"Photos and documents each go home","count":30,"kinds":["photo","document","installer","photo"]}]}],
     "done":[{"id":"1","name":"212 photos and videos","place":"照片库","why":"Mostly one trip. The originals are still in Drop-off.","count":212,"kinds":["photo","photo","photo","photo","photo","video","photo","photo","photo","photo","photo"],"at":\(yesterday),"can_undo":false},
      {"id":"2","name":"3 films","place":"影音 / Films","why":"Recognised by title and year.","count":3,"kinds":["film"],"at":\(yesterday),"can_undo":true},
      {"id":"3","name":"A 24-part course","place":"影音 / Courses","why":"Kept together as a set.","count":24,"kinds":["episode"],"at":\(yesterday),"can_undo":true},
      {"id":"4","name":"16 invoices and receipts","place":"文档 / Receipts / 2026","why":"You like them by year, so they went into Receipts / 2026.","count":16,"kinds":["document"],"at":\(yesterday),"can_undo":true},
      {"id":"5","name":"5 installers","place":"归档 / Installers","why":"Kept for now. In 30 days I’ll ask if they can go.","count":5,"kinds":["installer"],"at":\(yesterday),"can_undo":true}],
     "notices":[{"id":"1","text":"Three times now you’ve put screenshots in Documents / Screenshots. Always do that?","action":"habit"},
      {"id":"2","text":"Two folders hold the same 832 photos. Clearing one frees about 11 GB.","action":"duplicates"}],
     "habits":[{"id":"1","text":"Invoices and receipts go to Documents / Receipts, by year"},{"id":"2","text":"Course videos stay together as a set"},{"id":"3","text":"Installers stay 30 days, then I ask"}],
     "settings":{"auto":true,"ai":true,"provider":"typesafe","key_set":true,"limit":5,"spent":0.4,"arslan":true}}
    """##.replacingOccurrences(of: "\\(yesterday)", with: String(Int(Date().timeIntervalSince1970) - 86_400))))

    /// After a few busy years: thousands of things in dozens of batches.
    static var crowded: Butler {
        var butler = butler
        let at = Date().addingTimeInterval(-86_400)
        func batches(_ place: String, _ kind: ThingKind, _ counts: [Int]) -> [Butler.Done] {
            counts.enumerated().map { index, count in
                Butler.Done(id: "\(place)\(index)", name: "Batch \(index + 1)", place: place, undone: false, canUndo: true, count: count, kinds: [kind], why: "",
                            at: at.addingTimeInterval(Double(-index) * 86_400))
            }
        }
        butler.done = batches("照片库", .photo, [1284, 3460, 212, 48, 2900, 16, 7, 960]) + batches("影音 / Films", .film, [3, 41, 128])
            + batches("文档 / Receipts", .document, Array(repeating: 37, count: 22)) + batches("归档 / Installers", .installer, [5, 64])
        return butler
    }

    /// The first day: nothing was put away yet, but the disk is not empty.
    static var firstDay: Butler {
        Butler(sample(##"""
        {"state":"idle","places":[{"name":"文档","count":1840,"bytes":21000000000,"kinds":["document","document","card"]},
          {"name":"照片","count":24240,"bytes":1120000000000,"kinds":["photo","photo","photo","video"]},
          {"name":"影音","count":612,"bytes":254000000000,"kinds":["film","episode","episode"]},
          {"name":"归档","count":38200,"bytes":72000000000,"kinds":["folder","installer"]}]}
        """##))
    }

    /// What the butler says to a few words in the demo. Only invoices can be found there.
    static func heard(_ words: String) -> JSON {
        let lower = words.lowercased()
        guard ["发票", "收据", "invoice", "receipt"].contains(where: lower.contains) else {
            return sample(#"{"reply":"In the demo only invoices can be found. Try “find invoices”."}"#)
        }
        let shops = ["Hardware Store", "Bookshop", "Grocer", "Furniture", "Optician", "Pharmacy", "Garage", "Pet Shop", "Internet",
                     "Electricity", "Water", "Building Fees", "Movers", "Appliance Repair", "Insurance", "Bike Shop"]
        let files = shops.enumerated().map { #"{"name":"\#($1) 2026-\#(String(format: "%02d", $0 % 12 + 1)).pdf","path":"/Documents/Receipts/2026/\#($1).pdf"}"# }
        return sample(#"{"reply":"Found 16 invoices","files":["# + files.joined(separator: ",") + "]}")
    }

    static let foundPhotos = FoundPhotos(sample(#"""
    {"state":"ready","scan_id":"demo","sources":["Old Portable Drive","Camera SSD"],"groups":[
     {"id":"camera","photos":4980,"videos":150,"bytes":4.1e10,"models":["Canon EOS 800D","Canon EOS 700D"],"from":2017,"to":2025},
     {"id":"phone","photos":3310,"videos":686,"bytes":5.2e10,"models":["iPhone 15 Pro","iPhone 13 mini"],"from":2018,"to":2024},
     {"id":"action","photos":130,"videos":206,"bytes":7.0e11,"models":["DJI Osmo Action 5 Pro"],"from":2024,"to":2025},
     {"id":"unsure","photos":112,"videos":3,"bytes":1.0e8}],
     "skipped":{"trashed":1832,"duplicates":832},"auto":false,"can_connect":true}
    """#))

    static let duplicateFiles = DuplicateFiles(sample(#"""
    {"state":"ready","scan_id":"demo","groups":[
     {"id":"a","kind":"renamed","name":"Cloud Downloads","files":13349,"bytes":5.47e11,"suggested":0,
      "sides":[{"label":"Names without (1)","in_library":true},{"label":"Names with (1)","in_library":false}]},
     {"id":"b","kind":"folders","name":"Phone Camera Roll","files":832,"bytes":1.08e10,"suggested":0,
      "sides":[{"label":"Old Portable Drive / DCIM","in_library":true},{"label":"Camera SSD / Phone 2018","in_library":false}]},
     {"id":"c","kind":"scattered","name":"","files":2513,"bytes":1.33e10,"suggested":0,
      "sides":[{"label":"The earliest copy","in_library":false},{"label":"The rest","in_library":false}]}]}
    """#))

    static let health = [DiskHealth(.object(["smart_passed": .bool(true), "temperature_c": .number(34),
                                             "power_on_hours": .number(1079), "reallocated_sectors": .number(0),
                                             "pending_sectors": .number(0), "udma_crc_errors": .number(0)]))]

    static let home = "/" + RemoteTree.familyName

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
        Folder(RemoteTree.familyName, 0.4, [
            Folder(RemoteTree.stagingName, 0.2, [
                Folder("Cloud Downloads", 0.6, [
                    Folder("Shared With Me", 80, files: 6, [
                        Folder("Series", 0, [Folder("Harbour Lights (2019)", 0, [Folder("Season 1", 18.6, files: 7), Folder("Season 2", 31.0, files: 13), Folder("Season 3", 30.2, files: 13), Folder("Season 4", 30.8, files: 13), Folder("Season 5", 38.4, files: 16)]), Folder("The Long Field", 180), Folder("Films", 30)]),
                        Folder("Documentaries", 0, [Folder("Nature", 200), Folder("History", 150), Folder("Science", 120), Folder("Portraits", 80)]),
                        Folder("Animation", 0, [Folder("Features", 160), Folder("Specials", 130), Folder("Shorts", 70), Folder("Kids", 50)]),
                        Folder("Classics", 380), Folder("Shows", 290), Folder("Courses", 240), Folder("Live Sets", 130),
                    ]),
                    Folder("Films", 0, [Folder("4K", 1200), Folder("1080p", 700), Folder("Disc Rips", 200)]),
                    Folder("Drone", 0, [Folder("2024-06 Coast Trip", 48), Folder("Summer 2023", 210), Folder("Aerials", 440)]),
                    Folder("Document Backup", 111, files: 214),
                    Folder("Laptop Backup", 169),
                    Folder("Personal", 153),
                ]),
                Folder("Old Portable Drive", 2, [Folder("Movies", 1600), Folder("TV", 900), Folder("Backup", 400)]),
                Folder("Camera SSD", 1, [Folder("Camera Exports", 1100), Folder("Projects", 700)]),
            ]),
            Folder("Old Computer Archive", 3, [Folder("Documents", 210), Folder("Desktop", 120), Folder("Projects", 170)]),
            Folder("Drop-off", 1.2, files: 4),
        ]),
        Folder(RemoteTree.photosName, 0.5, [
            Folder("library", 0, [Folder("2026", 310), Folder("2025", 300), Folder("2024", 280), Folder("2023", 200), Folder("Earlier", 250)]),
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

    /// The same disk by kind; a folder is what its name says, or what the one around it is.
    static func kinds(scannedAt: Date) -> FileTree {
        let known: [String: StuffKind] = [RemoteTree.familyName: .other, "Cloud Downloads": .video, "Live Sets": .audio, "Document Backup": .document,
                                          "Laptop Backup": .backup, "Personal": .photo, "Old Portable Drive": .video, "Backup": .backup,
                                          "Camera SSD": .video, "Camera Exports": .photo, "Old Computer Archive": .document,
                                          "Projects": .other, RemoteTree.photosName: .photo, "thumbs": .other, "encoded-video": .other, "Media": .other]
        var rows: [KindTree.Row] = []
        func add(_ folder: Folder, parent: Int, kind: StuffKind) {
            let kind = known[folder.name] ?? kind
            rows.append(.init(parent: parent, name: folder.name, own: [(kind, UInt64(folder.gb * gigabyte), folder.files)]))
            let index = rows.count - 1
            for inner in folder.inside { add(inner, parent: index, kind: kind) }
        }
        add(disk, parent: -1, kind: .other)
        return KindTree.build(rows, pruneBelow: AppModel.smallestKept, scannedAt: scannedAt)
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
            return ["IMG_0412.HEIC", "IMG_0413.HEIC", "Trip.mov", "Lease Scan.pdf"].enumerated().map { i, name in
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
        return VolumeInfo(name: "Home Disk", identifier: "demo", totalBytes: total,
                          availableBytes: available, freeBytes: available)
    }

    static var disks: [DiskSummary] {
        let main = volume
        return [
            DiskSummary(target: .nas, name: main.name, total: main.totalBytes, available: main.availableBytes),
            DiskSummary(target: ScanTarget(path: "heirloom:Mac mini Internal", isVolume: true), name: "Mac mini Internal",
                        total: 512_000_000_000, available: 412_000_000_000),
        ]
    }
}
