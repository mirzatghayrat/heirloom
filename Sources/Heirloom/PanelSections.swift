import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The file picked in a folder of files: what it is, and what can be done with it.
struct SelectedFile: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let theme = model.theme
        let item = model.selectedFile.flatMap { name in model.files?.items.first { $0.name == name } }
        VStack(alignment: .leading, spacing: 0) {
            if let item {
                FileIcon(name: item.name, isDir: item.isDir, size: 44)
                Text(item.name).font(.system(size: 15, weight: .semibold)).lineLimit(3)
                    .padding(.top, 12)
                HStack(spacing: 14) {
                    Text(Format.size(UInt64(max(0, item.bytes))))
                    if let modified = item.modified {
                        Text(modified.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                .font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(theme.secondaryText.color)
                .padding(.top, 6)
                VStack(alignment: .leading, spacing: 8) {
                    Button("打开") { model.openFile(item.name) }
                        .buttonStyle(PillButton(theme: theme, filled: true))
                    Button("在访达中显示") { model.revealFile(item.name) }
                        .buttonStyle(PillButton(theme: theme, filled: false))
                    Button("拷贝路径") { model.copyPath(item.name) }
                        .buttonStyle(PillButton(theme: theme, filled: false))
                }
                .padding(.top, 18)
            } else {
                Text("点一下文件看它的信息，双击打开。")
                    .font(.system(size: 12.5)).lineSpacing(2)
                    .foregroundStyle(theme.secondaryText.color)
                    .padding(.top, 4)
                if let files = model.files {
                    Button("在访达中打开这个文件夹") { model.revealServerPath(files.path, select: false) }
                        .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                        .padding(.top, 14)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Drop-off: drag files anywhere onto the window. Shows the copy under way, its checks, every
/// failure by name, and what is waiting in the folder.
struct DropOffSection: View {
    @ObservedObject var model: AppModel
    let height: CGFloat

    var body: some View {
        let theme = model.theme
        let queue = model.transfers
        VStack(alignment: .leading, spacing: 10) {
            if queue.isRunning {
                Text(queue.phase).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                ProgressView(value: queue.progress).tint(theme.tones[2].color)
            }
            if let report = queue.report, !queue.isRunning || !report.files.isEmpty {
                reportView(report)
            }
            if !queue.isRunning, queue.report == nil {
                Text("把文件或文件夹拖到窗口里，就会拷进 Mac mini 的 Drop-off。拷完会逐个核对；同名文件不会被覆盖。")
                    .font(.system(size: 12.5)).lineSpacing(2)
                    .foregroundStyle(theme.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let listing = model.dropOff, !listing.items.isEmpty {
                Text("现在在 Drop-off 里").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.secondaryText.color).padding(.top, 6)
                VStack(spacing: 0) {
                        ForEach(listing.items.prefix(10)) { item in
                            HStack(spacing: 8) {
                                FileIcon(name: item.name, isDir: item.isDir, size: 16)
                                Text(item.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 6)
                                Text(Format.size(UInt64(max(0, item.bytes)))).font(.system(size: 12)).monospacedDigit()
                                    .foregroundStyle(theme.secondaryText.color)
                                if !model.isDemo {
                                    Menu {
                                        ForEach(model.moveTargets, id: \.path) { target in
                                            Button(target.title) {
                                                model.pendingMove = .init(name: item.name, target: target.path)
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "arrow.right.circle").font(.system(size: 13))
                                    }
                                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                    .help("移到…")
                                }
                            }
                            .padding(.vertical, 6)
                            if let move = model.pendingMove, move.name == item.name {
                                HStack(spacing: 8) {
                                    Text("移到 \(move.title)？").font(.system(size: 12)).lineLimit(2)
                                    Spacer(minLength: 4)
                                    Button("取消") { model.pendingMove = nil }
                                        .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                                    Button(model.moving ? "正在移动…" : "移动") { model.confirmMove() }
                                        .buttonStyle(PillButton(theme: theme, filled: true, compact: true))
                                        .disabled(model.moving)
                                }
                                .padding(8)
                                .background(theme.line.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                                .padding(.bottom, 6)
                            }
                        }
                        if listing.items.count > 10 {
                            Text("还有 \(listing.items.count - 10) 个").font(.system(size: 11.5))
                                .foregroundStyle(theme.secondaryText.color)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                        }
                }
            }
            HStack(spacing: 8) {
                Button("打开 Drop-off 整理") { model.openDropOffPage() }
                    .buttonStyle(PillButton(theme: theme, filled: true, compact: true))
                if !model.isDemo {
                    Button("在访达中打开") { model.revealServerPath(Paths.dropOff, select: false) }
                        .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func reportView(_ report: BatchReport) -> some View {
        let theme = model.theme
        let failures = report.failures
        let good = report.files.count - failures.count
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(failures.isEmpty ? theme.tones[2].color : Color.orange)
                Text(model.transfers.isRunning ? "已拷 \(good) 个" : "\(good) 个已核对 · \(failures.count) 个失败")
                    .font(.system(size: 13, weight: .medium)).monospacedDigit()
            }
            if !model.transfers.isRunning {
                Text(report.safeToDeleteOriginals ? "全部核对通过，原件可以删了。" : "有文件没通过核对，先别删这些原件。")
                    .font(.system(size: 12)).foregroundStyle(theme.secondaryText.color)
            }
            ForEach(Array(failures.prefix(6).enumerated()), id: \.offset) { _, failure in
                VStack(alignment: .leading, spacing: 1) {
                    Text(failure.local.lastPathComponent).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    if case .failed(let why) = failure.outcome {
                        Text(why).font(.system(size: 11.5)).foregroundStyle(Color.orange).lineLimit(2)
                    }
                }
            }
            if failures.count > 6 {
                Text("还有 \(failures.count - 6) 个，见报告").font(.system(size: 11.5))
                    .foregroundStyle(theme.secondaryText.color)
            }
            if let url = model.transfers.reportURL {
                Button("打开完整报告") { NSWorkspace.shared.open(url) }
                    .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
            }
        }
    }
}

/// The Finder's icon for a kind of file, by its name alone (the file itself may be on a share
/// that is not mounted).
struct FileIcon: View {
    let name: String
    let isDir: Bool
    let size: CGFloat

    var body: some View {
        Image(nsImage: Self.icon(name: name, isDir: isDir))
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
    }

    static func icon(name: String, isDir: Bool) -> NSImage {
        if isDir { return NSWorkspace.shared.icon(for: .folder) }
        let ext = (name as NSString).pathExtension
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
    }
}


/// The corner where the map is read again: a button that turns while it works, a bar that
/// follows the steps, a tick when done. At rest the bar shows how far the Mac mini is into
/// its half-hour count of the disk.
struct RefreshBar: View {
    @ObservedObject var model: AppModel
    let scannedAt: Date
    @State private var hovering = false

    /// How often the Mac mini counts the whole disk, as it says; every 30 minutes before it said.
    private var cycle: TimeInterval { model.status?.indexInterval ?? 30 * 60 }

    var body: some View {
        let theme = model.theme
        let working = model.refreshProgress != nil || model.counting
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let left = model.status?.nextIndexAt.map { max(0, $0.timeIntervalSince(context.date)) }
                ?? max(0, cycle - context.date.timeIntervalSince(scannedAt))
            let cycleShare = min(1, max(0, 1 - left / cycle))
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Button { model.countNow() } label: {
                        ZStack {
                            Image(systemName: "arrow.clockwise")
                                .rotationEffect(.degrees(working ? 360 : 0))
                                .animation(working ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default,
                                           value: working)
                                .opacity(model.justRefreshed ? 0 : 1)
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.green)
                                .scaleEffect(model.justRefreshed ? 1 : 0.3)
                                .opacity(model.justRefreshed ? 1 : 0)
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(theme.line.color.opacity(hovering ? 0.14 : 0.07), in: Circle())
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(working || model.isDemo)
                    .onHover { hovering = $0 }
                    .help("让 Mac mini 现在把整块盘数一遍（⌘R）")
                    // One text that changes, never two drawn over each other.
                    Text(model.counting ? "Mac mini 正在清点整块盘…" : working ? "正在从 Mac mini 读取…" : model.justRefreshed ? "已是最新"
                         : model.isDemo ? "演示数据" : LocalizedStringKey(Format.scanned(scannedAt)))
                    .font(.system(size: 12))
                    .foregroundStyle(theme.secondaryText.color)
                    .lineLimit(1)
                    .transaction { $0.animation = nil }
                    Spacer(minLength: 4)
                    ActivityIcons(model: model)
                }
                GeometryReader { geometry in
                    let share = model.counting ? 1 : model.refreshProgress ?? cycleShare
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.line.color.opacity(0.1))
                        Capsule()
                            .fill(LinearGradient(colors: [theme.tones[0].color, theme.tones[2].color],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(3, geometry.size.width * share))
                            .opacity(working ? 1 : 0.4)
                            .overlay {
                                if working { Shimmer().clipShape(Capsule()) }
                            }
                    }
                }
                .frame(height: working ? 4 : 2)
                .help(working ? "" : RefreshBar.nextCount(every: cycle, in: left, at: context.date))
                .animation(.easeOut(duration: 0.25), value: working)
            }
        }
    }
}

extension RefreshBar {
    /// "Mac mini 每天把整块盘数一遍，下次在今天 03:30" / "…每 30 分钟…，下次约 12 分钟后".
    static func nextCount(every cycle: TimeInterval, in left: TimeInterval, at now: Date) -> String {
        if left < 60 { return String(localized: "Mac mini 马上会再数一遍") }
        if cycle < 6 * 3600 {
            return String(localized: "Mac mini 每 \(Int(cycle / 60)) 分钟把整块盘数一遍，下次约 \(Int(left / 60)) 分钟后")
        }
        let next = now.addingTimeInterval(left)
        let day = Calendar.current.isDate(next, inSameDayAs: now) ? String(localized: "今天") : String(localized: "明天")
        return String(localized: "Mac mini 每天把整块盘数一遍，下次在\(day) \(next.formatted(date: .omitted, time: .shortened))。点 ↻ 现在就数")
    }
}

/// A light that runs along a bar while it works.
private struct Shimmer: View {
    @State private var phase: CGFloat = -1

    var body: some View {
        GeometryReader { geometry in
            LinearGradient(colors: [.clear, .white.opacity(0.45), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: geometry.size.width * 0.4)
                .offset(x: phase * geometry.size.width)
                .onAppear {
                    withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { phase = 1.2 }
                }
        }
    }
}
