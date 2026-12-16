import Foundation

/// Reaching the Mac mini from outside the home through the Tailscale app on this Mac: switch to
/// the account the Mac mini is on, connect, and find the Mac mini among that account's devices.
/// Everything goes through the `Tailscale` command the app ships with.
nonisolated enum TailscaleLink {
    static let cli = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
    static var installed: Bool { FileManager.default.isExecutableFile(atPath: cli) }

    struct Account: Equatable {
        let id: String
        let tailnet: String
        let active: Bool
    }

    struct State: Equatable {
        var running = false
        var tailnet: String?
        /// The Tailscale names (name.tailnet.ts.net) of the other devices that are online. Names,
        /// not 100.x addresses: macOS allows plain HTTP only to the ts.net domain (Info.plist).
        var peers: [String] = []
    }

    /// Runs the Tailscale command; gives up after `timeout` seconds.
    static func run(_ arguments: [String], timeout: TimeInterval = 20) async -> (status: Int32, output: String) {
        await withCheckedContinuation { done in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: cli)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.terminationHandler = { p in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                done.resume(returning: (p.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
            do { try process.run() } catch {
                done.resume(returning: (-1, error.localizedDescription))
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
    }

    /// `tailscale switch --list`: "ID  Tailnet  Account", the active account marked with *.
    static func parseAccounts(_ text: String) -> [Account] {
        text.split(separator: "\n").dropFirst().compactMap { line in
            let cols = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard cols.count >= 3 else { return nil }
            return Account(id: cols[0], tailnet: cols[1], active: cols[2].hasSuffix("*"))
        }
    }

    static func accounts() async -> [Account] {
        parseAccounts(await run(["switch", "--list"]).output)
    }

    static func parseState(_ data: Data) -> State {
        guard let j = try? JSON.parse(data) else { return State() }
        var s = State()
        s.running = j["BackendState"].string == "Running"
        s.tailnet = j["CurrentTailnet"]["Name"].string
        if case .object(let peers) = j["Peer"] {
            s.peers = peers.values.compactMap { p in
                guard p["Online"].bool == true, let name = p["DNSName"].string, !name.isEmpty else { return nil }
                return name.hasSuffix(".") ? String(name.dropLast()) : name
            }
        }
        return s
    }

    static func state() async -> State {
        parseState(Data(await run(["status", "--json"]).output.utf8))
    }

    /// Asks each online device, without the pairing code, whether it is a Heirloom service;
    /// returns "address:8091" of the first that is.
    static func findHeirloom(among peers: [String]) async -> String? {
        let c = HeirloomClient.direct()
        c.timeoutIntervalForRequest = 4
        let session = URLSession(configuration: c)
        for host in peers {
            guard let url = URL(string: "http://\(host):8091/api/v1/health") else { continue }
            do {
                let (data, response) = try await session.data(from: url)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                let service = (try? JSON.parse(data))?["service"].string
                AppModel.log.info("tailscale: probe answered \(code) \(service ?? "-")")
                if code == 200, service == "heirloom" { return "\(host):8091" }
            } catch {
                AppModel.log.info("tailscale: probe failed \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public) \((error as NSError).localizedDescription, privacy: .public)")
            }
        }
        return nil
    }
}
