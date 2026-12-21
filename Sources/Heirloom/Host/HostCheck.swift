import Foundation

/// One line of the "这台主机" checklist: a part the home host needs.
enum HostPart: String, CaseIterable, Sendable {
    case disk, service, readDisk, finder, converter, docker, immich, tailscale, energy, autoLogin, sharing, pairing

    /// Parts that must be done before this one can be.
    var needs: [HostPart] {
        switch self {
        case .disk, .docker, .tailscale, .energy, .autoLogin: []
        case .service, .sharing: [.disk]
        case .readDisk, .pairing: [.service]
        case .finder, .converter: [.readDisk]
        case .immich: [.docker, .disk]
        }
    }

    /// Recommended, not required: the host works without it.
    var isOptional: Bool { self == .autoLogin || self == .finder }
}

/// The System Settings pages the owner is sent to; only they may change these.
enum SettingsPane: String, Sendable {
    case fullDiskAccess = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    case automation = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
    case loginItems = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    case users = "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension"
    case fileSharing = "x-apple.systempreferences:com.apple.preferences.sharing?Services_PersonalFileSharing"

    var url: URL { URL(string: rawValue)! }
}

/// What the button on an owner's line does.
enum HostAction: Equatable, Sendable {
    case openSettings(SettingsPane)
    case install(String)          // a pinned download Heirloom checks and opens: "orbstack", "tailscale"
    case openApp(String)          // an installed app the owner finishes in: "Tailscale", "OrbStack"
    case energySettings           // one administrator prompt
    case chooseDisk
    case showPairingCode
    case upgradeImmich            // database dump first, then the pinned images
}

enum HostState: Equatable, Sendable {
    case done
    case working(String)
    case owner(String, action: HostAction)
    case problem(String)
    case waiting
}

/// Answers whether a part works, by looking: never by remembering.
protocol HostProbe: Sendable {
    func check() async -> HostState
}

/// A probe's answer. Only `HostProbe.run(for:)` makes one: the checklist takes `.done` from
/// nowhere else.
struct ProbeResult: Sendable {
    let part: HostPart
    let state: HostState
    fileprivate init(part: HostPart, state: HostState) {
        self.part = part
        self.state = state
    }
}

extension HostProbe {
    func run(for part: HostPart) async -> ProbeResult {
        ProbeResult(part: part, state: await check())
    }
}

struct HostChecklist: Sendable {
    private var stored: [HostPart: HostState] = [:]

    /// The line as shown: waiting while anything it needs is not done.
    func state(_ part: HostPart) -> HostState {
        if part.needs.contains(where: { state($0) != .done }) { return .waiting }
        return stored[part] ?? .waiting
    }

    /// Progress the app itself reports ("正在下载…"). A tick is refused: only probes give one.
    mutating func update(_ part: HostPart, _ state: HostState) {
        guard state != .done else { return }
        stored[part] = state
    }

    mutating func record(_ result: ProbeResult) {
        stored[result.part] = result.state
    }

    /// The line to show first: a required part not done whose needs are met, then a
    /// recommended one; nil when everything is done.
    func next() -> HostPart? {
        let open = HostPart.allCases.filter { state($0) != .done && !$0.needs.contains { state($0) != .done } }
        return open.first { !$0.isOptional } ?? open.first
    }

    /// Every required part works.
    var isReady: Bool { HostPart.allCases.allSatisfy { $0.isOptional || state($0) == .done } }
}
