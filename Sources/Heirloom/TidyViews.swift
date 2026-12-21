import SwiftUI

struct TidyTabs: View {
    @ObservedObject var tidy: TidyDesk
    let theme: Theme

    var body: some View {
        HStack(spacing: 3) {
            ForEach(TidyTab.allCases) { tab in
                let on = tidy.tab == tab
                Button { tidy.tab = tab } label: {
                    Text(tab.title).font(.system(size: 13, weight: on ? .semibold : .medium))
                        .padding(.horizontal, 15).padding(.vertical, 7)
                        .foregroundStyle(on ? theme.ink(on: theme.accent).color : theme.text.color)
                        .background(on ? theme.accent.color : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(theme.line.color.opacity(0.08), in: Capsule())
    }
}

/// Photos and videos recognised on the disk, by what took them.
struct FoundPhotosView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var tidy: TidyDesk

    var body: some View {
        let theme = model.theme
        if let problem = tidy.problem {
            TidyMessage(theme: theme, title: problem.title, detail: problem.detail, action: "再试一次") { tidy.watch() }
        } else if let found = tidy.found {
            if found.state == .scanning {
                TidyMessage(theme: theme, title: String(localized: "正在认照片"),
                            detail: String(localized: "已经看了 \(Format.count(found.done)) 个，共 \(Format.count(found.total)) 个。关掉这一页也会继续。"),
                            progress: found.total > 0 ? Double(found.done) / Double(found.total) : nil)
            } else if found.state == .none {
                TidyMessage(theme: theme, title: String(localized: "还没找过照片"),
                            detail: String(localized: "Mac mini 会看一遍拷进来的东西，把个人照片和视频认出来。只看，不动文件。"),
                            action: "开始找") { tidy.searchPhotos() }
            } else if found.groups.isEmpty {
                TidyMessage(theme: theme, title: String(localized: "没有新照片"),
                            detail: String(localized: "认得出的照片都已经在照片库里了。以后拷进新东西，会自动再看一遍。"),
                            action: "现在再找一遍") { tidy.searchPhotos() }
            } else {
                list(found)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func list(_ found: FoundPhotos) -> some View {
        let theme = model.theme
        return VStack(alignment: .leading, spacing: 0) {
            TidyTitle(theme: theme, title: Self.title(found.sources),
                      detail: "接进照片库只是让它们显示出来，文件留在原来的位置，不用再拷一份。")
            TidyScroll(live: model.interactive) {
                VStack(spacing: 0) {
                    ForEach(found.groups) { FoundRow(tidy: tidy, theme: theme, group: $0) }
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Self.notes(found), id: \.self) { Text(verbatim: $0) }
                }
                .font(.system(size: 12)).foregroundStyle(theme.secondaryText.color).padding(.top, 14)
            }
            .padding(.top, 16)
            TidyFooter(theme: theme) {
                if let blocked = found.blocked {
                    Text(Self.reason(blocked)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                } else {
                    Toggle(isOn: Binding(get: { found.auto }, set: { tidy.setAuto($0) })) {
                        Text("以后认准了的直接接进来，拿不准的再问我").font(.system(size: 13))
                    }
                    .toggleStyle(.switch).controlSize(.small).disabled(tidy.working)
                }
            } trailing: {
                let count = tidy.pickedCount
                Button { tidy.connect() } label: {
                    Text(verbatim: count == 0 ? String(localized: "还没选")
                         : String(localized: "接进照片库，\(Format.count(count)) 个"))
                }
                .buttonStyle(AccentButton(theme: theme))
                .disabled(count == 0 || !found.canConnect || tidy.working)
            }
        }
    }

    static func title(_ sources: [String]) -> String {
        let names = sources.prefix(3).joined(separator: Format.listComma)
        return names.isEmpty ? String(localized: "认出了照片和视频")
            : String(localized: "在\(spaced(names))里认出了照片和视频")
    }

    /// A space where Latin letters meet Chinese, none between two Chinese words.
    static func spaced(_ name: String) -> String {
        (name.first?.isASCII == true ? " " : "") + name + (name.last?.isASCII == true ? " " : "")
    }

    static func notes(_ found: FoundPhotos) -> [String] {
        var notes: [String] = []
        let waiting = found.groups.reduce(0) { $0 + $1.waiting }
        if waiting > 0, !found.notMounted.isEmpty {
            notes.append(String(localized: "\(found.notMounted.joined(separator: Format.listComma)) 是新来的，其中 \(Format.count(waiting)) 个要先在 Mac mini 上放行一次才能接。"))
        }
        let along = found.groups.filter { $0.kind != .unsure }.reduce(0) { $0 + $1.along }
        if along > 0 { notes.append(String(localized: "同一个文件夹里还有 \(Format.count(along)) 个截图之类的，会跟着一起进来。")) }
        if let skipped = skipped(found) { notes.append(skipped) }
        return notes
    }

    static func skipped(_ found: FoundPhotos) -> String? {
        var parts: [String] = []
        if found.skippedTrashed > 0 { parts.append(String(localized: "以前删掉的 \(Format.count(found.skippedTrashed)) 个")) }
        if found.skippedDuplicates > 0 { parts.append(String(localized: "照片库里已有的 \(Format.count(found.skippedDuplicates)) 个")) }
        return parts.isEmpty ? nil : String(localized: "已经自动跳过：") + parts.joined(separator: Format.comma) + String(localized: "。")
    }

    static func reason(_ blocked: String) -> String {
        switch blocked {
        case "library_key_missing": String(localized: "还差一把 Immich 的钥匙，Mac mini 上配好后才能接。")
        default: String(localized: "照片库现在接不了，稍后再试。")
        }
    }
}

private struct FoundRow: View {
    @ObservedObject var tidy: TidyDesk
    let theme: Theme
    let group: FoundPhotos.Group

    var body: some View {
        let on = tidy.isOn(group)
        HStack(spacing: 18) {
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Thumb(tidy: tidy, theme: theme, path: index < group.samples.count ? group.samples[index] : nil,
                          tone: tone + index)
                }
            }
            .opacity(on ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(verbatim: Self.detail(group)).font(.system(size: 12.5)).foregroundStyle(theme.secondaryText.color)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Text("\(Format.count(group.count)) 个").font(.system(size: 13)).monospacedDigit()
            Button { tidy.flip(group) } label: {
                Text(on ? "接进来" : "不接").font(.system(size: 13, weight: .medium))
                    .frame(width: 72).padding(.vertical, 7)
                    .foregroundStyle(on ? theme.ink(on: theme.accent).color : theme.text.color)
                    .background(on ? theme.accent.color : theme.line.color.opacity(0.14), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
        }
        .padding(.vertical, 14)
        .overlay(alignment: .top) { theme.line.color.opacity(0.14).frame(height: 1) }
    }

    private var tone: Int {
        switch group.kind {
        case .camera: 0
        case .phone: 2
        case .action: 4
        case .unsure: 1
        }
    }

    private var title: LocalizedStringKey {
        switch group.kind {
        case .camera: "相机拍的"
        case .phone: "手机拍的"
        case .action: "DJI 和 vlog 视频"
        case .unsure: "拿不准的"
        }
    }

    static func detail(_ group: FoundPhotos.Group) -> String {
        if group.kind == .unsure { return String(localized: "截图和没有拍摄信息的图，先不接，等你看过") }
        var parts: [String] = []
        if !group.models.isEmpty { parts.append(group.models.prefix(3).joined(separator: Format.listComma)) }
        if let from = group.from, let to = group.to {
            parts.append(from == to ? String(localized: "\(String(from)) 年") : String(localized: "\(String(from)) 到 \(String(to)) 年"))
        }
        return parts.joined(separator: Format.comma)
    }
}

private struct Thumb: View {
    let tidy: TidyDesk
    let theme: Theme
    let path: String?
    let tone: Int
    @State private var image: NSImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 7).fill(theme.tones[tone % theme.tones.count].color)
            .overlay { if let image { Image(nsImage: image).resizable().scaledToFill() } }
            .frame(width: 78, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .accessibilityHidden(true)
            .task(id: path) { if let path { image = await tidy.thumbnail(path) } }
    }
}

/// Files stored more than once: which copy stays, which goes to the Trash.
struct DuplicatesView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var tidy: TidyDesk

    var body: some View {
        let theme = model.theme
        if let problem = tidy.problem {
            TidyMessage(theme: theme, title: problem.title, detail: problem.detail, action: "再试一次") { tidy.watch() }
        } else if let run = tidy.run, run.running {
            TidyMessage(theme: theme, title: String(localized: "\(run.restoring ? "正在放回原处" : "正在放进废纸篓")"),
                        detail: String(localized: "已经处理 \(Format.count(run.done)) 个，共 \(Format.count(run.total)) 个。关掉这一页也会继续。"),
                        progress: run.total > 0 ? Double(run.done) / Double(run.total) : nil)
        } else if let copies = tidy.duplicates {
            if copies.state == .scanning {
                TidyMessage(theme: theme, title: String(localized: "正在逐个比对内容"),
                            detail: String(localized: "已经比对 \(Self.size(copies.doneBytes))，共 \(Self.size(copies.totalBytes))。只读不改，要花些时间。"),
                            progress: copies.totalBytes > 0 ? Double(copies.doneBytes) / Double(copies.totalBytes) : nil)
            } else if copies.state == .none {
                TidyMessage(theme: theme, title: String(localized: "还没找过重复的"),
                            detail: String(localized: "Mac mini 会把照片和视频逐个比对，内容完全一样才算重复。只看，不动文件。"),
                            action: "开始找") { tidy.searchDuplicates() }
            } else if copies.groups.isEmpty {
                TidyMessage(theme: theme, title: String(localized: "没有重复的照片和视频"), detail: "",
                            action: "现在再找一遍") { tidy.searchDuplicates() }
            } else {
                list(copies)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    static func size(_ bytes: Int64) -> String { Format.size(UInt64(max(0, bytes))) }

    private func list(_ copies: DuplicateFiles) -> some View {
        let theme = model.theme
        let files = tidy.pickedFiles
        let summary = String(localized: "\(Format.count(files)) 个，可腾出约 \(Self.size(tidy.pickedBytes))")
        return VStack(alignment: .leading, spacing: 0) {
            TidyTitle(theme: theme, title: String(localized: "这些照片和视频存了不止一份"),
                      detail: "逐个比对过内容，完全一样才算重复。点一下选留哪份，已经在照片库里的不会动。")
            TidyScroll(live: model.interactive) {
                VStack(spacing: 0) {
                    ForEach(copies.groups) { DuplicateRow(tidy: tidy, theme: theme, group: $0) }
                }
                if let run = tidy.run, run.canRestore, run.moved > 0 {
                    HStack(spacing: 10) {
                        Text("上次放进废纸篓的 \(Format.count(run.moved)) 个还能放回原处。").font(.system(size: 12.5))
                        Button("全部放回") { tidy.restore() }
                            .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                    }
                    .padding(.top, 14)
                }
                Text("连拍和看起来很像的照片不算重复，可以在照片库里一组一组挑。")
                    .font(.system(size: 12)).foregroundStyle(theme.secondaryText.color).padding(.top, 14)
            }
            .padding(.top, 16)
            TidyFooter(theme: theme) {
                VStack(alignment: .leading, spacing: 3) {
                    if tidy.confirming {
                        Text("把 \(Format.count(files)) 个照片和视频放进 Mac mini 的废纸篓？").font(.system(size: 13, weight: .semibold))
                    } else {
                        Text(verbatim: files == 0 ? String(localized: "都留着，什么也不会动") : String(localized: "选好了 ") + summary)
                            .font(.system(size: 13, weight: .medium))
                    }
                    Text("每组都会留下一份。清空废纸篓之前都能放回，清空以后才真正腾出空间。")
                        .font(.system(size: 12)).foregroundStyle(theme.secondaryText.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } trailing: {
                if tidy.confirming {
                    Button("取消") { tidy.confirming = false }
                        .buttonStyle(PillButton(theme: theme, filled: false)).disabled(tidy.working)
                    Button(tidy.working ? "正在进行…" : "放进废纸篓") { tidy.trash() }
                        .buttonStyle(AccentButton(theme: theme)).disabled(tidy.working)
                } else {
                    Button(files == 0 ? "没有要清理的" : "放进废纸篓…") { tidy.confirming = true }
                        .buttonStyle(AccentButton(theme: theme)).disabled(files == 0 || tidy.working)
                }
            }
        }
    }
}

private struct DuplicateRow: View {
    @ObservedObject var tidy: TidyDesk
    let theme: Theme
    let group: DuplicateFiles.Group

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: Self.title(group)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text("\(Format.count(group.files)) 个照片和视频").font(.system(size: 12.5))
                    .foregroundStyle(theme.secondaryText.color)
                Spacer()
                Text(verbatim: DuplicatesView.size(group.bytes)).font(.system(size: 13)).monospacedDigit()
            }
            HStack(spacing: 8) {
                side(0)
                side(1)
                Button(tidy.choices.choice(group) == .both ? "重新选" : "都留着") { tidy.toggleBoth(group) }
                    .disabled(!group.hasChoice).opacity(group.hasChoice ? 1 : 0)
                    .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(theme.secondaryText.color)
                    .frame(width: 72)
            }
        }
        .padding(.vertical, 16)
        .overlay(alignment: .top) { theme.line.color.opacity(0.14).frame(height: 1) }
    }

    private func side(_ index: Int) -> some View {
        let stays = tidy.choices.stays(index, in: group)
        return Button { tidy.keep(index, in: group) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(stays ? "留下" : "放进废纸篓").foregroundStyle(stays ? theme.accent.color : theme.secondaryText.color)
                    if group.sides[index].inLibrary {
                        Text("在照片库里").foregroundStyle(theme.secondaryText.color)
                    }
                }
                .font(.system(size: 11.5, weight: .medium))
                Text(verbatim: group.sides[index].label).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(theme.line.color.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(stays ? theme.accent.color : theme.line.color.opacity(0.14)))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .help(group.sides[index].label)
        .accessibilityAddTraits(stays ? .isSelected : [])
    }

    static func title(_ group: DuplicateFiles.Group) -> String {
        switch group.kind {
        case "renamed": String(localized: "\(group.name + (group.name.last?.isASCII == true ? " " : ""))里多下载的一份")
        case "scattered": group.name.isEmpty ? String(localized: "散在各处的") : group.name
        default: group.name.isEmpty ? String(localized: "两个文件夹里的同一批") : group.name
        }
    }
}

// MARK: - Shared pieces

private struct TidyTitle: View {
    let theme: Theme
    let title: String
    let detail: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(.system(size: 24, weight: .semibold))
            Text(detail).font(.system(size: 13)).foregroundStyle(theme.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct TidyMessage: View {
    let theme: Theme
    let title: String
    let detail: String
    var progress: Double?
    var action: LocalizedStringKey?
    var perform: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            Text(verbatim: title).font(.system(size: 20, weight: .semibold))
            if !detail.isEmpty {
                Text(verbatim: detail).font(.system(size: 13)).foregroundStyle(theme.secondaryText.color)
                    .multilineTextAlignment(.center).frame(maxWidth: 440)
            }
            if let progress {
                ProgressView(value: min(max(progress, 0), 1)).tint(theme.accent.color).frame(width: 280)
            }
            if let action { Button(action, action: perform).buttonStyle(AccentButton(theme: theme)).padding(.top, 4) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TidyFooter<Leading: View, Trailing: View>: View {
    let theme: Theme
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            leading
            Spacer(minLength: 12)
            trailing
        }
        .padding(.leading, 20).padding(.trailing, 14).padding(.vertical, 13)
        .background(theme.line.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        .padding(.top, 12)
    }
}

/// Pictures of the app are drawn without scroll views, which do not render off screen.
struct TidyScroll<Content: View>: View {
    let live: Bool
    @ViewBuilder let content: Content

    var body: some View {
        let column = VStack(alignment: .leading, spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading)
        if live { ScrollView { column } } else { column.frame(maxHeight: .infinity, alignment: .top) }
    }
}

struct AccentButton: ButtonStyle {
    let theme: Theme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
            .padding(.horizontal, 17).padding(.vertical, 9)
            .foregroundStyle(theme.ink(on: theme.accent).color)
            .background(theme.accent.color, in: Capsule())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}
