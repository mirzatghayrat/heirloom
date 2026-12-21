import AppKit
import Foundation
import HostCore
import ServiceManagement
import SwiftUI

/// Runs the host checklist on the Mac that carries the big disk: looks at every line, does what
/// Heirloom may do itself (register the service, set up the photo library), and sends the owner
/// to the one place macOS wants their own click.
@MainActor
final class HostController: ObservableObject {
    @Published private(set) var list = HostChecklist()
    @Published private(set) var notes: [HostPart: String] = [:]
    @Published var choosingDisk = false
    @Published private(set) var flash: String?
    /// The photo library's new admin account, shown once right after Heirloom created it.
    @Published var newAdmin: (email: String, password: String)?

    let layout: HostLayout
    private let agent = HostAgent()
    /// Lines Heirloom is working on itself; a refresh does not overwrite them.
    private var busy: [HostPart: String] = [:]
    private var refreshing = false
    private var timer: Timer?

    init(layout: HostLayout = HostLayout(home: URL(filePath: NSHomeDirectory()), bundle: Bundle.main.bundleURL,
                                         version: HostProxy.version(info: Bundle.main.infoDictionary ?? [:]))) {
        self.layout = layout
    }

    var config: HostConfig? { HostConfig.load(layout) }
    var immichFolder: URL { layout.root.appending(path: "immich", directoryHint: .isDirectory) }
    var secrets: HostSecrets { HostSecrets(root: layout.dataDir) }

    /// Whether this Mac looks like the home host: it has been set up as one, or a big disk is attached.
    static func isHostCandidate(layout: HostLayout? = nil) -> Bool {
        let l = layout ?? HostController().layout
        return HostConfig.load(l) != nil || HostDisk.looksLikeHost(HostDisk.candidates())
    }

