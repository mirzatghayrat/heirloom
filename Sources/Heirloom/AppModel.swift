import AppKit
import ScanCore
import SwiftUI
import OSLog

/// Sizes shared by the window layout and by whoever needs to know the map's size up front.
enum Metrics {
    static let panelWidth: CGFloat = 340
    static let barHeight: CGFloat = 54
    static let mapInsets = EdgeInsets(top: 0, leading: 6, bottom: 22, trailing: 22)

    static func mapSize(inWindow size: CGSize) -> CGSize {
        CGSize(width: size.width - panelWidth - mapInsets.leading - mapInsets.trailing,
               height: size.height - barHeight - mapInsets.bottom)
    }
}

/// What the small card next to the pointer says.
struct HoverInfo: Equatable {
    var title: String
    var size: String
    var share: String
    var detail: String
}

/// Where the pointer is and what it is over. Kept apart from the app model so that moving
/// the pointer redraws only the card that follows it.
final class PointerModel: ObservableObject {
    @Published var location: CGPoint?
    @Published var info: HoverInfo?
}

/// A disk with its figures: the big disk on the Mac mini, and the Mac mini's own.
struct DiskSummary: Hashable, Identifiable {
    let target: ScanTarget
    let name: String
    let total: UInt64
    let available: UInt64

    var id: String { target.path }
    var used: UInt64 { total > available ? total - available : 0 }
    var usedShare: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

/// A reading of the folder tree from the Mac mini under way.
struct ScanStatus: Equatable {
    /// True when there is nothing on screen yet.
    var isFirst: Bool
    var entries: UInt64 = 0
    var bytes: UInt64 = 0
    var expected: Int?

    var fraction: Double? { nil }
}

/// The files of the folder on screen, read fresh from the Mac mini's disk.
struct FolderFiles {
    /// Server path, like `Family/搬家中转/网盘下载`.
    let path: String
    var listing: Listing?
    var error: HeirloomError?
    /// Only the loose files of a folder that also has folders big enough for the map.
    var looseOnly: Bool
    /// Only the files of this kind, when the folder was opened from the map by kind.
    var kind: StuffKind?

    var items: [BrowseItem] {
        let all = listing?.items ?? []
        guard let kind else { return all }
        return all.filter { kind.holds($0, in: path) }
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case checking, needsPairing, ready
    }

    /// The small menus that float over the window.
    enum Menu {
        case disks
        case settings
        case dropOff
    }

    @Published var phase: Phase = .checking
    @Published private(set) var target = ScanTarget.nas
    /// Bubbles or flow, chosen by how deep the folder is (see `autoMode`).
    @Published private(set) var mode: MapMode = .bubbles
    /// A fixed mode for still pictures; nil lets the depth decide.
    var forcedMode: MapMode?
    @Published var theme: Theme {
        didSet { if interactive { UserDefaults.standard.set(theme.id, forKey: "theme") } }
    }
    @Published private(set) var catalog: MapCatalog?
    /// The map by folder, also while the one on screen is by kind.
    private(set) var folderCatalog: MapCatalog?
    /// The disk sorted by kind; nil while the Mac mini cannot tell.
    @Published private var kindTree: FileTree?
    /// Whether the map on screen is by kind.
    var byKind: Bool { catalog?.byKind == true }
    var canShowKinds: Bool { kindTree != nil }
    @Published private(set) var focus = FileTree.root
    @Published private(set) var scene: MapScene?
    /// Set while the tree is being read from the Mac mini.
    @Published private(set) var scan: ScanStatus?
    @Published private(set) var disks: [DiskSummary] = []
    @Published var menu: Menu?
    @Published private(set) var language = AppLanguage.saved
    private let launchLanguage = AppLanguage.saved
    @Published var animating = false
    @Published private(set) var highlighted: Int?

    /// Why the last reading from the Mac mini failed, while it is still the latest news.
    @Published private(set) var problem: HeirloomError?
    @Published private(set) var pairing: Pairing?
    /// macOS is asking the user whether the app may read its pairing code.
    @Published private(set) var waitsForKeychain = false
    private var starting = false
    /// The files of the folder on screen, when the folder is shown as files instead of a map.
    @Published private(set) var files: FolderFiles?
    @Published var selectedFile: String?
    /// A short message at the bottom of the map, gone after a few seconds.
    @Published private(set) var notice: String?
    /// What is in Drop-off right now, read fresh.
    @Published var dropOff: Listing?
    /// How far a refresh has got, 0…1, while one runs; nil otherwise.
    @Published private(set) var refreshProgress: Double?
    /// True for a moment after a refresh finished well, for the tick in the corner.
    @Published private(set) var justRefreshed = false
    /// The Mac mini's own report: services, backups, photos, and the copies still moving in.
    @Published private(set) var status: Status?
    @Published private(set) var migrations: Migrations?
    private var watch = MovingWatch(UserDefaults.standard.dictionary(forKey: "movingSeen") as? [String: [Double]] ?? [:])
    /// The copies arriving right now; none while the Mac mini cannot be asked.
    var arriving: [MigrationSource] {
        guard problem == nil else { return [] }
        return (migrations?.sources ?? []).filter { watch.isMoving($0, at: Date()) }
    }
    let transfers = TransferQueue()
    /// Whether the window is in macOS full screen (no traffic lights to make room for).
    @Published var windowIsFullScreen = false
    /// The Drop-off page, while it is open.
    @Published var showsDropOffPage = false
    lazy var desk = DropOffDesk(model: self)
    lazy var tidy = TidyDesk(model: self)
    lazy var butler = ButlerDesk(model: self)
    /// A page that takes the whole window: the photo library or Drop-off.
    var fullPage: Bool { showsPhotos || showsDropOffPage || showsFolder || extra != nil }

    /// The pages named at the top of the window.
    enum Page: Int, CaseIterable { case disk, photos, media, home }
    /// 影音 or 备份与服务 over the map; nil on the map itself and on 照片, which is a folder of it.
    @Published private(set) var extra: Page?
    /// The one on screen; nil on the butler's page, which belongs to none of them.
    var page: Page? { showsDropOffPage ? nil : extra ?? (showsPhotos ? .photos : .disk) }
    /// Whether the map was by kind when the photos were opened, to find it so again.
    private var leftByKind = false

    func turn(to page: Page) {
        let from = self.page
        guard page != from || showsFolder || canGoUp else { return }
        if motion.isTransitioning { motion.settle() }
        media.close()
        if showsDropOffPage || showsFolder { closeDropOffPage() }
        withAnimation(.easeInOut(duration: 0.25)) {
            menu = nil
            if photos.open != nil { photos.open = nil }
            extra = page == .media || page == .home ? page : nil
        }
        switch page {
        case .photos where !showsPhotos:
            if !photosAsFolders { leftByKind = byKind }
            openPhotos()
        case .photos: photosInImmich = false
        case .disk where showsPhotos || from == .disk:
            go(to: FileTree.root)
            if leftByKind { motion.settle(); show(byKind: true) }
            leftByKind = false
        default: break
        }
    }

