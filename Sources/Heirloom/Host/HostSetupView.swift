import SwiftUI

/// "这台主机": the checklist on the Mac the big disk hangs on. One line per part; a line ticks
/// only when its probe saw it work. Lines only the owner may do carry the one button that takes
/// them there; everything else Heirloom does by itself.
struct HostSetupView: View {
    let theme: Theme
    let list: HostChecklist
    /// What a finished line says under its name ("三个卷都在", "在运行 · 1.0.0").
    var notes: [HostPart: String] = [:]
    var act: (HostPart, HostAction) -> Void = { _, _ in }
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            ForEach(HostGroup.allCases, id: \.self) { group in
                VStack(alignment: .leading, spacing: 7) {
                    Text(group.title).font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.secondaryText.color).padding(.leading, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(group.parts.enumerated()), id: \.element) { index, part in
                            if index > 0 { Divider().overlay(theme.text.color.opacity(0.05)).padding(.leading, 52) }
                            HostLine(theme: theme, part: part, state: list.state(part), note: notes[part],
                                     isNext: list.next() == part, act: act)
                        }
                    }
                    .background(theme.text.color.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            HStack {
                Text("每一行都是真的去看过才打勾；以后哪里坏了，这一行会变回来。")
                    .font(.system(size: 11.5)).foregroundStyle(theme.secondaryText.color)
                Spacer()
                Button("完成", action: close).buttonStyle(PillButton(theme: theme, filled: list.isReady))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 640, alignment: .leading)
        .foregroundStyle(theme.text.color)
        .background(theme.background.color)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            HostRing(theme: theme, done: doneCount, total: HostPart.allCases.count, ready: list.isReady)
                .frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 5) {
                Text("这台主机").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.secondaryText.color)
                Text(headline).font(.system(size: 21, weight: .semibold))
                Text("服务、影片转换、照片库和在外面连回家，Heirloom 在这里装好、看着。只有 macOS 规定要你本人点的，才会有按钮。")
                    .font(.system(size: 12)).foregroundStyle(theme.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var doneCount: Int { HostPart.allCases.filter { list.state($0) == .done }.count }

    private var headline: String {
        if list.isReady {
            let extra = HostPart.allCases.filter { $0.isOptional && list.state($0) != .done }.count
            return extra == 0 ? String(localized: "全部就绪") : String(localized: "能用了，还有 \(extra) 项建议")
        }
        let left = HostPart.allCases.filter { !$0.isOptional && list.state($0) != .done }.count
        let yours = HostPart.allCases.filter { if case .owner = list.state($0) { return !$0.isOptional } else { return false } }.count
        return yours == 0 ? String(localized: "还差 \(left) 项，Heirloom 在弄") : String(localized: "还差 \(left) 项，其中 \(yours) 项要你点")
    }
}

/// The sections of the checklist, in the order a new host gets them.
enum HostGroup: CaseIterable {
    case disk, photos, reach, mac

    var title: String {
        switch self {
        case .disk: String(localized: "硬盘和服务")
        case .photos: String(localized: "照片库")
        case .reach: String(localized: "连接")
        case .mac: String(localized: "这台 Mac")
        }
    }

    var parts: [HostPart] {
        switch self {
        case .disk: [.disk, .service, .readDisk, .finder, .converter]
        case .photos: [.docker, .immich]
        case .reach: [.tailscale, .sharing, .pairing]
        case .mac: [.energy, .autoLogin]
        }
    }
}

/// How far the host is: a ring that fills as lines tick, with the host in the middle.
private struct HostRing: View {
    let theme: Theme
    let done: Int
    let total: Int
    let ready: Bool