    func start() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: Looking

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        let config = self.config
        let agentStatus: SMAppService.Status = { agent.refresh(); return agent.status }()
        let port = config?.port ?? 8091
        let fetch: @Sendable () async throws -> HostReport = { try await Self.report(port: port) }
        let wanted = Self.sharedFolders(config)
        let probes: [HostPart: HostProbe] = [
            .disk: LocalDiskProbe(config: config),
            .service: ServiceProbe(agent: agentStatus, fetch: fetch),
            .readDisk: ServiceReportProbe(part: .readDisk, fetch: fetch),
            .finder: ServiceReportProbe(part: .finder, fetch: fetch),
            .converter: ServiceReportProbe(part: .converter, fetch: fetch),
            .docker: DockerProbe(),
            .immich: ImmichProbe(folder: immichFolder, fetch: fetch),
            .tailscale: TailscaleProbe(),
            .energy: EnergyProbe(),
            .autoLogin: AutoLoginProbe(),
            .sharing: SharingProbe(wanted: wanted),
            .pairing: ServiceReportProbe(part: .pairing, fetch: fetch),
        ]
        Task {
            let results = await withTaskGroup(of: ProbeResult.self) { group in
                for (part, probe) in probes { group.addTask { await probe.run(for: part) } }
                var out: [ProbeResult] = []
                for await r in group { out.append(r) }
                return out
            }
            var next = HostChecklist()
            for r in results { next.record(r) }
            for (part, words) in busy where next.state(part) != .done { next.update(part, .working(words)) }
            withAnimation(.smooth(duration: 0.35)) { self.list = next }
            self.notes = Self.notes(config: config, report: try? await fetch())
            self.refreshing = false
            self.doOwnSteps(config: config, status: agentStatus)
        }
    }

    /// What Heirloom does without asking: start the service once the disk is chosen, and set
    /// up a fresh photo library once Docker runs.
    private func doOwnSteps(config: HostConfig?, status: SMAppService.Status) {
        if config != nil, status == .notRegistered || status == .notFound {
            try? agent.register()
        }
        if case .working(let words) = list.state(.immich), words == ImmichProbe.notInstalled,
           busy[.immich] == nil, let photos = config?.volumes["photos"] {
            installImmich(photosMount: photos)
        }
    }

    static func report(port: Int) async throws -> HostReport {
        let url = URL(string: "http://127.0.0.1:\(port)/api/v1/host")!
        let (data, response) = try await localSession.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(HostReport.self, from: data)
    }

    static let localSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]
        c.timeoutIntervalForRequest = 4
        return URLSession(configuration: c)
    }()

    static func sharedFolders(_ config: HostConfig?) -> [String] {
        guard let config else { return [] }
        var out = ["photos", "family"].compactMap { config.volumes[$0] }
        if let family = config.volumes["family"], let transfer = config.transferFolder {
            out.append((family as NSString).appendingPathComponent(transfer))
        }
        return out
    }

    static func notes(config: HostConfig?, report: HostReport?) -> [HostPart: String] {
        var out: [HostPart: String] = [:]
        if let config {
            let names = ["photos", "family", "arslan"].compactMap { config.volumes[$0].map { ($0 as NSString).lastPathComponent } }
            out[.disk] = names.joined(separator: Format.listComma) + String(localized: " 都在")
        }
        if let report {
            out[.service] = String(localized: "在运行 · Heirloom \(report.version)")
            out[.readDisk] = String(localized: "能读大硬盘")
            out[.finder] = String(localized: "已经允许")
            out[.converter] = String(localized: "硬件转码")
            out[.immich] = String(localized: "在运行 · \(ImmichSetup.version)")
            out[.pairing] = String(localized: "已配对 \(report.paired) 台 MacBook")
        }
        out[.docker] = String(localized: "OrbStack 在运行")
        out[.tailscale] = String(localized: "已经连上")
        out[.energy] = String(localized: "不睡眠 · 断电恢复后自动开机")
        out[.autoLogin] = String(localized: "开机自动登录这个账号")
        out[.sharing] = String(localized: "已共享，没有客人访问")
        return out
    }

    // MARK: Doing

    func act(_ part: HostPart, _ action: HostAction) {
        switch action {
        case .openSettings(let pane):
            NSWorkspace.shared.open(pane.url)
        case .openApp(let name):
            NSWorkspace.shared.open(URL(filePath: "/Applications/\(name).app"))
        case .install(let key):
            guard let download = PinnedDownload.named(key) else { return }
            work(part, String(localized: "正在下载 \(download.name) \(download.version)（会核对文件指纹）")) {
                try await download.install()
            }
        case .energySettings:
            if EnergySettings.apply() { refresh() }
        case .chooseDisk:
            choosingDisk = true
        case .showPairingCode:
            if let code = secrets.read("pairing.token") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
                say(String(localized: "配对码已复制。到 MacBook 的 Heirloom 里粘贴。"))
            } else {
                say(String(localized: "后台服务还没生成配对码，等它起来再试。"))
            }
        case .upgradeImmich:
            guard let photos = config?.volumes["photos"] else { return }
            let folder = immichFolder
            let upgrade = ImmichUpgrade(composeFolder: folder, backups: layout.root.appending(path: "backups"),
                                        docker: OrbDocker(),
                                        beforePull: { try ImmichSetup.write(to: folder, photosMount: photos) })
            work(part, String(localized: "正在备份照片库的数据库，然后升级")) { try await upgrade.run() }
        }
    }

    /// Saves the chosen volumes and starts the service.
    func choose(volumes: [String: String]) {
        var config = self.config ?? HostConfig(volumes: [:])
        config.volumes = volumes
        do {
            try config.save(layout)
            choosingDisk = false
            try? agent.register()
            refresh()
        } catch {
            say(String(localized: "没能保存：\(error.localizedDescription)"))
        }
    }

    private func installImmich(photosMount: String) {
        let folder = immichFolder, secrets = self.secrets
        work(.immich, String(localized: "正在装照片库（第一次要下载几个 G）")) {
            try ImmichSetup.write(to: folder, photosMount: photosMount)
            try await OrbDocker().compose(["up", "-d"], in: folder)
            let api = ImmichHTTP()
            for _ in 0..<120 where (try? await api.isInitialized()) == nil {
                try await Task.sleep(for: .seconds(5))
            }
            switch try await ImmichBootstrap(api: api).run() {
            case .created(let email, let password, let key):
                try secrets.write("immich.key", key)
                ImmichAdmin.save(email: email, password: password)
                await MainActor.run { self.newAdmin = (email, password) }
            case .alreadySetUp:
                break
            }
        }
    }

    private func work(_ part: HostPart, _ words: String, _ job: @escaping () async throws -> Void) {
        busy[part] = words
        list.update(part, .working(words))
        Task {
            do { try await job() } catch { say((error as? LocalizedError)?.errorDescription ?? String(localized: "没做成：\(error.localizedDescription)")) }
            busy[part] = nil
            refresh()
        }
    }

    private func say(_ words: String) {
        flash = words
        Task {
            try? await Task.sleep(for: .seconds(5))
            if flash == words { flash = nil }
        }
    }
}