    lazy var media = MediaDesk(model: self)
    /// Folders and files opened inside the app, over the page they were found on.
    lazy var folders = FolderDesk(model: self)
    /// Whether one of them is open; kept by `folders`.
    @Published var showsFolder = false
    /// The page underneath, for the button that goes back to it.
    var pageName: String {
        if showsDropOffPage { return butler.scene == .heard ? String(localized: "搜索结果") : String(localized: "管家") }
        if extra == .media { return String(localized: "影音") }
        if extra == .home { return String(localized: "备份与服务") }
        return catalog?.crumbs(to: focus).last?.name ?? "Heirloom"
    }

    func openDropOffPage() {
        // One change for both, so the page cannot be left behind by the card that closes.
        folders.close()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
            menu = nil
            showsDropOffPage = true
        }
    }

    /// The butler's settings, over the butler's page.
    func openButlerSettings() {
        guard butler.butler != nil else { return }
        openDropOffPage()
        butler.away = false
        butler.settingsOpen = true
    }

    /// From anywhere to the photos, as a press on 照片 in the list does.
    func openPhotos() {
        if byKind {
            show(byKind: false)
            // The map is not seen on the way there, and a moving one refuses to open a folder.
            motion.settle()
        }
        photosAsFolders = false
        guard let tree = catalog?.tree, let folder = tree.children(of: FileTree.root).first(where: { tree.name(of: $0) == RemoteTree.photosName }) else { return }
        closeDropOffPage()
        go(to: folder)
    }

    func closeDropOffPage() {
        desk.pending = nil
        folders.close()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { showsDropOffPage = false }
    }
    lazy var photos = PhotoDesk(model: self)
    /// Immich, kept alive between visits to 照片.
    lazy var immichWeb = ImmichWebView()
    /// Inside 照片, the folders Immich keeps its files in, instead of the photos themselves.
    @Published var photosAsFolders = false
    /// Immich's own page instead of Heirloom's, for what only Immich can do.
    @Published var photosInImmich = false

    let motion = MotionState()
    let pointer = PointerModel()
    private(set) var flowFocus: Int?
    private(set) var mapSize = CGSize.zero
    private var shownFocus = FileTree.root
    private var generation = 0
    private var observers: [NSObjectProtocol] = []
    private var keyMonitor: Any?
    private var refreshTimer: Timer?
    private var noticeTask: Task<Void, Never>?
    private var lastFetch: Date?
    /// Files of folders, read from the Mac mini for the flow, by server path.
    private var fileLists: [String: [BrowseItem]] = [:]
    private var fileFetch: Task<Void, Never>?

    /// Figures of the disk to use instead of the server's, for pictures of made-up data.
    var volumeOverride: VolumeInfo?
    /// Unused; kept so still pictures of the demo disk build as before.
    var home = "/"
    /// False for still pictures: choices are not saved and nothing is fetched.
    let interactive: Bool
    var clock: () -> Date = { Date() }
    var buildsInline = false

    /// Folders smaller than this are folded into their parent's small items.
    nonisolated static let smallestKept: UInt64 = 1_000_000
    /// How old the tree may get before it is read again on its own.
    static let refreshAge: TimeInterval = 5 * 60

    init(target: ScanTarget? = nil, interactive: Bool = true, pairing: Pairing? = nil) {
        self.pairing = pairing
        self.interactive = interactive
        let defaults = UserDefaults.standard
        theme = Theme.named((interactive ? defaults.string(forKey: "theme") : nil) ?? "")
    }

    var client: HeirloomClient? { pairing.map { HeirloomClient(pairing: $0) } }

    /// Immich, the photo library on the Mac mini.
    var immichURL: URL? {
        guard let host = pairing?.baseURL?.host(), !isDemo else { return nil }
        return URL(string: "http://\(host):2283")
    }
    var isDemo: Bool { pairing?.isDemo == true }

    var mounts: Mounts? {
        guard let host = pairing?.baseURL?.host(), !isDemo else { return nil }
        return Mounts(host: host)
    }

    // MARK: Starting up

