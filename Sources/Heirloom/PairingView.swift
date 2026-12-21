import SwiftUI

/// First run: the Mac mini's address and its pairing code. Both are saved only in this Mac's
/// Keychain, never in the app or its repository.
struct PairingView: View {
    @ObservedObject var model: AppModel

    @State private var address = ""
    @State private var token = ""
    /// The pairing saved before, if any: its code is kept when the field is left empty.
    @State private var saved: Pairing?
    @State private var busy = false
    @State private var error: HeirloomError?
    /// The big disk is attached here: this Mac can become the home host.
    @State private var isHost = false

    var body: some View {
        let theme = model.theme
        VStack(alignment: .leading, spacing: 14) {
            Text("连接家里的 Mac mini").font(.system(size: 26, weight: .semibold))
            Text("Heirloom 只看盘上有什么，不改也不删已有的文件；只会把你拖进来的文件放进 Drop-off。")
                .font(.system(size: 14)).lineSpacing(3)
                .foregroundStyle(theme.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)
            field("Mac mini 地址", prompt: "例如 my-mac-mini.local", text: $address, secure: false)
                .padding(.top, 6)
            field("配对码", prompt: saved == nil ? "粘贴配对码" : "留空就沿用已存的配对码", text: $token, secure: true)
            Text("配对码在 Mac mini 上服务文件夹的 secrets/pairing.token 里。它只存在这台 Mac 的钥匙串中。")
                .font(.system(size: 12)).foregroundStyle(theme.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                VStack(alignment: .leading, spacing: 3) {
                    Text(error.title).font(.system(size: 13, weight: .medium))
                    Text(error.detail).font(.system(size: 12)).foregroundStyle(theme.secondaryText.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)
            }
            HStack(spacing: 10) {
                Button(busy ? "正在连接…" : "连接") { connect() }
                    .buttonStyle(PillButton(theme: theme, filled: true))
                    .disabled(busy || address.trimmingCharacters(in: .whitespaces).isEmpty || (token.isEmpty && saved == nil))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 8)
            if isHost {
                HStack(spacing: 10) {
                    Image(systemName: "macmini").font(.system(size: 15)).foregroundStyle(theme.secondaryText.color)
                    Text("大硬盘就接在这台 Mac 上？").font(.system(size: 12.5)).foregroundStyle(theme.secondaryText.color)
                    Spacer()
                    Button("把它设成家里的主机") { model.hostSetupOpen = true }
                        .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                }
                .padding(.top, 18)
            }
        }
        .frame(width: 440, alignment: .leading)
        .onAppear {
            isHost = HostController.isHostCandidate()
            saved = Keychain.load()
            address = saved?.serverURL ?? ""
        }
    }

    private func field(_ label: LocalizedStringKey, prompt: LocalizedStringKey, text: Binding<String>, secure: Bool) -> some View {
        let theme = model.theme
        return VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.secondaryText.color)
            Group {
                if secure {
                    SecureField("", text: text, prompt: Text(prompt))
                } else {
                    TextField("", text: text, prompt: Text(prompt))
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(theme.line.color.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(theme.line.color.opacity(0.18)))
        }
    }

    private func connect() {
        busy = true
        error = nil
        let typed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate = Pairing(serverURL: address.trimmingCharacters(in: .whitespacesAndNewlines),
                                token: typed.isEmpty ? saved?.token ?? "" : typed)
        candidate.remoteURL = saved?.remoteURL
        Task {
            error = await model.pair(candidate)
            busy = false
        }
    }
}
