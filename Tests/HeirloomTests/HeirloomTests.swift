import Foundation
import Testing
import ScanCore
@testable import Heirloom

/// A pretend home folder inside the project's temporary directory.
private struct Home {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")
    }

    func write(_ path: String, bytes: Int) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, bytes) }
        try data.write(to: url)
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }

    func catalog() -> MapCatalog {
        var options = VolumeScanner.Options()
        options.threads = 2
        options.retention = .aggregated(smallFileBytes: 1_000_000)
        let scanner = VolumeScanner(options: options)
        _ = scanner.scan(root: root.path)
        return MapCatalog(tree: FileTree(scanner: scanner, rootPath: root.path, pruneBelow: 1_000_000), volume: nil)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Test func onlyTheNewestScansAreKept() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for age in 1...8 {
        let url = folder.appendingPathComponent("scan-old\(age).strata")
        try Data("x".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -Double(age) * 3600)], ofItemAtPath: url.path)
    }
    let home = try Home()
    defer { home.remove() }
    try home.write("a.bin", bytes: 1_500_000)
    let fresh = folder.appendingPathComponent("scan-new.strata")
    ScanStore.save(home.catalog().tree, to: fresh)

    let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    #expect(left.count == ScanStore.keep)
    #expect(left.contains("scan-new.strata"))
    #expect(!left.contains("scan-old8.strata"))
    #expect(ScanStore.load(from: fresh) != nil)
}

@Test func aScanInProgressShowsWhatIsNotReachedYet() throws {
    let tree = FileTree(live: [VolumeScanner.LiveBucket(parent: -1, name: "", bytes: 5_000_000, files: 3)],
                        rootPath: RemoteTree.rootPath, pruneBelow: 1_000_000)
    let volume = VolumeInfo(name: "Disk", identifier: "id", totalBytes: 100_000_000, availableBytes: 40_000_000, freeBytes: 40_000_000)
    let live = MapCatalog(tree: tree, volume: volume, isLive: true).items(in: FileTree.root)
    #expect(live.map(\.kind).suffix(2) == [.unscanned, .free])
    #expect(live.first { $0.kind == .unscanned }?.size == 55_000_000)

    let done = MapCatalog(tree: tree, volume: volume).items(in: FileTree.root)
    #expect(done.contains { $0.kind == .hidden })
    #expect(!done.contains { $0.kind == .unscanned })
}

@Test func goingIntoAFolderMovesWhatIsInsideIt() throws {
    let home = try Home()
    defer { home.remove() }
    for (index, size) in [9, 6, 4, 3].enumerated() {
        try home.write("Projects/p\(index)/data.bin", bytes: size * 1_000_000)
    }
    try home.write("Music/song.bin", bytes: 15_000_000)
    try home.write("Movies/clip.bin", bytes: 12_000_000)
    let catalog = home.catalog()
    let projects = try #require(catalog.tree.index(ofPath: home.root.path + "/Projects"))
    let size = CGSize(width: 900, height: 640)

    for mode in MapMode.allCases {
        let outer = MapScene.build(mode, catalog: catalog, focus: FileTree.root, size: size)
        let inner = MapScene.build(mode, catalog: catalog, focus: projects, size: size)
        let anchor = try #require(outer.deepestMark(of: Set(catalog.tree.ancestors(of: projects))))
        let morph = Morph(outer: outer, inner: inner, leavesOuter: true, anchor: anchor, bounds: size)
        // Every project shown in the folder's mark carries on into the folder's own picture.
        #expect(morph.matchCount >= 4)

        // Both ends are the pictures at rest: nothing moved, one picture fully there.
        let start = morph.pose(0), end = morph.pose(1)
        #expect(start.outerPlace.allSatisfy(isIdentity))
        #expect(start.outerAlpha.allSatisfy { abs($0 - 1) < 1e-9 })
        #expect(start.innerAlpha.allSatisfy { $0 < 1e-9 })
        #expect(end.innerAlpha.allSatisfy { abs($0 - 1) < 1e-9 })
        #expect(end.outerAlpha.allSatisfy { $0 < 1e-9 })
        #expect(end.innerPlace.allSatisfy(isIdentity))
    }
}

private func isIdentity(_ t: CGAffineTransform) -> Bool {
    abs(t.a - 1) < 1e-6 && abs(t.d - 1) < 1e-6 && abs(t.b) < 1e-6 && abs(t.c) < 1e-6 && abs(t.tx) < 1e-6 && abs(t.ty) < 1e-6
}

// MARK: The tree from the Mac mini

