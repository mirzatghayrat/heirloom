import Foundation

/// Runs a program and returns its exit status and output, or nil when it is missing or took
/// longer than `timeout` seconds (it is stopped then).
enum HostShell {
    static func run(_ path: String, _ arguments: [String], timeout: Double = 10) async -> (status: Int32, out: Data)? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return await withCheckedContinuation { done in
            let p = Process()
            p.executableURL = URL(filePath: path)
            p.arguments = arguments
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            let gate = NSLock()
            nonisolated(unsafe) var answered = false
            func answer(_ value: (Int32, Data)?) {
                gate.lock(); defer { gate.unlock() }
                guard !answered else { return }
                answered = true
                done.resume(returning: value)
            }
            do { try p.run() } catch { answer(nil); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if p.isRunning { p.terminate(); answer(nil) }
            }
            DispatchQueue.global().async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                answer((p.terminationStatus, data))
            }
        }
    }

    static func first(_ candidates: [String]) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// What the service says about the parts only it can see (`GET /api/v1/host`).
struct HostReport: Decodable, Equatable, Sendable {
    var version: String
    var disk: [String: String]          // role -> "ok" | "missing"
    var diskAccess: String              // "ok" | "denied" | "unknown"
    var finder: String                  // "ok" | "denied" | "untried"
    var converter: String               // "ok" | "missing" | "failed"
    var immich: String                  // "ok" | "nokey" | "down" | "absent"
    var paired: Int

    enum CodingKeys: String, CodingKey {
        case version, disk, finder, converter, immich, paired
        case diskAccess = "disk_access"
    }

    static let roleNames = ["photos": String(localized: "照片"), "family": String(localized: "家庭文件"), "arslan": "Arslan"]

    func state(for part: HostPart) -> HostState {
        switch part {
        case .service:
            return .done
        case .disk:
            if disk.isEmpty { return .owner(String(localized: "选出大硬盘上放照片、家庭文件和 Arslan 的三个卷"), action: .chooseDisk) }
            let missing = disk.filter { $0.value != "ok" }.keys.sorted().map { Self.roleNames[$0] ?? $0 }
            return missing.isEmpty ? .done : .problem(String(localized: "大硬盘没接上，或者找不到：\(missing.joined(separator: Format.listComma))"))
        case .readDisk:
            switch diskAccess {
            case "ok": return .done
            case "denied": return .owner(String(localized: "让 Heirloom 读大硬盘：在“完全磁盘访问权限”里打开 Heirloom"), action: .openSettings(.fullDiskAccess))
            default: return .working(String(localized: "正在确认能不能读大硬盘"))
            }
        case .finder:
            switch finder {
            case "ok": return .done
            case "denied": return .owner(String(localized: "允许 Heirloom 用访达挪文件：在“自动化”里打开 Heirloom 下面的“访达”"), action: .openSettings(.automation))
            default: return .owner(String(localized: "第一次整理文件时，macOS 会问能不能让 Heirloom 用访达，点“好”"), action: .openSettings(.automation))
            }
        case .converter:
            switch converter {
            case "ok": return .done
            case "missing": return .problem(String(localized: "转换工具不见了，重新安装 Heirloom 试试"))
            default: return .problem(String(localized: "转换工具没能用这台 Mac 的硬件转码"))
            }
        case .immich:
            switch immich {
            case "ok": return .done
            case "nokey": return .working(String(localized: "正在给照片库建管理账号"))
            case "down": return .problem(String(localized: "照片库没在运行"))
            default: return .working(String(localized: "照片库还没装好"))
            }
        case .pairing:
            return paired > 0 ? .done : .owner(String(localized: "在 MacBook 的 Heirloom 里填这台主机的配对码"), action: .showPairingCode)
        case .docker, .tailscale, .energy, .autoLogin, .sharing:
            return .waiting
        }
    }
}

/// A line the service answers for.
struct ServiceReportProbe: HostProbe {
    let part: HostPart
    let fetch: @Sendable () async throws -> HostReport
    func check() async -> HostState {
        guard let report = try? await fetch() else {
            return part == .service ? .working(String(localized: "后台服务还没起来")) : .waiting
        }
        return report.state(for: part)
    }
}

struct DockerProbe: HostProbe {
    static let candidates = [NSHomeDirectory() + "/.orbstack/bin/docker", "/usr/local/bin/docker", "/opt/homebrew/bin/docker"]
    func check() async -> HostState {
        guard let docker = HostShell.first(Self.candidates) else {
            return .owner(String(localized: "装 Docker（用 OrbStack）"), action: .install("orbstack"))
        }
        guard let r = await HostShell.run(docker, ["info", "--format", "{{.ServerVersion}}"], timeout: 15), r.status == 0 else {
            return .owner(String(localized: "打开 OrbStack，按它的提示允许它的助手和读大硬盘"), action: .openApp("OrbStack"))
        }
        return .done
    }
}

