import AppKit
import SwiftUI

/// Everything Heirloom uses to reach the Mac mini, in one card the owner can read and change
/// without help: the home and outside addresses, the Tailscale account, the pairing code and
/// the shared folders. Each row has an ⓘ that says in plain words what it is and where to find it.
/// Saving first tries the addresses with the code, and saves nothing that does not work.
struct ConnectionSettings: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    /// This Mac carries the big disk (or was set up as the host).
    @State private var isHost = false
    @State private var home = ""
    @State private var outside = ""
    @State private var newCode = ""
    @State private var saved: Pairing?
    @State private var tailnet = ""
    @State private var accounts: [TailscaleLink.Account] = []
    @State private var extraShares: [String] = []
    @State private var newShare = ""
    @State private var homeResult: ConnectionCheck.Result?
    @State private var outsideResult: ConnectionCheck.Result?
    @State private var busy = false
    @State private var finding = false
    @State private var message: String?

    /// What to paste in Terminal on the Mac mini to copy the pairing code.
    static let codeCommand = "pbcopy < ~/homeserver/heirloom/secrets/pairing.token"

    var body: some View {
        let theme = model.theme
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("连接设置").font(.system(size: 20, weight: .semibold))
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(model.problem == nil ? Color.green : Color.orange).frame(width: 7, height: 7)
                    Text(nowLine).font(.system(size: 12)).foregroundStyle(theme.secondaryText.color)
                }
            }

            row("家里的地址", info: "在家里同一个网络下，Heirloom 用这个地址找 Mac mini。一般是 Mac mini 的名字加 .local（在 Mac mini 的「系统设置 › 通用 › 共享」最下面能看到）。后面的 :8091 可以不写。Mac mini 改名后要改这里。") {
                VStack(alignment: .leading, spacing: 4) {
                    field("例如 my-mac-mini.local", text: $home)
                    resultLine(homeResult, away: "不在家时这个地址连不上是正常的。")
                }
            }

            row("在外面的地址", info: "不在家时，Heirloom 通过 Tailscale 用这个地址找 Mac mini。在家连上一次会自动填好，也可以点「自动查找」。手动填：打开 Tailscale，在设备列表里找到 Mac mini，复制以 .ts.net 结尾的名字。要填名字，不要填 100. 开头的数字。") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        field("例如 mac-mini.xxxx.ts.net", text: $outside)
                        Button(finding ? "正在找…" : "自动查找") { findOutside() }
                            .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                            .disabled(finding || !TailscaleLink.installed)
                    }
                    resultLine(outsideResult, away: "先打开 Tailscale，用 Mac mini 的那个账号登录。")
                }
            }

            row("Tailscale 账号", info: "Mac mini 登录的那个 Tailscale 账号。在外面连不上时，「用 Tailscale 连回家」会把这台 Mac 切到这个账号。之后要用回别的账号（比如公司的），在 Tailscale 里切回去就行。") {
                if !TailscaleLink.installed {
                    Text("这台 Mac 没装 Tailscale。").font(.system(size: 13)).foregroundStyle(theme.secondaryText.color)
                } else if accounts.isEmpty {
                    Text(tailnet.isEmpty ? String(localized: "Tailscale 里还没有登录的账号。") : tailnet).font(.system(size: 13))
                } else {
                    Picker("", selection: $tailnet) {
                        if tailnet.isEmpty { Text("还没选").tag("") }
                        ForEach(accounts, id: \.tailnet) { Text(verbatim: $0.tailnet).tag($0.tailnet) }
                    }
                    .labelsHidden().frame(maxWidth: 300, alignment: .leading)
                }
            }

            row("配对码", info: "Mac mini 认你的钥匙：没有它，别人在同一个网络里也看不到你的盘。它只存在这台 Mac 的钥匙串里，不在代码里。要重新拿：点右边「复制命令」，到 Mac mini 上打开「终端」，粘贴并回车，配对码就复制好了，再回来粘贴到这里。") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        SecureField("", text: $newCode, prompt: Text(saved == nil ? "粘贴配对码" : "留空就沿用已存的配对码"))
                            .modifier(FieldLook(theme: theme))
                        Button("复制命令") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Self.codeCommand, forType: .string)
                            message = String(localized: "命令已复制。到 Mac mini 的「终端」里粘贴并回车。")
                        }
                        .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                    }
                    if let token = saved?.token, !token.isEmpty {
                        Text(String(localized: "已存在钥匙串（末尾 \(String(token.suffix(4)))）")).font(.system(size: 11.5))
                            .foregroundStyle(theme.secondaryText.color)
                    }
                }
            }

            row("照片库（Immich）", info: "Immich 照片库也在 Mac mini 上，地址跟着上面的地址走，不用单独填。在外面也能看照片，第一次要在 Immich 里登录一次。") {
                Text(verbatim: immichLine).font(.system(size: 13)).foregroundStyle(theme.secondaryText.color)
            }

            row("共享文件夹", info: "Heirloom 用这些共享文件夹直接打开文件，并把拖进来的文件传到 Drop-off。名字要和 Mac mini 上「系统设置 › 通用 › 共享 › 文件共享」里的文件夹名一模一样。Family、搬家中转、Photos 是 Heirloom 必需的，不能删。") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Family · 搬家中转 · Photos（必需）").font(.system(size: 13))
                    ForEach(extraShares, id: \.self) { name in
                        HStack {
                            Text(verbatim: name).font(.system(size: 13))
                            Spacer()
                            Button("移除") { extraShares.removeAll { $0 == name } }
                                .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                        }
                    }
                    HStack(spacing: 8) {
                        field("再加一个共享文件夹的名字", text: $newShare)
                        Button("添加") { addShare() }
                            .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                            .disabled(newShare.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }

            if let message {
                Text(message).font(.system(size: 12.5)).foregroundStyle(theme.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isHost {
                HStack(spacing: 10) {
                    Image(systemName: "macmini").font(.system(size: 15)).foregroundStyle(theme.secondaryText.color)
                    Text("这台 Mac 就是家里的主机").font(.system(size: 13))
                    Spacer()
                    Button("这台主机…") { dismiss(); model.hostSetupOpen = true }
                        .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                }
                .padding(12)
                .background(theme.text.color.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 10) {
                Button(busy ? "正在测试…" : "测试连接") { Task { await check() } }
                    .buttonStyle(PillButton(theme: theme, filled: false))
                    .disabled(busy)
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(PillButton(theme: theme, filled: false))
                    .keyboardShortcut(.cancelAction)
                Button(busy ? "正在测试…" : "保存") { Task { await save() } }
                    .buttonStyle(PillButton(theme: theme, filled: true))
                    .disabled(busy || home.trimmingCharacters(in: .whitespaces).isEmpty || code.isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 620, alignment: .leading)
        .background(theme.background.color)
        .onAppear {
            load()
            isHost = HostController.isHostCandidate()
        }
    }

    // MARK: Rows

    private func row<Content: View>(_ label: LocalizedStringKey, info: LocalizedStringKey,
                                     @ViewBuilder content: () -> Content) -> some View {
        let theme = model.theme
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(spacing: 4) {
                Text(label).font(.system(size: 13, weight: .medium))
                HoverIcon(theme: theme, symbol: "info", tint: theme.secondaryText.color, ring: nil, help: label) {
                    Text(info).font(.system(size: 12.5)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                .scaleEffect(0.8)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            .frame(width: 150, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func field(_ prompt: LocalizedStringKey, text: Binding<String>) -> some View {
        TextField("", text: text, prompt: Text(prompt)).modifier(FieldLook(theme: model.theme))
    }

    @ViewBuilder private func resultLine(_ result: ConnectionCheck.Result?, away: LocalizedStringKey) -> some View {
        switch result {
        case nil: EmptyView()
        case .ok: Label("连上了", systemImage: "checkmark.circle.fill").font(.system(size: 11.5)).foregroundStyle(.green)
        case .wrongCode: Label("Mac mini 不认这个配对码", systemImage: "xmark.circle.fill").font(.system(size: 11.5)).foregroundStyle(.orange)
        case .notHeirloom: Label("这个地址有回应，但不是 Heirloom 的后台服务", systemImage: "questionmark.circle.fill").font(.system(size: 11.5)).foregroundStyle(.orange)
        case .unreachable:
            VStack(alignment: .leading, spacing: 1) {
                Label("现在连不上", systemImage: "minus.circle.fill").font(.system(size: 11.5)).foregroundStyle(.orange)
                Text(away).font(.system(size: 11)).foregroundStyle(model.theme.secondaryText.color)
            }
        }
    }

    // MARK: State

    private var code: String {
        let typed = newCode.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? saved?.token ?? "" : typed
    }

    private var nowLine: String {
        if model.problem != nil { return String(localized: "现在连不上 Mac mini") }
        return Route.usesRemote ? String(localized: "现在：在外面，走 Tailscale") : String(localized: "现在：走家里的地址")
    }

    private var immichLine: String {
        guard let host = model.pairing?.baseURL?.host() else { return "—" }
        return "\(host):2283"
    }

    private func load() {
        saved = Keychain.load()
        home = saved?.serverURL ?? ""
        outside = saved?.remoteURL ?? ""
        tailnet = UserDefaults.standard.string(forKey: "homeTailnet") ?? ""
        extraShares = ShareMap.extraShareNames
        Task { accounts = await TailscaleLink.accounts() }
    }

    private func addShare() {
        let name = newShare.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !ShareMap.fixedShareNames.contains(name), !extraShares.contains(name) else { newShare = ""; return }
        extraShares.append(name)
        newShare = ""
    }

    private func findOutside() {
        finding = true
        message = nil
        Task {
            defer { finding = false }
            let state = await TailscaleLink.state()
            guard state.running else {
                message = String(localized: "Tailscale 没开，或者没登录。先打开 Tailscale，用 Mac mini 的那个账号登录。")
                return
            }
            if let found = await TailscaleLink.findHeirloom(among: state.peers) {
                outside = found
            } else {
                message = String(localized: "这个 Tailscale 账号里找不到 Mac mini。确认 Mac mini 也开着 Tailscale、登录的是同一个账号。")
            }
        }
    }

    @discardableResult
    private func check() async -> (home: ConnectionCheck.Result?, outside: ConnectionCheck.Result?) {
        busy = true
        message = nil
        defer { busy = false }
        let h = home.trimmingCharacters(in: .whitespacesAndNewlines)
        let o = outside.trimmingCharacters(in: .whitespacesAndNewlines)
        async let a = ConnectionCheck.run(h, code: code)
        async let b = o.isEmpty ? nil : ConnectionCheck.run(o, code: code)
        homeResult = await a
        outsideResult = await b
        return (homeResult, outsideResult)
    }

    private func save() async {
        let (h, o) = await check()
        if h == .wrongCode || o == .wrongCode {
            message = String(localized: "Mac mini 不认这个配对码，没有保存。用「复制命令」重新拿一次配对码。")
            return
        }
        guard h == .ok || o == .ok else {
            message = String(localized: "两个地址现在都连不上，没有保存。在家请检查家里的地址；在外面请先打开 Tailscale。")
            return
        }
        var p = Pairing(serverURL: home.trimmingCharacters(in: .whitespacesAndNewlines), token: code)
        let o2 = outside.trimmingCharacters(in: .whitespacesAndNewlines)
        p.remoteURL = o2.isEmpty ? nil : o2
        model.saveConnection(p, tailnet: tailnet.isEmpty ? nil : tailnet, extraShares: extraShares,
                             outsideFirst: h != .ok)
        dismiss()
    }
}

struct FieldLook: ViewModifier {
    let theme: Theme
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 13.5))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(theme.line.color.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.line.color.opacity(0.18)))
    }
}

/// Tries one address with the pairing code: does a Heirloom service answer, and does it take the code?
nonisolated enum ConnectionCheck {
    enum Result: Equatable { case ok, wrongCode, unreachable, notHeirloom }

    static func run(_ address: String, code: String) async -> Result {
        guard let base = Pairing.url(address) else { return .unreachable }
        var request = URLRequest(url: base.appending(path: "api/v1/status"))
        request.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization")
        let c = HeirloomClient.direct()
        c.timeoutIntervalForRequest = 8
        do {
            let (_, response) = try await URLSession(configuration: c).data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: return .ok
            case 401, 403: return .wrongCode
            default: return .notHeirloom
            }
        } catch {
            return .unreachable
        }
    }
}
