import AppKit
import SwiftUI

/// Something on the Mac mini worth a look.
struct Issue: Identifiable, Equatable {
    enum Tone { case warn, info, lock }
    let id: String
    let title: String
    let detail: String
    let tone: Tone

    static func list(problem: HeirloomError?, status: Status?, migrations: Migrations?,
                     health: [DiskHealth] = [], diskNames: [String] = []) -> [Issue] {
        var out: [Issue] = []
        for (i, h) in health.enumerated() where h.level == .bad || h.level == .watch {
            let name = i < diskNames.count ? diskNames[i] : (h.model ?? String(localized: "一块盘"))
            out.append(Issue(id: "health-\(i)", title: String(localized: "\(name)：\(h.summary)"),
                             detail: h.temperature.map { String(localized: "温度 \($0)°C") } ?? "", tone: .warn))
        }
        if let problem, problem != .notReady {
            out.append(Issue(id: "service", title: problem.title, detail: problem.detail, tone: .warn))
        }
        if let s = status {
            if !s.servicesDown.isEmpty {
                out.append(Issue(id: "services-down", title: String(localized: "有 \(s.servicesDown.count) 个服务停了"),
                                 detail: s.servicesDown.joined(separator: Format.listComma), tone: .warn))
            }
            if let last = s.lastUpload, Date.now.timeIntervalSince(last) > 3 * 86400 {
                let days = Int(Date.now.timeIntervalSince(last) / 86400)
                out.append(Issue(id: "photos-stale", title: String(localized: "照片 \(days) 天没上传了"),
                                 detail: String(localized: "看看手机上的 Immich 是否还在备份"), tone: .warn))
            }
        }
        for source in migrations?.sources ?? [] where source.state == .locked {
            out.append(Issue(id: "locked-\(source.id)", title: String(localized: "\(source.name) 还锁着"),
                             detail: source.note ?? String(localized: "等你解锁"), tone: .lock))
        }
        return out
    }
}

extension MigrationSource {
    /// Only what is arriving right now. The state is written by hand on the Mac mini, so it alone
    /// does not count: the measured speed has to say the same.
    var isMoving: Bool { state == .downloading && (rate ?? 0) > 0 }
}

/// Remembers when each copy last grew. The speed is an average over hours and stays above zero
/// long after the last file, so a copy that stands still must stop counting on its own.
struct MovingWatch: Equatable {
    static let patience: TimeInterval = 75 * 60
    private(set) var seen: [String: [Double]] = [:]

    init(_ stored: [String: [Double]] = [:]) { seen = stored.filter { $0.value.count == 2 } }

    mutating func note(_ sources: [MigrationSource], at now: Date) {
        for source in sources {
            guard let bytes = source.bytes, seen[source.id]?[0] != bytes else { continue }
            seen[source.id] = [bytes, now.timeIntervalSince1970]
        }
        seen = seen.filter { id, _ in sources.contains { $0.id == id } }
    }

    func isMoving(_ source: MigrationSource, at now: Date) -> Bool {
        guard source.isMoving, let last = seen[source.id]?[1] else { return false }
        return now.timeIntervalSince1970 - last < Self.patience
    }
}

/// Small icons beside the refresh button, only while something is going on: copies moving
/// in (with a ring for their progress), files going into Drop-off, things worth a look.
/// Pointing at one shows the details.
struct ActivityIcons: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let theme = model.theme
        let issues = model.issues
        let moving = model.arriving
        HStack(spacing: 6) {
            if !moving.isEmpty {
                let shares = moving.compactMap(\.progress)
                HoverIcon(theme: theme, symbol: "arrow.down", tint: theme.tones[0].color,
                          ring: shares.isEmpty ? nil : shares.reduce(0, +) / Double(shares.count),
                          help: "正在搬进来") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("正在搬进来").font(.system(size: 12, weight: .semibold))
                        ForEach(moving) { MovingRow(theme: theme, source: $0) }
                    }
                }
            }
            if model.transfers.isRunning {
                HoverIcon(theme: theme, symbol: "arrow.up", tint: theme.tones[2].color,
                          ring: model.transfers.progress, help: "正在放进 Drop-off") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("正在放进 Drop-off").font(.system(size: 12, weight: .semibold))
                        Text(model.transfers.phase).font(.system(size: 11.5)).lineLimit(1)
                        ProgressView(value: model.transfers.progress)
                    }
                }
            }
            if !issues.isEmpty {
                HoverIcon(theme: theme, symbol: "exclamationmark", tint: .orange, ring: nil, help: "要看看") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(issues) { issue in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(issue.title).font(.system(size: 12.5, weight: .medium))
                                Text(issue.detail).font(.system(size: 11.5)).foregroundStyle(theme.secondaryText.color)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        TailscaleButton(model: model)
                    }
                }
            }
        }
        .transition(.opacity)
    }
}