    func start() {
        guard phase == .checking, !starting else { return }
        if UserDefaults.standard.bool(forKey: "HeirloomDemo") {
            pairing = .demo
            volumeOverride = DemoDisk.volume
            disks = DemoDisk.disks
            health = DemoDisk.health
            show(DemoDisk.tree(scannedAt: Date().addingTimeInterval(-2 * 3600)))
            kindTree = DemoDisk.kinds(scannedAt: Date().addingTimeInterval(-2 * 3600))
            report = HomeReport.demo
            if interactive { watchSystem() }
            if interactive, UserDefaults.standard.bool(forKey: "HeirloomTour") { DemoTour.start(self) }
            return
        }
        if interactive { watchSystem() }
        starting = true
        // macOS may ask the user first. The window must not stand still until they answered.
        let slow = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { waitsForKeychain = true }
        }
        Task {
            let saved = await Keychain.read()
            slow.cancel()
            waitsForKeychain = false
            starting = false
            if phase == .checking { begin(with: saved) }
        }
    }

    private func begin(with saved: Pairing?) {
        pairing = saved
        guard pairing != nil else {
            phase = .needsPairing
            return
        }
        loadSaved()
        refresh()
        if interactive, UserDefaults.standard.bool(forKey: "connectShares") { connectShares(quietly: true) }
    }

    /// The last tree read, so the window opens at once and works while the Mac mini is away.
    private func loadSaved() {
        guard let tree = ScanStore.load(from: ScanStore.url(for: target)) else { return }
        if let saved = UserDefaults.standard.array(forKey: "disks") as? [[Any]] {
            disks = saved.compactMap { row in
                guard row.count == 4, let path = row[0] as? String, let name = row[1] as? String,
                      let total = (row[2] as? NSNumber)?.uint64Value, let available = (row[3] as? NSNumber)?.uint64Value else { return nil }
                return DiskSummary(target: ScanTarget(path: path, isVolume: true), name: name, total: total, available: available)
            }
            if let main = disks.first {
                volumeOverride = VolumeInfo(name: main.name, identifier: "heirloom", totalBytes: main.total,
                                            availableBytes: main.available, freeBytes: main.available)
            }
        }
        show(tree)
        kindTree = ScanStore.load(from: ScanStore.url(for: Self.kindsTarget))
    }

    /// Where the last tree by kind is kept.
    private static let kindsTarget = ScanTarget(path: ScanTarget.nas.path + "#kinds", isVolume: true)

    /// Checks a pairing by reading the tree with it; saves it only when that works.
    func pair(_ candidate: Pairing) async -> HeirloomError? {
        let client = HeirloomClient(pairing: candidate)
        do {
            let json = try await client.tree(minBytes: Self.smallestKept)
            let remote = try await Task.detached { try RemoteTree(json, pruneBelow: AppModel.smallestKept) }.value
            guard Keychain.save(candidate) else { return .server(0, String(localized: "钥匙串保存失败")) }
            pairing = candidate
            finishRefresh(remote)
            return nil
        } catch let error as HeirloomError {
            return error
        } catch {
            return .offline
        }
    }

    /// True while the 连接设置 card is open.
    @Published var connectionSettingsOpen = false

    /// True while the host checklist ("这台主机") is open.
    @Published var hostSetupOpen = false

    /// Saves what 连接设置 tested: the addresses and code to the Keychain, the rest to settings.
    func saveConnection(_ p: Pairing, tailnet: String?, extraShares: [String], outsideFirst: Bool) {
        guard Keychain.save(p) else { flash(String(localized: "钥匙串保存失败，什么都没改。")); return }
        pairing = p
        if let tailnet { UserDefaults.standard.set(tailnet, forKey: "homeTailnet") }
        ShareMap.setExtraShares(extraShares)
        Route.usesRemote = outsideFirst && p.remoteBaseURL != nil
        flash(String(localized: "连接设置已保存。"))
        refresh()
    }

    func unpair() {
        pairing = nil
        catalog = nil
        folderCatalog = nil
        kindTree = nil
        scene = nil
        files = nil
        phase = .needsPairing
    }

    private func watchSystem() {
        for (name, value) in [(NSWindow.didEnterFullScreenNotification, true), (NSWindow.didExitFullScreenNotification, false)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.windowIsFullScreen = value }
            })
        }
        // An open card, like the butler's settings, must not keep the app from quitting.
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            DispatchQueue.main.async { window?.sheets.forEach { $0.preventsApplicationTerminationWhenModal = false } }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfStale() }
        })
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshIfStale()
                // The copies moving in change by the minute; the report is small.
                if self.scan == nil { Task { await self.loadStatus() } }
            }
        }
        // Esc closes a menu, or goes back up one level. On the butler's page the arrows and
        // Return choose, as long as nothing is being typed.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let pressed = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard pressed.isEmpty, NSApp.modalWindow == nil, let self else { return event }
            let code = event.keyCode
            return MainActor.assumeIsolated {
                // While an input method is composing, every key is its own.
                if (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
                if code == 53 { return self.escape() }
                guard self.menu == nil, NSApp.keyWindow?.sheetParent == nil else { return false }
                if self.showsFolder || self.folders.look != nil { return self.folders.key(code) }
                if self.showsDropOffPage { return self.butler.key(code) }
                if self.extra == .media { return self.media.key(code) }
                // Space looks at the picked file, as in the Finder.
                if code == 49, self.showsFiles, !self.fullPage, let name = self.selectedFile { self.lookInside(name); return true }
                return self.showsPhotos && !self.showsImmich && self.photos.key(code)
            } ? nil : event
        }
    }

    private func escape() -> Bool {
        // In the photo library Esc belongs to Immich (closing a photo, a search).
        if showsImmich, menu == nil,
           let responder = NSApp.keyWindow?.firstResponder as? NSView, responder.isDescendant(of: immichWeb.view) {
            return false
        }
        if menu != nil {
            show(menu: nil)
            return true
        }
        if folders.escape() { return true }
        if showsDropOffPage {
            if desk.preview != nil { desk.preview = nil }
            else if desk.pending != nil { desk.pending = nil }
            else if !desk.selection.isEmpty { desk.selection = [] }
            else if !butler.escape() { closeDropOffPage() }
            return true
        }
        if extra != nil { return extra == .media && media.escape() }
        if showsImmich, photos.ready {
            photosInImmich = false
            return true
        }
        if showsPhotos, !showsImmich, photos.escape() { return true }
        if selectedFile != nil {
            selectedFile = nil
            return true
        }
        guard canGoUp else { return false }
        goUp()
        return true
    }

    func show(menu wanted: Menu?) {
        let next = wanted == menu ? nil : wanted
        withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { menu = next }
    }

    private func refreshIfStale() {
        // Judged by when this Mac last asked, not by when the Mac mini last counted: its count
        // is up to half an hour old by design.
        guard phase == .ready, !isDemo, catalog != nil,
              lastFetch.map { Date().timeIntervalSince($0) > Self.refreshAge } ?? true || problem != nil else { return }
        refresh()
    }

    // MARK: Settings

    func choose(_ newLanguage: AppLanguage) {
        language = newLanguage
        if interactive { newLanguage.save() }
    }

    var languageNeedsRelaunch: Bool { language != launchLanguage }

    func relaunch() {
        AppLanguage.relaunch()
    }

    /// The disks are shown for their figures; only the big disk has a map.
    func select(_ newTarget: ScanTarget) {
        if menu != nil { show(menu: nil) }
        if newTarget != target { flash(String(localized: "只有大硬盘有地图。")) }
    }

    // MARK: Reading the tree from the Mac mini

    /// Reads the folder tree again, then the Mac mini's report. What is on screen stays until
    /// the new tree is in. The progress follows the real steps: tree, map, report.
    func refresh() {
        guard interactive, let client, !isDemo, scan == nil else { return }
        scan = ScanStatus(isFirst: catalog == nil)
        justRefreshed = false
        step(0.12)
        Task {
            do {
                let creep = Task { [weak self] in
                    // While the Mac mini answers, creep towards the next step so the bar lives.
                    for target in stride(from: 0.18, through: 0.5, by: 0.04) {
                        try await Task.sleep(for: .milliseconds(140))
                        self?.step(target)
                    }
                }
                let json = try await client.tree(minBytes: Self.smallestKept)
                creep.cancel()
                step(0.6)
                let remote = try await Task.detached { try RemoteTree(json, pruneBelow: AppModel.smallestKept) }.value
                step(0.8)
                finishRefresh(remote)
                await loadKinds()
                await loadStatus()
                step(1)
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(.easeOut(duration: 0.3)) {
                    refreshProgress = nil
                    justRefreshed = true
                }
                try? await Task.sleep(for: .seconds(2.5))
                withAnimation(.easeOut(duration: 0.4)) { justRefreshed = false }
            } catch let error as HeirloomError {
                failRefresh(error)
            } catch {
                failRefresh(.offline)
            }
        }
    }

    /// True while the Mac mini counts the whole disk because we asked it to.
    @Published private(set) var counting = false

    /// Asks the Mac mini to count the whole disk now, waits for it, then reads the new tree.
    /// A Mac mini without that ability just gets read again.
    func countNow() {
        guard interactive, let client, !isDemo, scan == nil, !counting else { return }
        Task {
            do {
                _ = try await client.post("/api/v1/rescan", [:], slow: false)
            } catch {
                refresh()
                return
            }
            counting = true
            defer { counting = false }
            // Watch the light /health until the count is over (5 s steps, up to an hour).
            for _ in 0..<720 {
                try? await Task.sleep(for: .seconds(5))
                guard let health = try? await client.json("/api/v1/health") else { continue }
                if health["index_running"].bool != true { break }
            }
            counting = false
            refresh()
        }
    }

    private func step(_ value: Double) {
        withAnimation(.easeOut(duration: 0.35)) { refreshProgress = max(refreshProgress ?? 0, value) }
    }

    /// The Mac mini's report and the copies moving in. Missing parts stay as they were.
    func loadStatus() async {
        guard let client, !isDemo else { return }
        // The Tailscale name (name.tailnet.ts.net): macOS allows plain HTTP to ts.net only, so
        // the 100.x address is not used.
        if let json = try? await client.json("/api/v1/health") {
            let version = json["version"].string ?? ""
            photos.learn(version: version)
            media.learn(version: version)
            if let name = json["remote_address"].string, name.contains(".ts.net") { learnRemoteAddress(name) }
            if let tailnet = json["tailnet"].string, !tailnet.isEmpty {
                UserDefaults.standard.set(tailnet, forKey: "homeTailnet")
            }
        }
        if let json = try? await client.json("/api/v1/status") { status = Status(json) }
        if let json = try? await client.json("/api/v1/migrations") {
            let new = Migrations(json)
            watch.note(new.sources, at: Date())
            UserDefaults.standard.set(watch.seen, forKey: "movingSeen")
            migrations = new
        }
        if let json = try? await client.json("/api/v1/disks/health") { health = DiskHealth.list(json) }
        if media.ready, let json = try? await client.json("/api/v1/services") { report = HomeReport(json) }
        butler.prepare()
        photos.prepare()
        media.prepare()
    }

    /// What runs on the Mac mini and what is backed up; nil while its service cannot say.
    @Published var report: HomeReport?

    /// True while the Mac mini removes the converter's copies.
    @Published var clearingConverted = false

    /// Removes the converter's own copies on the Mac mini (the owner confirmed it first).
    func clearConverted() {
        guard let pairing, !clearingConverted else { return }
        clearingConverted = true
        Task {
            defer { clearingConverted = false }
            do {
                let j = try await HeirloomClient(pairing: pairing).post("/api/v1/converted/clear", [:])
                let freed = UInt64(max(j["bytes"].double ?? 0, 0))
                flash(String(localized: "清掉了 \(Int(j["count"].double ?? 0)) 个副本，空出 \(Format.size(freed))。"))
            } catch {
                flash((error as? HeirloomError)?.detail ?? error.localizedDescription)
            }
            await loadStatus()
        }
    }

    /// The disks' health, in the order of `disks`.
    @Published var health: [DiskHealth] = []
    /// Keeps the Mac mini's outside address (Tailscale) with the pairing, so the app can still
    /// reach it away from home.
    private func learnRemoteAddress(_ address: String?) {
        guard var p = pairing, let address, !address.isEmpty, p.remoteURL != address else { return }
        p.remoteURL = address
        if Keychain.save(p) { pairing = p }
    }

    // MARK: Reaching home through Tailscale

    static let log = Logger(subsystem: "dev.aralem.Heirloom", category: "connect")

    /// True while the app switches Tailscale, connects, or looks for the Mac mini.
    @Published private(set) var tailscaleWorking = false
    /// What the last attempt found, when it did not get through.
    @Published private(set) var tailscaleNote: String?

    var canUseTailscale: Bool { problem == .offline && pairing != nil && !isDemo && TailscaleLink.installed }

    /// With `switchAccount`, the button: puts this Mac's Tailscale on the account the Mac mini
    /// is on and connects. Without it, the quiet try after the home address failed: only looks
    /// for the Mac mini on the account already connected.
    func reachHomeThroughTailscale(switchAccount: Bool) {
        Self.log.info("tailscale: try (switch \(switchAccount)), usable \(self.canUseTailscale), busy \(self.tailscaleWorking)")
        guard canUseTailscale, !tailscaleWorking else { return }
        tailscaleWorking = true
        tailscaleNote = nil
        Task {
            defer { tailscaleWorking = false }
            var state = await TailscaleLink.state()
            if switchAccount {
                let home = UserDefaults.standard.string(forKey: "homeTailnet")
                let accounts = await TailscaleLink.accounts()
                if let home, let account = accounts.first(where: { $0.tailnet == home }), !account.active {
                    _ = await TailscaleLink.run(["switch", account.id])
                }
                if !(await TailscaleLink.state()).running { _ = await TailscaleLink.run(["up"]) }
                for _ in 0..<10 {
                    state = await TailscaleLink.state()
                    if state.running { break }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            Self.log.info("tailscale: running \(state.running), \(state.peers.count) devices online")
            guard state.running else {
                if switchAccount, tailscaleNote == nil {
                    tailscaleNote = String(localized: "Tailscale 没能连上。请打开 Tailscale 看看是不是需要登录。")
                }
                return
            }
            if pairing?.remoteURL == nil, let found = await TailscaleLink.findHeirloom(among: state.peers) {
                learnRemoteAddress(found)
            }
            Self.log.info("tailscale: Mac mini found \(self.pairing?.remoteURL != nil)")
            guard pairing?.remoteURL != nil else {
                if switchAccount { tailscaleNote = String(localized: "Tailscale 已连上，但这个账号里找不到 Mac mini。如果现在登录的不是家里的账号，先在 Tailscale 里切过去再点一次；Heirloom 在家连上一次后会记住该用哪个账号。") }
                return
            }
            Route.usesRemote = true
            refresh()
        }
    }

    /// The health of the big disk, the one with the map.
    var mainHealth: DiskHealth? { health.first }

    /// Things worth a look, most important first.
    var issues: [Issue] {
        Issue.list(problem: problem, status: status, migrations: migrations,
                   health: health, diskNames: disks.map(\.name))
    }

    private func finishRefresh(_ remote: RemoteTree) {
        scan = nil
        lastFetch = Date()
        fileLists = [:]
        problem = nil
        volumeOverride = remote.disk
        disks = [DiskSummary(target: .nas, name: remote.disk.name, total: remote.disk.totalBytes,
                             available: remote.disk.availableBytes)]
            + remote.otherDisks.map { DiskSummary(target: ScanTarget(path: "heirloom:" + $0.name, isVolume: true),
                                                  name: $0.name, total: $0.total, available: $0.available) }
        if interactive {
            UserDefaults.standard.set(disks.map { [$0.target.path, $0.name, NSNumber(value: $0.total), NSNumber(value: $0.available)] },
                                      forKey: "disks")
            let url = ScanStore.url(for: target), tree = remote.tree
            Task.detached(priority: .utility) { ScanStore.save(tree, to: url) }
        }
        folderCatalog = MapCatalog(tree: remote.tree, volume: remote.disk)
        // By kind, the map waits for its own new figures, which come right after.
        if !byKind { update(to: folderCatalog) }
        phase = .ready
        if files != nil { loadFiles() }
        if menu == .dropOff { loadDropOff() }
    }

    /// Puts new figures on screen and stays in the same folder when it still exists.
    private func update(to new: MapCatalog?) {
        guard let new else { return }
        let path = catalog.map { $0.tree.path(of: focus) }
        let first = catalog == nil
        catalog = new
        focus = path.flatMap { new.tree.index(ofPath: $0) } ?? FileTree.root
        shownFocus = focus
        rebuild(first ? .swap : .update)
    }

    // MARK: By kind

    private var kindCatalog: MapCatalog? { kindTree.map { MapCatalog(tree: $0, volume: volumeOverride, byKind: true) } }

    /// The same disk sorted by kind. A Mac mini that cannot do that leaves the switch away.
    func loadKinds() async {
        guard let client, !isDemo else { return }
        do {
            let json = try await client.kinds(minBytes: Self.smallestKept)
            let tree = try await Task.detached { try KindTree.read(json, pruneBelow: AppModel.smallestKept) }.value
            withAnimation(.easeOut(duration: 0.25)) { kindTree = tree }
            if byKind { update(to: kindCatalog) }
            if interactive {
                let url = ScanStore.url(for: Self.kindsTarget)
                Task.detached(priority: .utility) { ScanStore.save(tree, to: url) }
            }
        } catch HeirloomError.server(404, _) {
            show(byKind: false)
            kindTree = nil
        } catch {
            // Not counted yet, or out of reach for a moment: the last figures stay.
        }
    }

    /// Changes between the map by folder and by kind, at the top of the disk.
    func show(byKind wanted: Bool) {
        guard wanted != byKind, !motion.isTransitioning || !wanted, let new = wanted ? kindCatalog : folderCatalog else { return }
        files = nil
        selectedFile = nil
        withAnimation(.snappy(duration: 0.3)) {
            catalog = new
            focus = FileTree.root
        }
        shownFocus = focus
        rebuild(.swap)
    }

    private func failRefresh(_ error: HeirloomError) {
        scan = nil
        withAnimation(.easeOut(duration: 0.3)) { refreshProgress = nil }
        problem = error
        // Away from home with Tailscale already on: find the Mac mini there without a click.
        if error == .offline, pairing?.remoteURL == nil { reachHomeThroughTailscale(switchAccount: false) }
        // A refused code is not forgotten on its own: the Mac mini may only be restarting.
        // The map stays, the reason shows, and 重新配对 is one click away.
        // Nothing saved and nothing reachable: there is still a window to show, with the reason.
        if catalog == nil, phase != .needsPairing { phase = .ready }
    }

    /// Shows a tree, from the saved copy or the demo.
    func show(_ tree: FileTree) {
        folderCatalog = MapCatalog(tree: tree, volume: volumeOverride)
        catalog = folderCatalog
        focus = FileTree.root
        shownFocus = FileTree.root
        phase = .ready
        rebuild(.swap)
    }

    // MARK: Moving around

    func setMapSize(_ size: CGSize) {
        guard abs(size.width - mapSize.width) > 0.5 || abs(size.height - mapSize.height) > 0.5 else { return }
        let first = mapSize == .zero
        mapSize = size
        rebuild(first ? .popIn : .none)
    }

    var canNavigate: Bool { catalog?.isLive == false }

    /// True when 照片 is on screen as photos rather than as a map.
    var showsPhotos: Bool {
        guard extra == nil, !photosAsFolders, immichURL != nil || isDemo || photos.ready, let catalog, !catalog.byKind else { return false }
        return catalog.tree.path(of: focus) == "/" + RemoteTree.photosName
    }

    /// True when that is Immich's own page: asked for, or the Mac mini cannot list photos yet.
    var showsImmich: Bool { showsPhotos && !isDemo && (photosInImmich || !photos.ready) }

    func openImmich(at photo: LibraryPhoto? = nil) {
        guard let url = immichURL else { return }
        if let photo { immichWeb.show(photo, at: url) } else { immichWeb.open(url) }
        photos.open = nil
        photosInImmich = true
    }

    /// True when the folder on screen is shown as its files rather than as a map: it has no
    /// folders big enough to draw, or its loose files were asked for.
    var showsFiles: Bool { files != nil }

    var canGoUp: Bool { files?.looseOnly == true || focus != FileTree.root }

    /// The server path of a node, like `Family/搬家中转`.
    func serverPath(of index: Int) -> String {
        catalog?.serverPath(of: index) ?? ""
    }

    /// Whether an item is a folder or file on the Mac mini, and not a kind or a stand-in.
    func isPlace(_ item: MapItem) -> Bool { item.isEntry && !serverPath(of: item.id).isEmpty }

    /// Whether a folder has folders inside it big enough for the map.
    private func hasFolders(_ index: Int) -> Bool {
        catalog?.children(of: index).contains { $0.kind == .folder } ?? false
    }

    func open(_ item: MapItem) {
        guard let catalog, canNavigate else { return }
        switch item.kind {
        case .folder where item.id >= 0:
            if byKind, !isPlace(item), !hasFolders(item.id) { flash(String(localized: "这一类都是很小的文件，散在各处。")); return }
            go(to: item.id)
        case .file where item.owner >= 0:
            // A file the flow reached: its folder's files, with this one picked.
            if item.owner != focus { go(to: item.owner) }
            if !showsFiles { showLooseFiles() }
            selectedFile = item.name
        case .small:
            // The loose files (and tiny folders) of the folder they belong to.
            let owner = item.owner >= 0 ? item.owner : item.id >= 0 ? Int(catalog.tree.nodes[item.id].parent) : focus
            guard !serverPath(of: owner).isEmpty || !byKind else {
                flash(String(localized: "这些都很小，散在各处。按文件夹看更好找。"))
                return
            }
            if owner != focus { go(to: owner) }
            showLooseFiles()
        default:
            break
        }
    }

    func go(to index: Int) {
        guard index != focus || files?.looseOnly == true, canNavigate, !motion.isTransitioning else { return }
        folders.close()
        selectedFile = nil
        files = nil
        if index != focus {
            withAnimation(.easeInOut(duration: 0.3)) { focus = index }
            rebuild(.navigate)
        }
        photosAsFolders = false
        showsDropOffPage = false
        extra = nil
        photosInImmich = false
        if showsImmich, let url = immichURL { immichWeb.open(url) }
        if focus != FileTree.root, !hasFolders(focus) {
            files = FolderFiles(path: serverPath(of: focus), looseOnly: false, kind: catalog?.kind(of: focus))
            loadFiles()
        }
    }

    func goUp() {
        if extra != nil { if extra == .media { _ = media.escape() }; return }
        guard let catalog else { return }
        if files?.looseOnly == true {
            files = nil
            selectedFile = nil
            return
        }
        guard focus != FileTree.root else { return }
        go(to: catalog.parent(of: focus))
    }

    /// Opens a folder by its server path, as far as the tree knows it.
    func go(toServerPath path: String) {
        show(byKind: false)
        guard let catalog, let index = catalog.tree.nearestIndex(toPath: RemoteTree.treePath(forServerPath: path)) else { return }
        go(to: index)
    }

    private func showLooseFiles() {
        selectedFile = nil
        files = FolderFiles(path: serverPath(of: focus), looseOnly: true, kind: catalog?.kind(of: focus))
        loadFiles()
    }

    /// Reads the folder's entries straight from the Mac mini's disk.
    func loadFiles() {
        guard let client, let path = files?.path else { return }
        Task {
            do {
                let listing = try await client.browse(path, fresh: true)
                guard files?.path == path else { return }
                files?.listing = listing
                files?.error = nil
            } catch let error as HeirloomError {
                guard files?.path == path else { return }
                files?.error = error
            } catch {}
        }
    }

    /// The flow reaches down to files: for the folders it shows that hold loose files, read
    /// their files from the Mac mini (from its index, so this is quick) and put them on the map.
    private func loadFlowFiles() {
        guard let catalog, let client, !isDemo else { return }
        var wanted: [(index: Int, path: String)] = []
        var queue: [(Int, Int)] = [(focus, 0)]
        while let (index, depth) = queue.first, wanted.count < 30 {
            queue.removeFirst()
            let kids = catalog.tree.children(of: index)
            let hasLoose = kids.isEmpty ? catalog.tree.nodes[index].size > 0
                : kids.contains(where: { catalog.tree.nodes[$0].kind == .smallItems })
            if hasLoose, !serverPath(of: index).isEmpty, catalog.files[index] == nil {
                wanted.append((index, serverPath(of: index)))
            }
            guard depth < 3 else { continue }
            for kid in kids where catalog.tree.nodes[kid].kind == .directory { queue.append((kid, depth + 1)) }
        }
        let missing = wanted.filter { fileLists[$0.path] == nil }
        let ready = wanted.filter { fileLists[$0.path] != nil }
        if !ready.isEmpty { applyFiles(ready) }
        guard !missing.isEmpty else { return }
        fileFetch?.cancel()
        fileFetch = Task {
            await withTaskGroup(of: (String, [BrowseItem]?).self) { group in
                for (_, path) in missing {
                    group.addTask { (path, try? await client.browse(path).items.filter { !$0.isDir }) }
                }
                for await (path, items) in group { fileLists[path] = items ?? [] }
            }
            guard !Task.isCancelled else { return }
            applyFiles(missing)
            rebuild(.update)
        }
    }

    private func applyFiles(_ folders: [(index: Int, path: String)]) {
        guard var catalog else { return }
        // Far below the tree-sized range the small-items stand-ins use (-9 000 − folder).
        var next = -100_000_000 - catalog.files.values.reduce(0) { $0 + $1.count }
        for (index, path) in folders where catalog.files[index] == nil {
            let kind = catalog.kind(of: index)
            catalog.files[index] = (fileLists[path] ?? []).filter { $0.bytes > 0 && kind?.holds($0, in: path) != false }.map { file in
                next -= 1
                return MapItem(id: next, name: file.name, size: UInt64(file.bytes), kind: .file, owner: index)
            }
        }
        self.catalog = catalog
    }

    /// Bubbles show the big picture best: the disk and the first two levels people open.
    /// From the third level (A › a › 1) the folders are few and deep, and the flow shows
    /// where each one's space goes further down.
    func autoMode(for index: Int) -> MapMode {
        if let forcedMode { return forcedMode }
        return level(of: index) >= 3 ? .flow : .bubbles
    }

    /// How deep a folder is, as its path reads: 资料 is 1, 资料 › 搬家中转 is 2,
    /// 资料 › 搬家中转 › 网盘下载 is 3.
    func level(of index: Int) -> Int {
        guard let catalog else { return 0 }
        return catalog.crumbs(to: index).count - 1
    }

    enum Change: Sendable {
        case popIn, swap, update, none, navigate
    }

    func rebuild(_ change: Change) {
        guard let catalog, mapSize.width > 0 else { return }
        if autoMode(for: focus) == .flow { loadFlowFiles() }
        generation += 1
        let wanted = generation
        let mode = autoMode(for: focus)
        self.mode = mode
        let focus = focus, size = mapSize
        if buildsInline {
            install(MapScene.build(mode, catalog: catalog, focus: focus, size: size), change: change)
            return
        }
        Task.detached(priority: .userInitiated) {
            let scene = MapScene.build(mode, catalog: catalog, focus: focus, size: size)
            await MainActor.run {
                guard wanted == self.generation else { return }
                self.install(scene, change: change)
            }
        }
    }

    func rebuildNow() {
        guard let catalog, mapSize.width > 0 else { return }
        generation += 1
        mode = autoMode(for: focus)
        install(MapScene.build(mode, catalog: catalog, focus: focus, size: mapSize), change: .none)
    }

    private func install(_ new: MapScene, change: Change) {
        let previous = scene
        let transition: MapTransition
        switch change {
        case .popIn: transition = .popIn
        case .swap: transition = previous == nil ? .popIn : .swap
        case .none: transition = .none
        case .update: transition = morph(from: previous, to: new, navigating: false)
        case .navigate: transition = morph(from: previous, to: new, navigating: true)
        }
        let leavingFocus = flowFocus
        scene = new
        shownFocus = focus
        flowFocus = nil
        highlighted = nil
        pointer.info = nil
        motion.begin(transition, from: previous, flowFocus: leavingFocus, at: clock())
        animating = true
    }

    private func morph(from previous: MapScene?, to new: MapScene, navigating: Bool) -> MapTransition {
        guard let previous else { return .popIn }
        guard previous.mode == new.mode else { return .swap }
        if navigating, let tree = catalog?.tree {
            let inward = tree.ancestors(of: focus), outward = tree.ancestors(of: shownFocus)
            if inward.contains(shownFocus) {
                return .morph(Morph(outer: previous, inner: new, leavesOuter: true,
                                    anchor: previous.deepestMark(of: Set(inward)), bounds: mapSize))
            }
            if outward.contains(focus) {
                return .morph(Morph(outer: new, inner: previous, leavesOuter: false,
                                    anchor: new.deepestMark(of: Set(outward)), bounds: mapSize))
            }
        }
        return .morph(Morph(outer: previous, inner: new, leavesOuter: true, anchor: nil, bounds: mapSize))
    }

    func transitionEnded() {
        if let location = pointer.location { pointerMoved(to: location) }
    }

    // MARK: Pointer

    func pointerMoved(to location: CGPoint?) {
        pointer.location = location
        guard let location, !motion.isTransitioning, let scene else {
            setTargets([], top: nil, info: nil)
            return
        }
        switch scene {
        case .bubbles(let scene):
            // Bubbles open one level at a time: whatever the pointer is over inside a bubble,
            // the bubble itself is what a click opens, so it is what lights up and is named.
            // The card mentions what is under the pointer inside it.
            let chain = scene.hit(location)
            var card = chain.first.map { info(for: scene.cells[$0].item) }
            if chain.count > 1, let inner = chain.last.map({ scene.cells[$0].item }), inner.kind != .small {
                card?.detail = String(localized: "里面：\(inner.title) · \(Format.size(inner.size))")
            }
            setTargets(Set(chain.prefix(1)), top: chain.first.map { scene.cells[$0].item.id }, info: card)
        case .flow(let scene):
            let bar = scene.hit(location)
            if let bar { flowFocus = bar }
            var top = bar
            while let current = top, let parent = scene.bars[current].parent { top = parent }
            setTargets(bar.map { [$0] } ?? [], top: top.map { scene.bars[$0].item.id },
                       info: bar.map { info(for: scene.bars[$0].item) })
        }
    }

    func listHover(_ item: MapItem?) {
        guard let item, let scene else {
            setTargets([], top: nil, info: nil)
            return
        }
        switch scene {
        case .bubbles(let scene):
            let cell = scene.top.first { scene.cells[$0].item.id == item.id }
            setTargets(cell.map { [$0] } ?? [], top: item.id, info: nil)
        case .flow(let scene):
            let bar = scene.bars.firstIndex { $0.level == 0 && $0.item.id == item.id }
            if let bar { flowFocus = bar }
            setTargets(bar.map { [$0] } ?? [], top: item.id, info: nil)
        }
    }

    private func setTargets(_ targets: Set<Int>, top: Int?, info: HoverInfo?) {
        if motion.targets != targets {
            motion.targets = targets
            animating = true
        }
        if highlighted != top { highlighted = top }
        if pointer.info != info { pointer.info = info }
    }

    func clicked(at location: CGPoint) {
        guard !motion.isTransitioning, let scene else { return }
        switch scene {
        case .bubbles(let scene):
            guard let first = scene.hit(location).first else {
                return back(from: location) { !scene.hit($0).isEmpty }
            }
            open(scene.cells[first].item)
        case .flow(let scene):
            guard let bar = scene.hit(location) else {
                return back(from: location) { scene.hit($0) != nil }
            }
            open(scene.bars[bar].item)
        }
    }

    /// A click beside everything goes up one level, but not from the thin line between two things.
    private func back(from location: CGPoint, hits: (CGPoint) -> Bool) {
        guard canGoUp else { return }
        let near = (0..<8).contains { hits(CGPoint(x: location.x + cos(Double($0) * .pi / 4) * 10, y: location.y + sin(Double($0) * .pi / 4) * 10)) }
        if !near { goUp() }
    }

    func entry(at location: CGPoint) -> MapItem? {
        guard canNavigate, let scene else { return nil }
        switch scene {
        case .bubbles(let scene):
            return scene.hit(location).first.map { scene.cells[$0].item }.flatMap { isPlace($0) ? $0 : nil }
        case .flow(let scene):
            guard let bar = scene.hit(location) else { return nil }
            return isPlace(scene.bars[bar].item) ? scene.bars[bar].item : nil
        }
    }

    private func info(for item: MapItem) -> HoverInfo {
        let total = Double(catalog?.totalBytes ?? 1)
        let detail: String
        switch item.kind {
        case .free: detail = String(localized: "大硬盘上还空着的地方")
        case .hidden, .unscanned: detail = String(localized: "系统、快照和隐藏文件")
        case .small: detail = String(localized: "这里散落的文件和小文件夹，点开看")
        case .folder, .file:
            detail = byKind && item.id >= 0 && !isPlace(item) ? String(localized: "点开看都在哪些文件夹里")
                : item.id >= 0 ? (catalog?.tree.path(of: item.id) ?? "").split(separator: "/").joined(separator: " › ") : ""
        }
        return HoverInfo(title: item.title, size: Format.size(item.size),
                         share: Format.percent(Double(item.size) / max(total, 1)), detail: detail)
    }

    // MARK: Opening things on the Mac mini

    /// Shows a folder of the map in the Finder, through the Mac mini's file share.
    func reveal(_ item: MapItem) {
        guard isPlace(item) else { return }
        revealServerPath(serverPath(of: item.id), select: true)
    }

    func revealServerPath(_ path: String, select: Bool) {
        withLocalURL(path) { url in
            if select {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// Opens a file of the folder on screen with this Mac's default app for it.
    func openFile(_ name: String) {
        guard let path = files?.path else { return }
        let item = files?.items.first { $0.name == name }
        if item?.isDir == true {
            // The map leaves out small folders; those open as a page of their own.
            let inside = Paths.join(path, name)
            let known = catalog.flatMap { $0.tree.nearestIndex(toPath: $0.treePath(forServerPath: inside, near: focus)) }
            if let known, serverPath(of: known) == inside { go(to: known) } else { folders.open(inside) }
            return
        }
        openServerPath(Paths.join(path, name))
    }

    func openServerPath(_ path: String) { withLocalURL(path) { NSWorkspace.shared.open($0) } }

    /// Looks at a file of the folder on screen without leaving the app.
    func lookInside(_ name: String) {
        guard let files, let item = files.items.first(where: { $0.name == name }) else { return }
        if item.isDir { openFile(name); return }
        selectedFile = name
        folders.look(at: Paths.join(files.path, name), among: files.items.filter { !$0.isDir }.map { Paths.join(files.path, $0.name) })
    }

    func revealFile(_ name: String) {
        guard let path = files?.path else { return }
        revealServerPath(Paths.join(path, name), select: true)
    }

    func copyPath(_ name: String) {
        guard let path = files?.path else { return }
        copyServerPath(Paths.join(path, name))
    }

    func copyServerPath(_ path: String) {
        withLocalURL(path) { url in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
            self.flash(String(localized: "已拷贝路径"))
        }
    }

    /// The local URL of a server path through the file share, mounting it when needed.
    func localURL(_ path: String) async -> URL? {
        guard let mounts else { return nil }
        return try? await mounts.localURL(for: path)
    }

    /// The local URL of a server path, only if its share is already mounted: used for
    /// thumbnails, which should never bring up a sign-in window by themselves.
    func mountedURL(_ path: String) -> URL? {
        guard let host = pairing?.baseURL?.host(), !isDemo else { return nil }
        if let root = mounts?.localRoot { return root.appending(path: path) }
        for option in ShareMap.candidates(for: path) {
            if let root = Mounts.existingMount(host: host, share: option.share) {
                return option.rest.isEmpty ? root : root.appending(path: option.rest)
            }
        }
        return nil
    }

    /// Connects the share when needed. Without `failed` the reason shows at the bottom of the window.
    func withLocalURL(_ path: String, failed: ((String) -> Void)? = nil, _ action: @escaping (URL) -> Void) {
        let failed = failed ?? { self.flash($0) }
        guard let mounts else {
            failed(String(localized: "演示模式里打不开文件。"))
            return
        }
        Task {
            do {
                let url = try await mounts.localURL(for: path)
                action(url)
            } catch {
                failed((error as? MountError)?.message ?? String(localized: "连不上 Mac mini 的共享"))
            }
        }
    }

    func flash(_ text: String) {
        noticeTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { notice = text }
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { notice = nil }
        }
    }

    // MARK: Shares

    /// The shares opening files needs: 资料 and 照片.
    static let mainShares = ["Family", "Photos"]

    /// Whether 资料 and 照片 are connected on this Mac.
    var sharesConnected: Bool {
        guard let host = pairing?.baseURL?.host(), !isDemo else { return false }
        if mounts?.localRoot != nil { return true }
        return Self.mainShares.allSatisfy { Mounts.existingMount(host: host, share: $0) != nil }
    }
    @Published var connectingShares = false

    /// Connects 资料 and 照片 once, with macOS's own sign-in window. After that the app
    /// reconnects them quietly whenever it opens.
    func connectShares(quietly: Bool = false) {
        guard let mounts, !connectingShares else { return }
        connectingShares = true
        Task {
            var failed: MountError?
            for share in Self.mainShares {
                do { _ = try await mounts.mountPoint(share: share, quietly: quietly) } catch let e as MountError { failed = e } catch {}
            }
            connectingShares = false
            if failed == nil {
                UserDefaults.standard.set(true, forKey: "connectShares")
                if !quietly { flash(String(localized: "已连上 Mac mini 的共享，打开文件不用再等。")) }
            } else if !quietly, let failed {
                flash(failed.message)
            }
            objectWillChange.send()
        }
    }

    // MARK: Drop-off

    /// Files dragged onto the window: copied into Drop-off and checked one by one.
    func drop(_ urls: [URL]) -> Bool {
        guard let client, let mounts, !urls.isEmpty else {
            flash(String(localized: "演示模式里不能放文件。"))
            return false
        }
        transfers.onFinished = { [weak self] in
            self?.loadDropOff()
            self?.refresh()
        }
        transfers.add(urls, client: client, mounts: mounts)
        loadDropOff()
        if menu != .dropOff { show(menu: .dropOff) }
        return true
    }

    func loadDropOff() {
        guard let client, !isDemo else { return }
        Task {
            if let listing = try? await client.browse(Paths.dropOff, fresh: true) { dropOff = listing }
        }
    }

    /// A move out of Drop-off waiting for the user's yes.
    struct PendingMove: Equatable {
        let name: String
        let target: String
        var title: String { RemoteTree.treePath(forServerPath: target).split(separator: "/").joined(separator: " › ") }
    }
    @Published var pendingMove: PendingMove?
    @Published var moving = false

    /// Folders something in Drop-off can go to: the folder on screen, then the folders in 资料.
    var moveTargets: [(title: String, path: String)] {
        guard let catalog, let folders = folderCatalog else { return [] }
        var out: [(String, String)] = []
        let here = serverPath(of: focus)
        if here.hasPrefix("Family/"), !here.hasPrefix(Paths.dropOff), focus != FileTree.root {
            out.append((String(localized: "这里：\(catalog.tree.name(of: focus))"), here))
        }
        if let family = folders.tree.index(ofPath: RemoteTree.treePath(forServerPath: "Family")) {
            for item in folders.children(of: family) where item.kind == .folder && item.id >= 0 {
                let path = folders.serverPath(of: item.id)
                if path != Paths.staging, path != here { out.append((item.title, path)) }
            }
        }
        return out
    }

    /// Moves one thing out of Drop-off, after the user said yes. Never replaces anything.
    func confirmMove() {
        guard let move = pendingMove, let mounts, !moving else { return }
        moving = true
        Task {
            defer { moving = false; pendingMove = nil }
            do {
                let from = try await mounts.localURL(for: Paths.join(Paths.dropOff, move.name))
                let folder = try await mounts.localURL(for: move.target)
                let to = folder.appending(path: move.name)
                if FileManager.default.fileExists(atPath: to.path) {
                    flash(String(localized: "「\(move.title)」里已经有「\(move.name)」，没有移动，什么都没改。"))
                    return
                }
                try await Task.detached { try FileManager.default.moveItem(at: from, to: to) }.value
                flash(String(localized: "「\(move.name)」已经移到 \(move.title)。"))
                loadDropOff()
            } catch let e as MountError {
                flash(e.message)
            } catch {
                flash(String(localized: "没能移动「\(move.name)」：\(error.localizedDescription)"))
            }
        }
    }

    func showDropOff() {
        show(menu: .dropOff)
        loadDropOff()
    }

    /// How many things wait in Drop-off, from the fresh listing or else the tree.
    var dropOffCount: Int? {
        if let dropOff { return dropOff.items.count }
        guard let catalog = folderCatalog, let index = catalog.tree.index(ofPath: RemoteTree.treePath(forServerPath: Paths.dropOff)) else { return nil }
        return catalog.tree.children(of: index).reduce(0) { $0 + max(1, Int(catalog.tree.nodes[$1].itemCount)) }
    }

    // MARK: For still pictures

    func present(_ tree: FileTree, mode: MapMode?, theme: Theme, focus: Int, mapSize: CGSize,
                 live: ScanStatus? = nil) {
        forcedMode = mode
        self.theme = theme
        catalog = MapCatalog(tree: tree, volume: volumeOverride, isLive: live != nil)
        folderCatalog = catalog
        scan = live
        self.focus = focus
        shownFocus = focus
        self.mapSize = mapSize
        phase = .ready
        if focus != FileTree.root, !hasFolders(focus) {
            files = FolderFiles(path: serverPath(of: focus), looseOnly: false)
        }
        rebuildNow()
        motion.settle()
    }

    /// Puts made-up files in the folder on screen, for pictures.
    func presentFiles(_ items: [BrowseItem], selected: String?) {
        guard var shown = files else { return }
        shown.listing = Listing(path: shown.path, name: "", bytes: items.reduce(0) { $0 + $1.bytes }, scannedAt: Date(), items: items)
        files = shown
        selectedFile = selected
    }

    /// The map by kind, with a kind opened when `names` says so.
    func presentKinds(_ tree: FileTree, names: [String]) {
        kindTree = tree
        guard names != ["off"], let kinds = kindCatalog else { return }
        catalog = kinds
        for name in names {
            guard let next = kinds.items(in: focus).first(where: { $0.title == name }) else { continue }
            focus = next.id
        }
        shownFocus = focus
        rebuildNow()
        motion.settle()
    }

    func presentDisks(_ list: [DiskSummary]) {
        disks = list
    }

    func presentSwap(to newMode: MapMode, after seconds: Double) {
        guard let catalog else { return }
        let start = Date()
        forcedMode = newMode
        mode = newMode
        generation += 1
        install(MapScene.build(newMode, catalog: catalog, focus: focus, size: mapSize), change: .swap)
        _ = motion.advance(to: start)
        _ = motion.advance(to: start.addingTimeInterval(seconds))
    }

    func presentMove(to index: Int, after seconds: Double) {
        guard let catalog else { return }
        focus = index
        mode = autoMode(for: index)
        let start = Date()
        install(MapScene.build(mode, catalog: catalog, focus: index, size: mapSize), change: .navigate)
        _ = motion.advance(to: start)
        _ = motion.advance(to: start.addingTimeInterval(seconds))
    }

    func presentPairing() {
        phase = .needsPairing
    }
}