/// A tree as `/api/v1/tree` sends it: rows of [parent, name, own_bytes, own_files, mtime].
private func treeJSON(_ rows: [[Any]], total: Double = 20_000_000_000_000, available: Double = 8_000_000_000_000) throws -> JSON {
    let body: [String: Any] = [
        "scanned_at": "2026-12-15T13:40:00Z",
        "disk": ["name": "22 TB 大硬盘", "total_bytes": total, "available_bytes": available],
        "other_disks": [["name": "Mac mini 内置", "total_bytes": 494_384_795_648.0, "available_bytes": 231_449_845_760.0]],
        "nodes": rows,
    ]
    return try JSON.parse(JSONSerialization.data(withJSONObject: body))
}

private let sampleRows: [[Any]] = [
    [-1, "", 0, 0, 0],
    [0, "Media", 3_000_000, 2, 0],
    [0, "Family", 0, 0, 0],
    [0, "Photos", 50_000_000, 10, 0],
    [2, "搬家中转", 1_000, 1, 1_700_000_000],
    [4, "网盘下载", 400_000_000, 9, 1_700_000_000],
    [4, "Drop-off", 20_000_000, 3, 1_700_000_000],
    [2, "旧电脑归档", 100_000_000, 4, 1_700_000_000],
    [5, "tiny", 500, 1, 1_700_000_000],
]

@Test func theMacMinisTreeBecomesTheMapWithTheNamesPeopleKnow() throws {
    let remote = try RemoteTree(try treeJSON(sampleRows), pruneBelow: 1_000_000)
    let tree = remote.tree
    // Every byte of every row is counted once, folded or not.
    let rowBytes = sampleRows.reduce(UInt64(0)) { $0 + UInt64($1[2] as! Int) }
    #expect(tree.nodes[FileTree.root].size == rowBytes)
    // Family and Photos show as 资料 and 照片; Media keeps its name.
    #expect(tree.index(ofPath: "/资料/搬家中转/网盘下载") != nil)
    #expect(tree.index(ofPath: "/照片") != nil)
    #expect(tree.index(ofPath: "/Media") != nil)
    #expect(tree.index(ofPath: "/Family") == nil)
    // A folder under 1 MB is folded into its parent rather than drawn.
    #expect(tree.index(ofPath: "/资料/搬家中转/网盘下载/tiny") == nil)
    #expect(remote.disk.totalBytes == 20_000_000_000_000)
    #expect(remote.disk.availableBytes == 8_000_000_000_000)
    #expect(remote.otherDisks.map(\.name) == ["Mac mini 内置"])
}

@Test func treePathsAndServerPathsTranslateBothWays() {
    #expect(RemoteTree.serverPath(forTreePath: "/资料/搬家中转/Drop-off") == "Family/搬家中转/Drop-off")
    #expect(RemoteTree.serverPath(forTreePath: "/照片/library") == "Photos/library")
    #expect(RemoteTree.serverPath(forTreePath: "/Media/data") == "Media/data")
    #expect(RemoteTree.treePath(forServerPath: Paths.dropOff) == "/资料/搬家中转/Drop-off")
    // Only the first part is a volume name: a folder called Family deeper down stays as it is.
    #expect(RemoteTree.serverPath(forTreePath: "/资料/Family") == "Family/Family")
}

@Test func aTreeWithAChildBeforeItsParentIsRefused() throws {
    let bad: [[Any]] = [[-1, "", 0, 0, 0], [2, "orphan", 5, 1, 0], [0, "Family", 0, 0, 0]]
    #expect(throws: HeirloomError.self) { try RemoteTree(try treeJSON(bad), pruneBelow: 0) }
    let empty: [[Any]] = []
    #expect(throws: HeirloomError.self) { try RemoteTree(try treeJSON(empty), pruneBelow: 0) }
}

@MainActor @Test func aFolderWithOnlyFilesOpensAsFilesAndGoesBackToItsParent() throws {
    let model = AppModel(interactive: false)
    model.buildsInline = true
    let remote = try RemoteTree(try treeJSON(sampleRows), pruneBelow: 1_000_000)
    model.volumeOverride = remote.disk
    model.present(remote.tree, mode: .bubbles, theme: Theme.named("abyss"), focus: FileTree.root,
                  mapSize: CGSize(width: 900, height: 640))
    let staging = try #require(remote.tree.index(ofPath: "/资料/搬家中转"))
    let cloud = try #require(remote.tree.index(ofPath: "/资料/搬家中转/网盘下载"))
    model.motion.settle()
    model.go(to: staging)
    #expect(!model.showsFiles)
    model.motion.settle()
    model.go(to: cloud)
    #expect(model.files?.path == "Family/搬家中转/网盘下载")
    #expect(model.files?.looseOnly == false)
    model.motion.settle()
    model.goUp()
    #expect(model.focus == staging)
    #expect(!model.showsFiles)
}