struct TailscaleProbe: HostProbe {
    static let candidates = ["/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale"]

    func check() async -> HostState {
        guard let ts = HostShell.first(Self.candidates) else {
            return .owner(String(localized: "装 Tailscale，在外面也能连回家"), action: .install("tailscale"))
        }
        guard let r = await HostShell.run(ts, ["status", "--json"], timeout: 10) else {
            return .owner(String(localized: "打开 Tailscale"), action: .openApp("Tailscale"))
        }
        return Self.state(json: r.out)
    }

    static func state(json: Data) -> HostState {
        struct Status: Decodable {
            struct Me: Decodable { var DNSName: String? }
            var BackendState: String?
            var `Self`: Me?
        }
        guard let s = try? JSONDecoder().decode(Status.self, from: json) else {
            return .owner(String(localized: "打开 Tailscale"), action: .openApp("Tailscale"))
        }
        switch s.BackendState {
        case "Running" where !(s.Self?.DNSName ?? "").isEmpty: return .done
        case "NeedsLogin", "NeedsMachineAuth": return .owner(String(localized: "用你自己的 Tailscale 账号登录"), action: .openApp("Tailscale"))
        case "Starting": return .working(String(localized: "Tailscale 正在连接"))
        default: return .owner(String(localized: "打开 Tailscale 并连上"), action: .openApp("Tailscale"))
        }
    }
}

struct EnergyProbe: HostProbe {
    func check() async -> HostState {
        guard let r = await HostShell.run("/usr/bin/pmset", ["-g"]) else { return .working(String(localized: "正在读电源设置")) }
        return Self.state(pmset: String(decoding: r.out, as: UTF8.self))
    }

    /// Ticked when the Mac never sleeps and starts again after a power cut.
    static func state(pmset: String) -> HostState {
        var values: [String: Int] = [:]
        for line in pmset.split(separator: "\n") {
            let words = line.split(whereSeparator: \.isWhitespace)
            if words.count >= 2, let n = Int(words[1]) { values[String(words[0])] = n }
        }
        if values["sleep"] == 0 && values["autorestart"] == 1 { return .done }
        return .owner(String(localized: "让这台 Mac 不睡眠、断电恢复后自动开机（要输一次管理员密码）"), action: .energySettings)
    }
}

struct AutoLoginProbe: HostProbe {
    func check() async -> HostState {
        let r = await HostShell.run("/usr/bin/defaults", ["read", "/Library/Preferences/com.apple.loginwindow", "autoLoginUser"])
        let user = r.map { String(decoding: $0.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        if user == NSUserName() { return .done }
        return .owner(String(localized: "开机后自动登录这个账号，停电重启后服务才会自己起来（要先关掉文件保险箱）"), action: .openSettings(.users))
    }
}

struct SharingProbe: HostProbe {
    struct Share: Equatable { var name: String; var path: String; var guest: Bool }
    let wanted: [String]

    func check() async -> HostState {
        guard let r = await HostShell.run("/usr/sbin/sharing", ["-l"]) else { return .working(String(localized: "正在读文件共享")) }
        return Self.state(shares: Self.shares(String(decoding: r.out, as: UTF8.self)), wanted: wanted)
    }

    /// The share points `sharing -l` lists. A share's own lines start at the left margin; the
    /// protocol blocks under it are indented.
    static func shares(_ text: String) -> [Share] {
        var out: [Share] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let value = { (prefix: String) in String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) }
            if line.hasPrefix("name:") {
                out.append(Share(name: value("name:"), path: "", guest: false))
            } else if line.hasPrefix("path:"), !out.isEmpty {
                out[out.count - 1].path = value("path:")
            } else if line.trimmingCharacters(in: .whitespaces).hasPrefix("guest access:"), !out.isEmpty {
                out[out.count - 1].guest = line.trimmingCharacters(in: .whitespaces).hasSuffix("1")
            }
        }
        return out
    }

    static func state(shares: [Share], wanted: [String]) -> HostState {
        let have = Set(shares.map(\.path))
        let missing = wanted.filter { !have.contains($0) }
        if missing.isEmpty { return .done }
        let names = missing.map { ($0 as NSString).lastPathComponent }.joined(separator: Format.listComma)
        return .owner(String(localized: "在“文件共享”里加上这些文件夹：\(names)（不要打开客人访问）"), action: .openSettings(.fileSharing))
    }
}
