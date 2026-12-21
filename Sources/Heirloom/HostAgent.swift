import Foundation
import HostCore
import ServiceManagement

/// The login agent that runs the home host (Contents/Helpers/HeirloomHost). Registering it is
/// what puts "Heirloom" in System Settings › General › Login Items; macOS lets the owner turn
/// it off there, and `status` says so.
@MainActor
final class HostAgent: ObservableObject {
    static let label = "dev.aralem.heirloom.host"
    private let service = SMAppService.agent(plistName: label + ".plist")
    @Published private(set) var status: SMAppService.Status

    init() { status = service.status }

    func refresh() { status = service.status }

    func register() throws {
        defer { refresh() }
        try service.register()
    }

    func unregister() async throws {
        defer { refresh() }
        try await service.unregister()
    }

    /// After an update on the host, the running helper still belongs to the old app: restart it
    /// once. (The helper also notices the new version by itself within a few seconds.)
    nonisolated static func needsRestart(last: String?, current: String, enabled: Bool) -> Bool {
        enabled && last != current
    }

    /// Called at launch: restarts the host service when this is a new version of Heirloom.
    func restartAfterUpdate() {
        let key = "hostAgentVersion"
        let current = HostProxy.version(info: Bundle.main.infoDictionary ?? [:])
        if Self.needsRestart(last: UserDefaults.standard.string(forKey: key), current: current, enabled: status == .enabled) {
            restart()
        }
        UserDefaults.standard.set(current, forKey: key)
    }

    /// Stops the helper and the service; launchd starts them again at once.
    func restart() {
        let p = Process()
        p.executableURL = URL(filePath: "/bin/launchctl")
        p.arguments = ["kickstart", "-k", "gui/\(getuid())/\(Self.label)"]
        try? p.run()
        p.waitUntilExit()
    }

    /// `Heirloom --host-agent register|unregister|restart|status`: for setting up and checking
    /// the host from a terminal. Prints the status and exits.
    static func command(_ arguments: [String]) {
        let agent = HostAgent()
        let verb = arguments.drop(while: { $0 != "--host-agent" }).dropFirst().first ?? "status"
        do {
            switch verb {
            case "register": try agent.register()
            case "unregister":
                let done = DispatchSemaphore(value: 0)
                Task { @MainActor in
                    do { try await agent.unregister() } catch { print("unregister: \(error.localizedDescription)") }
                    done.signal()
                }
                while done.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date() + 0.05) }
            case "restart": agent.restart()
            default: break
            }
        } catch {
            print("\(verb): \(error.localizedDescription)")
        }
        agent.refresh()
        let names: [SMAppService.Status: String] = [.notRegistered: "not registered", .enabled: "enabled",
                                                      .requiresApproval: "requires approval", .notFound: "not found"]
        print(names[agent.status] ?? "unknown")
    }
}