@Test func bothMapsOfAFolderWithOnlyFilesAreEmptyNotACrash() throws {
    let remote = try RemoteTree(try treeJSON(sampleRows), pruneBelow: 1_000_000)
    let catalog = MapCatalog(tree: remote.tree, volume: remote.disk)
    let cloud = try #require(remote.tree.index(ofPath: "/资料/搬家中转/网盘下载"))
    for mode in MapMode.allCases {
        _ = MapScene.build(mode, catalog: catalog, focus: cloud, size: CGSize(width: 900, height: 640))
    }
}

@MainActor @Test func theDiskAndTwoLevelsAreBubblesTheThirdIsFlow() throws {
    let rows: [[Any]] = [
        [-1, "", 0, 0, 0],
        [0, "Family", 0, 0, 0],
        [0, "Photos", 1_000_000, 1, 0],
        [1, "A", 0, 0, 0],
        [1, "B", 2_000_000, 1, 0],
        [3, "a", 0, 0, 0],
        [5, "one", 0, 0, 0],
        [6, "x", 5_000_000, 1, 0],
        [6, "y", 5_000_000, 1, 0],
    ]
    let remote = try RemoteTree(try treeJSON(rows), pruneBelow: 1_000_000)
    let model = AppModel(interactive: false)
    model.buildsInline = true
    model.present(remote.tree, mode: nil, theme: Theme.named("abyss"), focus: FileTree.root,
                  mapSize: CGSize(width: 900, height: 640))
    func node(_ path: String) throws -> Int { try #require(remote.tree.index(ofPath: path)) }
    // Levels follow the path, even where the first picture opens 资料 in place.
    #expect(model.level(of: try node("/资料/A/a")) == 3)
    #expect(model.autoMode(for: FileTree.root) == .bubbles)
    #expect(model.autoMode(for: try node("/资料")) == .bubbles)
    #expect(model.autoMode(for: try node("/资料/A")) == .bubbles)
    #expect(model.autoMode(for: try node("/资料/A/a")) == .flow)
    #expect(model.autoMode(for: try node("/资料/A/a/one")) == .flow)
    model.motion.settle()
    model.go(to: try node("/资料/A/a/one"))
    #expect(model.mode == .flow)
}

@Test func drivesAreNamedByTheirModel() {
    #expect(DriveName.friendly(model: "ST22000NT001-3LS101", totalBytes: 22_000_760_217_600) == "IronWolf Pro 22TB")
    #expect(DriveName.friendly(model: "ST8000VN004-3CP101", totalBytes: 8_001_563_222_016) == "IronWolf 8TB")
    #expect(DriveName.friendly(model: "APPLE SSD AP0512Z", totalBytes: 494_384_795_648) == nil)
    #expect(DriveName.friendly(model: nil, totalBytes: 1) == nil)
}

@Test func filesReadFromTheMacMiniTakeThePlaceOfSmallItems() throws {
    let remote = try RemoteTree(try treeJSON(sampleRows), pruneBelow: 1_000_000)
    var catalog = MapCatalog(tree: remote.tree, volume: remote.disk)
    let cloud = try #require(remote.tree.index(ofPath: "/资料/搬家中转/网盘下载"))
    // 网盘下载 keeps no folder of its own (its one subfolder is under 1 MB): no children yet.
    #expect(catalog.children(of: cloud).isEmpty)
    catalog.files[cloud] = [
        MapItem(id: -10_001, name: "a.mkv", size: 300_000_000, kind: .file, owner: cloud),
        MapItem(id: -10_002, name: "b.mkv", size: 90_000_000, kind: .file, owner: cloud),
    ]
    let kids = catalog.children(of: cloud)
    #expect(kids.map(\.name).prefix(2) == ["a.mkv", "b.mkv"])
    // 400 MB of own files and a 500-byte folder; 390 MB is listed, the rest stays as small items.
    #expect(kids.last?.kind == .small)
    #expect(kids.reduce(UInt64(0)) { $0 + $1.size } == remote.tree.nodes[cloud].size)
}

@Test func diskHealthColoursFollowTheMacMinisThresholds() throws {
    func health(_ fields: [String: JSON]) -> DiskHealth { DiskHealth(.object(fields)) }
    let ok: [String: JSON] = ["smart_passed": .bool(true), "temperature_c": .number(34), "reallocated_sectors": .number(0)]
    #expect(health(ok).level == .good)
    var warm = ok; warm["temperature_c"] = .number(51)
    #expect(health(warm).level == .watch)
    var cable = ok; cable["udma_crc_errors"] = .number(2)
    #expect(health(cable).level == .watch)
    var hot = ok; hot["temperature_c"] = .number(56)
    #expect(health(hot).level == .bad)
    var sectors = ok; sectors["pending_sectors"] = .number(1)
    #expect(health(sectors).level == .bad)
    var failed = ok; failed["smart_passed"] = .bool(false)
    #expect(health(failed).level == .bad)
    #expect(health(["smart_passed": .null, "note": .string("读不到这块盘的健康信息")]).level == .unknown)
    // A missing field is unknown, not zero, and is not trouble.
    #expect(health(["smart_passed": .bool(true)]).level == .good)

    let issues = Issue.list(problem: nil, status: nil, migrations: nil,
                            health: [health(ok), health(hot)], diskNames: ["IronWolf Pro 22TB", "SSD"])
    #expect(issues.map(\.id) == ["health-1"])
}

@Test func dropOffThingsAreSortedIntoKinds() {
    func kind(_ name: String, dir: Bool = false) -> DropKind {
        DropKind.of(BrowseItem(name: name, isDir: dir, bytes: 1, modified: nil, itemsCount: nil))
    }
    #expect(kind("IMG_1.HEIC") == .media)
    #expect(kind("生日.mov") == .media)
    #expect(kind("合同.PDF") == .documents)
    #expect(kind("账本.xlsx") == .documents)
    #expect(kind("备份.zip") == .archives)
    #expect(kind("Setup.dmg") == .installers)
    #expect(kind("旅行", dir: true) == .folders)
    #expect(kind("whatever.xyz123") == .other)
}

@Test func aMoveNeverReplacesWhatTheFolderAlreadyHas() {
    let plan = planMove(["a.pdf", "b.pdf", "c.pdf", "a.pdf"], into: ["b.pdf"])
    #expect(plan.move == ["a.pdf", "c.pdf"])
    #expect(plan.blocked == ["b.pdf", "a.pdf"])
}

@Test func aPlaceIsSuggestedOnceAKindWentThereTwice() {
    var memory = PlaceMemory()
    memory.remember(.documents, in: "Family/文档")
    #expect(memory.suggestion(for: .documents) == nil)
    memory.remember(.documents, in: "Family/文档")
    memory.remember(.documents, in: "Family/工作")
    #expect(memory.suggestion(for: .documents) == "Family/文档")
    #expect(memory.suggestion(for: .media) == nil)
}

@Test func pairingWithLocalhostMeansThisMacIsTheMacMini() {
    #expect(Mounts.isThisMac("localhost"))
    #expect(Mounts.isThisMac("127.0.0.1"))
    #expect(!Mounts.isThisMac("some-other-mac.local"))
}

@Test func trashAndImportNeedTheMacMinisService030() {
    #expect(DropOffDesk.atLeast("0.3.0", "0.3.0"))
    #expect(DropOffDesk.atLeast("0.10.1", "0.3.0"))
    #expect(DropOffDesk.atLeast("1.0", "0.3.0"))
    #expect(!DropOffDesk.atLeast("0.2.9", "0.3.0"))
    #expect(!DropOffDesk.atLeast("", "0.3.0"))
}

@Test func anEstimatedTotalStillGivesAPercentageMarkedAsEstimate() throws {
    let guessed = MigrationSource(try JSON.parse(Data(#"{"name":"网盘下载","bytes":1.39e12,"target_bytes":2.78e12,"target_is_estimate":true}"#.utf8)))
    #expect(guessed.progress == 0.5)
    #expect(guessed.targetIsEstimate)
    let known = MigrationSource(try JSON.parse(Data(#"{"name":"网盘下载","bytes":1e12,"target_bytes":4e12}"#.utf8)))
    #expect(known.progress == 0.25)
}

@Test func onlyWhatIsReallyArrivingCountsAsMovingIn() throws {
    func source(_ state: String, _ bytes: Double, rate: Double?) throws -> MigrationSource {
        var body: [String: Any] = ["id": "a", "name": "网盘下载", "state": state, "bytes": bytes]
        body["rate_bytes_per_s"] = rate
        return MigrationSource(try JSON.parse(JSONSerialization.data(withJSONObject: body)))
    }
    #expect(try !source("copied", 1e12, rate: 5e6).isMoving)
    // The state still says so, but nothing has come in: not moving.
    #expect(try !source("downloading", 1e12, rate: 0).isMoving)
    #expect(try !source("downloading", 1e12, rate: nil).isMoving)
    let start = Date(timeIntervalSince1970: 1_000_000), arriving = try source("downloading", 1e12, rate: 5e6)
    var watch = MovingWatch()
    #expect(!watch.isMoving(arriving, at: start))
    watch.note([arriving], at: start)
    #expect(watch.isMoving(arriving, at: start))
    // The average speed stays above zero for hours; standing still ends it sooner.
    let later = start.addingTimeInterval(MovingWatch.patience + 60)
    watch.note([arriving], at: later)
    #expect(!watch.isMoving(arriving, at: later))
    #expect(!MovingWatch(watch.seen).isMoving(arriving, at: later))
    let more = try source("downloading", 1.1e12, rate: 5e6)
    watch.note([more], at: later)
    #expect(watch.isMoving(more, at: later))
}

@Test func theCountdownSaysWhenTheNextWholeDiskCountIs() {
    #expect(RefreshBar.nextCount(every: 1800, in: 12 * 60, at: .now).contains("12 分钟后"))
    #expect(RefreshBar.nextCount(every: 86400, in: 3600, at: .now).contains("每天"))
    #expect(RefreshBar.nextCount(every: 86400, in: 30, at: .now).contains("马上"))
}

@Test func theNextWholeDiskCountIsReadFromUTC() throws {
    let s = Status(try JSON.parse(Data(#"{"index_interval_s":86400,"next_index_at":"2026-12-15T19:30:00Z","index_running":true}"#.utf8)))
    #expect(s.indexInterval == 86400)
    #expect(s.nextIndexAt == Date(timeIntervalSince1970: 1_797_363_000))
    #expect(s.indexRunning)
}

@Test func awayFromHomeTheOutsideAddressIsUsed() throws {
    // A pairing saved before the outside address existed still reads.
    let old = try JSONDecoder().decode(Pairing.self, from: Data(#"{"serverURL":"home.local:8091","token":"t"}"#.utf8))
    #expect(old.remoteURL == nil)
    var p = old
    p.remoteURL = "box.example.ts.net:8091"
    defer { Route.usesRemote = false }
    Route.usesRemote = false
    #expect(p.baseURL?.host() == "home.local")
    Route.usesRemote = true
    #expect(p.baseURL?.host() == "box.example.ts.net")
    #expect(old.baseURL?.host() == "home.local")   // no outside address: stays home
}

@Test func tailscaleAccountsAndDevicesAreRead() {
    let list = """
    ID    Tailnet                  Account
    54ed  work.example             someone@work.example
    0b31  home@example.com         home@example.com*
    """
    let accounts = TailscaleLink.parseAccounts(list)
    #expect(accounts.map(\.id) == ["54ed", "0b31"])
    #expect(accounts.map(\.active) == [false, true])
    #expect(accounts[1].tailnet == "home@example.com")

    let status = #"{"BackendState":"Running","CurrentTailnet":{"Name":"home@example.com"},"Peer":{"a":{"Online":true,"DNSName":"box.home.ts.net.","TailscaleIPs":["100.64.0.2"]},"b":{"Online":false,"DNSName":"old.home.ts.net.","TailscaleIPs":["100.64.0.3"]}}}"#
    let state = TailscaleLink.parseState(Data(status.utf8))
    #expect(state.running)
    #expect(state.tailnet == "home@example.com")
    #expect(state.peers == ["box.home.ts.net"])
}

@Test func addedSharedFoldersNeverReplaceTheOnesHeirloomNeeds() {
    let before = UserDefaults.standard.dictionary(forKey: "extraShares")
    defer { UserDefaults.standard.set(before, forKey: "extraShares") }
    ShareMap.setExtraShares(["Arslan", "Family", "", "Media"])
    #expect(ShareMap.extraShareNames == ["Arslan", "Media"])
    #expect(ShareMap.defaults["Family/搬家中转"] == "搬家中转")
    #expect(ShareMap.defaults["Media"] == "Media")
}

@Test func aLanguageIsOnlyOfferedWhenThereIsAChoice() {
    #expect(AppLanguage.offered(from: ["zh-Hans", "Base", "zh-Hans"]).isEmpty)
    #expect(AppLanguage.offered(from: ["en", "zh-Hans"]) == [.system, .simplifiedChinese, .english])
}
