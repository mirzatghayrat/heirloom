import Foundation

/// Made-up hosts for the pictures (`--snapshot … --host fresh|half|done`). Built through probes
/// like the real checklist, so a demo can only show ticks the way the app can.
enum HostDemo {
    private struct Says: HostProbe {
        let answer: HostState
        func check() async -> HostState { answer }
    }

    static let notes: [HostPart: String] = [
        .disk: String(localized: "照片、家庭文件、Arslan 三个卷都在"),
        .service: String(localized: "在运行 · Heirloom 1.0.0"),
        .readDisk: String(localized: "能读三个卷"),
        .finder: String(localized: "已经允许"),
        .converter: String(localized: "硬件转码 · 转好的片子放在 家庭文件/影音转换"),
        .docker: String(localized: "OrbStack 2.2 在运行"),
        .immich: String(localized: "在运行 · 管理账号和钥匙已建好"),
        .tailscale: "home-mac.xxxx.ts.net",
        .energy: String(localized: "不睡眠 · 断电恢复后自动开机"),
        .autoLogin: String(localized: "开机自动登录这个账号"),
        .sharing: String(localized: "照片、家庭文件 已共享，没有客人访问"),
        .pairing: String(localized: "已配对 1 台 MacBook"),
    ]

    static func states(_ name: String) -> [HostPart: HostState] {
        var all = Dictionary(uniqueKeysWithValues: HostPart.allCases.map { ($0, HostState.done) })
        switch name {
        case "fresh":
            all = [:]
            all[.disk] = .owner(String(localized: "选出大硬盘上放照片、家庭文件和 Arslan 的三个卷"), action: .chooseDisk)
            all[.docker] = .working(String(localized: "正在下载 OrbStack（已核对文件指纹）"))
            all[.tailscale] = .owner(String(localized: "装 Tailscale，在外面也能连回家"), action: .install("tailscale"))
            all[.energy] = .owner(String(localized: "让这台 Mac 不睡眠、断电恢复后自动开机（要输一次管理员密码）"), action: .energySettings)
            all[.autoLogin] = .owner(String(localized: "开机后自动登录这个账号，停电重启后服务才会自己起来（要先关掉文件保险箱）"), action: .openSettings(.users))
        case "half":
            all[.readDisk] = .owner(String(localized: "让 Heirloom 读大硬盘：在“完全磁盘访问权限”里打开 Heirloom"), action: .openSettings(.fullDiskAccess))
            all[.finder] = .owner(String(localized: "第一次整理文件时，macOS 会问能不能让 Heirloom 用访达，点“好”"), action: .openSettings(.automation))
            all[.immich] = .working(String(localized: "正在给照片库建管理账号"))
            all[.tailscale] = .owner(String(localized: "用你自己的 Tailscale 账号登录"), action: .openApp("Tailscale"))
            all[.autoLogin] = .owner(String(localized: "开机后自动登录这个账号，停电重启后服务才会自己起来（要先关掉文件保险箱）"), action: .openSettings(.users))
            all[.pairing] = .owner(String(localized: "在 MacBook 的 Heirloom 里填这台主机的配对码"), action: .showPairingCode)
        default:
            break
        }
        return all
    }

    /// Waits on the main thread for the probes: the pictures are drawn synchronously.
    @MainActor static func checklist(_ name: String) -> HostChecklist {
        var list = HostChecklist()
        let states = states(name)
        var finished = false
        Task { @MainActor in
            for (part, state) in states { list.record(await Says(answer: state).run(for: part)) }
            finished = true
        }
        while !finished { RunLoop.main.run(until: Date() + 0.01) }
        return list
    }
}