/// The disk line, looked at on this Mac: every chosen volume mounted.
struct LocalDiskProbe: HostProbe {
    let config: HostConfig?
    func check() async -> HostState {
        guard let config, !config.volumes.isEmpty else {
            return .owner(String(localized: "选出大硬盘上放照片、家庭文件和 Arslan 的三个卷"), action: .chooseDisk)
        }
        let missing = config.volumes.filter { !FileManager.default.fileExists(atPath: $0.value) }
            .keys.sorted().map { HostReport.roleNames[$0] ?? $0 }
        return missing.isEmpty ? .done : .problem(String(localized: "大硬盘没接上，或者找不到：\(missing.joined(separator: Format.listComma))"))
    }
}

/// The service line: the login item is allowed and the service answers.
struct ServiceProbe: HostProbe {
    let agent: SMAppService.Status
    let fetch: @Sendable () async throws -> HostReport
    func check() async -> HostState {
        switch agent {
        case .requiresApproval:
            return .owner(String(localized: "在“登录项”里允许 Heirloom 在后台运行"), action: .openSettings(.loginItems))
        case .enabled:
            return (try? await fetch()) != nil ? .done : .working(String(localized: "后台服务正在起来"))
        default:
            return .working(String(localized: "正在启动后台服务"))
        }
    }
}

/// The photo library line: Heirloom's own Immich, a newer pinned version, or one it must not touch.
struct ImmichProbe: HostProbe {
    static let notInstalled = String(localized: "照片库还没装好")
    let folder: URL
    let fetch: @Sendable () async throws -> HostReport

    func check() async -> HostState {
        let ours = FileManager.default.fileExists(atPath: folder.appending(path: "docker-compose.yml").path)
        let running = await Self.runningVersion()
        if !ours {
            // Another Immich on this Mac (the current host's): never a second one on top of it.
            let other = await Self.containerExists()
            if running != nil || other {
                return .problem(String(localized: "这台 Mac 上已经有一套照片库，Heirloom 不会动它"))
            }
            return .working(Self.notInstalled)
        }
        guard let running else { return .working(String(localized: "照片库正在起来")) }
        if running != ImmichSetup.version {
            return .owner(String(localized: "照片库有新版本 \(ImmichSetup.version)（现在 \(running)），升级前会先备份数据库"), action: .upgradeImmich)
        }
        return (try? await fetch())?.state(for: .immich) ?? .working(String(localized: "等后台服务确认照片库"))
    }

    /// An Immich container, running or stopped, that Heirloom did not set up.
    static func containerExists() async -> Bool {
        guard let docker = HostShell.first(DockerProbe.candidates),
              let r = await HostShell.run(docker, ["ps", "-a", "--filter", "name=immich", "--format", "{{.Names}}"], timeout: 15),
              r.status == 0 else { return true }   // cannot tell: assume there is one, install nothing
        return !String(decoding: r.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func runningVersion() async -> String? {
        guard let (data, _) = try? await HostController.localSession.data(from: URL(string: "http://127.0.0.1:2283/api/server/version")!),
              let v = try? JSONSerialization.jsonObject(with: data) as? [String: Int],
              let major = v["major"], let minor = v["minor"], let patch = v["patch"] else { return nil }
        return "v\(major).\(minor).\(patch)"
    }
}

/// The photo library's admin account, kept in the Keychain (shown once in the checklist).
enum ImmichAdmin {
    static let service = "dev.aralem.heirloom.immich-admin"

    static func save(email: String, password: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: email]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(password.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