    var body: some View {
        ZStack {
            Circle().stroke(theme.text.color.opacity(0.08), lineWidth: 6)
            Circle()
                .trim(from: 0, to: total == 0 ? 0 : CGFloat(done) / CGFloat(total))
                .stroke(theme.accent.color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.6), value: done)
            VStack(spacing: 1) {
                Image(systemName: ready ? "checkmark" : "macmini")
                    .font(.system(size: ready ? 20 : 19, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                Text("\(done)/\(total)").font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.secondaryText.color)
            }
        }
    }
}

private struct HostLine: View {
    let theme: Theme
    let part: HostPart
    let state: HostState
    let note: String?
    let isNext: Bool
    let act: (HostPart, HostAction) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            tile
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(part.title).font(.system(size: 13, weight: .medium))
                    if part.isOptional {
                        Text("建议").font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .overlay(Capsule().strokeBorder(theme.secondaryText.color.opacity(0.5)))
                            .foregroundStyle(theme.secondaryText.color)
                    }
                }
                if let detail {
                    Text(detail).font(.system(size: 11.5))
                        .foregroundStyle(state.isProblem ? Color.orange.opacity(0.9) : theme.secondaryText.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 10)
            trailing
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .opacity(state == .waiting ? 0.5 : 1)
        .background(alignment: .leading) {
            if isNext {
                RoundedRectangle(cornerRadius: 1.5).fill(theme.accent.color).frame(width: 3).padding(.vertical, 10)
            }
        }
        .animation(.smooth(duration: 0.35), value: state)
    }

    /// The part's own symbol on a small tile; the tile lights up when the part works.
    private var tile: some View {
        Image(systemName: part.symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(state == .done ? theme.background.color : theme.text.color.opacity(0.85))
            .frame(width: 28, height: 28)
            .background(state == .done ? theme.accent.color : theme.text.color.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    @ViewBuilder private var trailing: some View {
        switch state {
        case .owner(_, let action):
            Button(action.label) { act(part, action) }
                .buttonStyle(PillButton(theme: theme, filled: isNext, compact: true))
        case .working:
            ProgressView().controlSize(.small)
        case .problem:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Color.orange.opacity(0.9))
        case .done, .waiting:
            EmptyView()
        }
    }

    private var detail: String? {
        switch state {
        case .done: note
        case .working(let s), .problem(let s): s
        case .owner(let s, _): s
        case .waiting: part.waitingNote
        }
    }
}

extension HostState {
    var isProblem: Bool { if case .problem = self { true } else { false } }
}

extension HostPart {
    var symbol: String {
        switch self {
        case .disk: "externaldrive.fill"
        case .service: "server.rack"
        case .readDisk: "lock.open.fill"
        case .finder: "folder.fill"
        case .converter: "film.fill"
        case .docker: "shippingbox.fill"
        case .immich: "photo.on.rectangle"
        case .tailscale: "globe"
        case .energy: "bolt.fill"
        case .autoLogin: "person.crop.circle"
        case .sharing: "folder.badge.person.crop"
        case .pairing: "laptopcomputer"
        }
    }

    var title: String {
        switch self {
        case .disk: String(localized: "大硬盘")
        case .service: String(localized: "后台服务")
        case .readDisk: String(localized: "读大硬盘的权限")
        case .finder: String(localized: "用访达挪文件")
        case .converter: String(localized: "影片转换")
        case .docker: "Docker（OrbStack）"
        case .immich: String(localized: "照片库（Immich）")
        case .tailscale: String(localized: "在外面连回家（Tailscale）")
        case .energy: String(localized: "不睡眠，来电自己开机")
        case .autoLogin: String(localized: "开机自动登录")
        case .sharing: String(localized: "文件共享")
        case .pairing: String(localized: "配对 MacBook")
        }
    }

    /// The name another line uses for this one.
    var shortTitle: String {
        switch self {
        case .readDisk: String(localized: "读盘权限")
        case .docker: "Docker"
        case .immich: String(localized: "照片库")
        case .tailscale: "Tailscale"
        default: title
        }
    }

    /// Under a line that waits for an earlier one.
    var waitingNote: String? {
        let before = needs.map(\.shortTitle).joined(separator: Format.listComma)
        guard let first = before.unicodeScalars.first else { return nil }
        return first.isASCII ? String(localized: "等 \(before) 好了再弄") : String(localized: "等\(before)好了再弄")
    }
}

extension HostAction {
    var label: String {
        switch self {
        case .openSettings: String(localized: "打开设置")
        case .install: String(localized: "下载安装")
        case .openApp(let name): String(localized: "打开 \(name)")
        case .energySettings: String(localized: "设置")
        case .chooseDisk: String(localized: "选择")
        case .showPairingCode: String(localized: "复制配对码")
        case .upgradeImmich: String(localized: "备份后升级")
        }
    }
}