/// A small round icon; a ring around it shows progress. Pointing at it opens a card.
struct HoverIcon<Detail: View>: View {
    let theme: Theme
    let symbol: String
    let tint: Color
    let ring: Double?
    let help: LocalizedStringKey
    @ViewBuilder let detail: Detail
    @State private var open = false

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.16))
            if let ring {
                Circle().stroke(theme.line.color.opacity(0.15), lineWidth: 2)
                Circle().trim(from: 0, to: max(0.03, ring))
                    .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: ring)
            }
            Image(systemName: symbol).font(.system(size: 9.5, weight: .bold)).foregroundStyle(tint)
        }
        .frame(width: 22, height: 22)
        .contentShape(Circle())
        .onHover { open = $0 }
        .popover(isPresented: $open, arrowEdge: .top) {
            detail.padding(14).frame(width: 260, alignment: .leading)
        }
        .accessibilityLabel(Text(help))
    }
}

/// One copy still coming in, like a disk being copied over or a cloud download.
private struct MovingRow: View {
    let theme: Theme
    let source: MigrationSource

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle").font(.system(size: 11))
                Text(source.name).font(.system(size: 12)).lineLimit(1)
                Spacer(minLength: 6)
                if let progress = source.progress {
                    // A total worked out from the source app's own figure is close, not exact.
                    Text(source.targetIsEstimate ? String(localized: "约 \(Format.percent(progress))") : Format.percent(progress))
                        .font(.system(size: 11.5)).monospacedDigit()
                }
            }
            if let progress = source.progress {
                UsageBar(share: progress, fill: theme.tones[0].color, outline: theme.line.color.opacity(0.32))
            }
            if let detail = detailLine {
                Text(detail).font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(theme.secondaryText.color)
            }
        }
        .help(source.note ?? "")
    }
}

extension MovingRow {
    /// "已下载 1.03 TB · 近 6 小时平均 120 KB/s".
    var detailLine: String? {
        var parts: [String] = []
        if let bytes = source.bytes, bytes > 0 { parts.append(String(localized: "已下载 \(Format.size(UInt64(bytes)))")) }
        if let rate = source.rate, rate > 0 {
            let hours = Int(((source.rateWindow ?? 1800) / 3600).rounded())
            let span = hours >= 1 ? String(localized: "近 \(hours) 小时") : String(localized: "近半小时")
            parts.append(String(localized: "\(span)平均 \(Fmt.rate(rate))"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// "用 Tailscale 连回家": shown while the Mac mini cannot be reached and Tailscale is installed.
struct TailscaleButton: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if model.canUseTailscale {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    model.reachHomeThroughTailscale(switchAccount: true)
                } label: {
                    Label(model.tailscaleWorking ? "正在通过 Tailscale 连接…" : "用 Tailscale 连回家",
                          systemImage: "point.3.connected.trianglepath.dotted")
                }
                .buttonStyle(PillButton(theme: model.theme, filled: true))
                .disabled(model.tailscaleWorking)
                .help("把这台 Mac 的 Tailscale 切到家里的账号并连上。之后要换回别的账号，在 Tailscale 里切换。")
                if let note = model.tailscaleNote {
                    Text(note).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// The menu bar: one calm line when all is well, the things worth a look when not, and the
/// copies still moving in.
struct MenuBarContent: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let issues = model.issues
        let checked = model.status != nil || model.isDemo
        VStack(alignment: .leading, spacing: 12) {
            if model.pairing == nil {
                Text("还没连接 Mac mini").font(.system(size: 14, weight: .semibold))
            } else {
                HStack(spacing: 8) {
                    Circle().fill(!issues.isEmpty ? Color.orange : checked ? Color.green : Color.gray).frame(width: 8, height: 8)
                    // Nothing is called fine before the Mac mini has said so.
                    Text(!issues.isEmpty ? "有 \(issues.count) 件事要看看" : checked ? "一切正常" : "正在问 Mac mini…")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer(minLength: 12)
                    if let disk = model.disks.first {
                        Text("可用 \(Format.size(disk.available))").font(.system(size: 12)).monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(issues) { issue in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issue.title).font(.system(size: 12.5, weight: .medium))
                        Text(issue.detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                let moving = model.arriving
                if !moving.isEmpty {
                    Divider()
                    ForEach(moving) { source in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(source.name).font(.system(size: 12.5))
                                Spacer()
                                if let p = source.progress {
                                    Text(source.targetIsEstimate ? String(localized: "约 \(Format.percent(p))") : Format.percent(p)).monospacedDigit()
                                }
                            }
                            .font(.system(size: 12))
                            if let p = source.progress { ProgressView(value: p) }
                        }
                    }
                }
                if model.transfers.isRunning {
                    Divider()
                    HStack {
                        Text(model.transfers.phase).font(.system(size: 12)).lineLimit(1)
                        Spacer()
                        Text("\(Format.size(UInt64(max(0, model.transfers.doneBytes)))) / \(Format.size(UInt64(max(0, model.transfers.totalBytes))))")
                            .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    ProgressView(value: model.transfers.progress)
                    Text("关掉窗口也会继续传。合上盖子会暂停。").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Divider()
            HStack {
                Button("打开 Heirloom") {
                    NSApp.setActivationPolicy(.regular)
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Spacer()
                Button("现在清点") { model.countNow() }.disabled(model.scan != nil || model.counting)
                Button("退出") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}
