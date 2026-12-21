import QuickLook
import SwiftUI

/// Drop-off as a page of its own: what just arrived, the photos found on the disk, and
/// what is stored more than once.
struct DropOffPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var tidy: TidyDesk
    @ObservedObject var butler: ButlerDesk

    var body: some View {
        Group {
            if let stage = butler.stage, !butler.away {
                ButlerView(model: model, desk: butler, stage: stage).transition(.opacity)
            } else if butler.known || !model.interactive {
                lists.transition(.opacity)
            } else {
                ButlerComing(theme: model.theme)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: butler.away)
        .animation(.easeInOut(duration: 0.22), value: butler.butler == nil)
        .onAppear { if model.interactive { tidy.watch(); butler.watch() } }
        .onDisappear { tidy.stopWatching(); butler.stopWatching() }
    }

    /// The plain lists: all there is without a butler, and one step behind it with one.
    private var lists: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if butler.butler != nil {
                    Button { butler.away = false } label: {
                        Label("管家", systemImage: "chevron.left").font(.system(size: 13, weight: .medium))
                    }
                    .buttonStyle(PillButton(theme: model.theme, filled: false, compact: true)).help("回到管家（Esc）")
                }
                TidyTabs(tidy: tidy, theme: model.theme)
                Spacer()
            }
            .padding(.horizontal, 28)
            switch tidy.tab {
            case .arrived: ArrivedView(model: model, desk: model.desk)
            case .photos: FoundPhotosView(model: model, tidy: tidy).modifier(TidyColumn())
            case .duplicates: DuplicatesView(model: model, tidy: tidy).modifier(TidyColumn())
            }
        }
    }
}

private struct TidyColumn: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28).padding(.top, 6).padding(.bottom, 22)
    }
}

/// What waits in Drop-off: places to put things on the left, the things on the right.
private struct ArrivedView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: DropOffDesk

    var body: some View {
        let theme = model.theme
        HStack(spacing: 0) {
            PlacesColumn(model: model, desk: desk)
                .frame(width: Metrics.panelWidth - 28)
                .padding(.leading, 28).padding(.trailing, 16)
            VStack(alignment: .leading, spacing: 0) {
                header
                KindChips(desk: desk, theme: theme).padding(.top, 14)
                if desk.duplicatesReady, !desk.duplicateItems.isEmpty, desk.kind == nil, desk.query.isEmpty {
                    DuplicatesBanner(desk: desk, theme: theme).padding(.top, 14)
                }
                ItemsList(model: model, desk: desk).padding(.top, 10)
                if let pending = desk.pending {
                    ConfirmBar(desk: desk, theme: theme, pending: pending).padding(.top, 10)
                } else if !desk.selection.isEmpty {
                    SelectionBar(model: model, desk: desk).padding(.top, 10)
                }
            }
            .padding(.trailing, 22).padding(.bottom, 22)
        }
        .onAppear { if model.interactive { desk.load() } }
        .quickLookPreview($desk.preview)
        .onKeyPress(.space) {
            desk.togglePreview()
            return .handled
        }
        .animation(.easeOut(duration: 0.2), value: desk.pending)
        .animation(.easeOut(duration: 0.2), value: desk.selection.isEmpty)
    }

    private var header: some View {
        let theme = model.theme
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("Drop-off").font(.system(size: 26, weight: .semibold))
            Text(String(localized: "\(desk.items.count) 样 · \(Format.size(UInt64(desk.totalBytes)))"))
                .font(.system(size: 13)).monospacedDigit()
                .foregroundStyle(theme.secondaryText.color)
            if desk.loading { ProgressView().controlSize(.small) }
            Spacer()
            if let last = desk.lastMove {
                Button("撤销刚才的移动（\(last.names.count) 样）") { desk.undo() }
                    .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12))
                TextField("搜索名字", text: $desk.query).textFieldStyle(.plain).font(.system(size: 13))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(width: 200)
            .background(theme.line.color.opacity(0.08), in: Capsule())
        }
    }
}

// MARK: - Places

/// Where things can go: folders in 资料, the ones used most on top, and a new folder.
private struct PlacesColumn: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: DropOffDesk
    @State private var naming = false
    @State private var newName = ""
    @State private var made: [String] = []

    var body: some View {
        let theme = model.theme
        VStack(alignment: .leading, spacing: 0) {
            Text("放到…").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.secondaryText.color)
                .padding(.bottom, 4)
            Text(desk.selection.isEmpty ? "把右边的东西拖到这里的文件夹上，或者先勾选再点文件夹。"
                                        : "点一个文件夹，把勾选的 \(desk.selection.count) 样放进去。")
                .font(.system(size: 11.5)).foregroundStyle(theme.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 12)
            Scrolling(live: model.interactive) {
                VStack(spacing: 2) {
                    ForEach(places, id: \.path) { place in
                        PlaceRow(model: model, desk: desk, title: place.title, path: place.path)
                    }
                    if naming {
                        HStack(spacing: 6) {
                            Image(systemName: "folder.badge.plus").font(.system(size: 13))
                            TextField("新文件夹的名字", text: $newName).textFieldStyle(.plain).font(.system(size: 13))
                                .onSubmit(create)
                            Button("建") { create() }
                                .buttonStyle(PillButton(theme: theme, filled: true, compact: true))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                    } else {
                        Button { naming = true } label: {
                            Label("在资料里新建文件夹", systemImage: "folder.badge.plus").font(.system(size: 12.5))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.secondaryText.color)
                    }
                }
            }
        }
        .padding(.top, 14)
    }

    /// Folders used most first, then the rest of 资料.
    private var places: [(title: String, path: String)] {
        var seen = Set<String>()
        var out: [(String, String)] = []
        let used = desk.places.counts.values.flatMap { $0 }
            .reduce(into: [String: Int]()) { $0[$1.key, default: 0] += $1.value }
            .sorted { $0.value > $1.value }.map(\.key)
        for path in made + used where path != Paths.dropOff && seen.insert(path).inserted {
            out.append((DropOffDesk.title(of: path).replacingOccurrences(of: RemoteTree.familyName + " › ", with: ""), path))
        }
        for target in model.moveTargets where !target.path.isEmpty && model.serverPath(of: model.focus) != target.path
            && target.path != Paths.dropOff && !target.path.hasPrefix(Paths.dropOff + "/") {
            if seen.insert(target.path).inserted { out.append((target.title, target.path)) }
        }
        return out
    }

    private func create() {
        let name = newName
        Task {
            if let path = await desk.makeFolder(name) {
                made.insert(path, at: 0)
                newName = ""
                naming = false
            }
        }
    }
}

private struct PlaceRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: DropOffDesk
    let title: String
    let path: String
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        let theme = model.theme
        Button {
            guard !desk.selection.isEmpty else { return }
            desk.ask(.move(Array(desk.selection).sorted(), to: path))
        } label: {
            HStack(spacing: 8) {
                Image(systemName: targeted ? "folder.fill" : "folder").font(.system(size: 13))
                    .foregroundStyle(theme.tones[2].color)
                Text(title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(theme.line.color.opacity(targeted ? 0.2 : hovering && !desk.selection.isEmpty ? 0.1 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .dropDestination(for: String.self) { names, _ in
            let list = names.flatMap { $0.split(separator: "\n").map(String.init) }
            guard !list.isEmpty else { return false }
            desk.ask(.move(list, to: path))
            return true
        } isTargeted: { targeted = $0 }
    }
}

// MARK: - The list

private struct KindChips: View {
    @ObservedObject var desk: DropOffDesk
    let theme: Theme

    var body: some View {
        HStack(spacing: 6) {
            chip(nil, title: "全部", count: desk.items.count)
            ForEach(DropKind.allCases) { kind in
                let count = desk.count(kind)
                if count > 0 { chip(kind, title: kind.title, count: count) }
            }
        }
    }

    private func chip(_ kind: DropKind?, title: LocalizedStringKey, count: Int) -> some View {
        let on = desk.kind == kind
        return Button { desk.kind = kind } label: {
            HStack(spacing: 5) {
                if let kind { Image(systemName: kind.symbol).font(.system(size: 11)) }
                Text(title).font(.system(size: 12.5, weight: on ? .semibold : .medium))
                Text("\(count)").font(.system(size: 11.5)).monospacedDigit().opacity(0.7)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(on ? theme.text.color : theme.secondaryText.color)
            .background(theme.line.color.opacity(on ? 0.18 : 0.06), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct DuplicatesBanner: View {
    @ObservedObject var desk: DropOffDesk
    let theme: Theme

    var body: some View {
        let dups = desk.duplicateItems
        let bytes = dups.reduce(Int64(0)) { $0 + max(0, $1.bytes) }
        HStack(spacing: 10) {
            Image(systemName: "square.on.square").font(.system(size: 14)).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "\(dups.count) 样盘上已经有一模一样的了 · \(Format.size(UInt64(bytes)))"))
                    .font(.system(size: 13, weight: .medium))
                Text("内容完全相同，另一份在别的文件夹里。可以只留那一份。")
                    .font(.system(size: 11.5)).foregroundStyle(theme.secondaryText.color)
            }
            Spacer()
            Button("勾选它们") { desk.selection = Set(dups.map(\.name)) }
                .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
        }
        .padding(12)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.25)))
    }
}

private struct ItemsList: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: DropOffDesk

    var body: some View {
        let theme = model.theme
        let items = desk.shown
        Group {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray").font(.system(size: 30)).foregroundStyle(theme.secondaryText.color)
                    Text(desk.items.isEmpty ? "Drop-off 是空的。把文件拖进窗口就会放到这里。" : "没有符合的")
                        .font(.system(size: 13)).foregroundStyle(theme.secondaryText.color)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Scrolling(live: model.interactive) {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            DropRow(model: model, desk: desk, item: item)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(theme.line.color.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct DropRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: DropOffDesk
    let item: BrowseItem
    @State private var hovering = false

    var body: some View {
        let theme = model.theme
        let selected = desk.selection.contains(item.name)
        HStack(spacing: 10) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15))
                .foregroundStyle(selected ? theme.tones[2].color : theme.secondaryText.color.opacity(hovering ? 0.9 : 0.45))
                .onTapGesture { toggle() }
            FileIcon(name: item.name, isDir: item.isDir, size: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                if let same = desk.duplicates[item.name]?.first {
                    Text("盘上已有：\(DropOffDesk.title(of: same))").font(.system(size: 11))
                        .foregroundStyle(.orange).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let place = desk.suggestion(for: item), desk.duplicates[item.name] == nil {
                Button {
                    desk.ask(.move([item.name], to: place))
                } label: {
                    Label("放到 \(DropOffDesk.title(of: place).replacingOccurrences(of: RemoteTree.familyName + " › ", with: ""))",
                          systemImage: "arrow.turn.down.right")
                        .font(.system(size: 11.5)).lineLimit(1)
                }
                .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                .help("你以前把这类东西放在那里")
            }
            if let date = item.modified {
                Text(Format.relative(date)).font(.system(size: 11.5)).foregroundStyle(theme.secondaryText.color)
                    .frame(width: 90, alignment: .trailing)
            }
            Text(Format.size(UInt64(max(0, item.bytes)))).font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(theme.secondaryText.color)
                .frame(width: 70, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(selected ? theme.line.color.opacity(0.12) : hovering ? theme.line.color.opacity(0.06) : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) {
            desk.selection = [item.name]
            desk.togglePreview()
        }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) { toggle() }
            else { desk.selection = selected && desk.selection.count == 1 ? [] : [item.name] }
        }
        .draggable(dragPayload)
    }

    private func toggle() {
        if desk.selection.contains(item.name) { desk.selection.remove(item.name) } else { desk.selection.insert(item.name) }
    }

    /// Dragging a selected row carries the whole selection.
    private var dragPayload: String {
        desk.selection.contains(item.name) ? desk.selection.sorted().joined(separator: "\n") : item.name
    }
}

// MARK: - Bars

private struct SelectionBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: DropOffDesk

    var body: some View {
        let theme = model.theme
        let picked = desk.selectedItems
        let bytes = picked.reduce(Int64(0)) { $0 + max(0, $1.bytes) }
        let media = picked.filter { DropKind.of($0) == .media }
        HStack(spacing: 10) {
            Text(String(localized: "已选 \(picked.count) 样 · \(Format.size(UInt64(bytes)))")).font(.system(size: 13, weight: .medium))
            Spacer()
            if desk.canImport, !media.isEmpty {
                Button { desk.ask(.importPhotos(media.map(\.name))) } label: {
                    Label("放进照片库", systemImage: "photo.badge.plus")
                }
                .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
            }
            if desk.canTrash {
                Button { desk.ask(.trash(picked.map(\.name))) } label: { Label("移到废纸篓…", systemImage: "trash") }
                    .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
            }
            Button("取消选择") { desk.selection = [] }
                .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(theme.line.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// The yes-or-no before anything changes on the disk, saying exactly what will happen.
private struct ConfirmBar: View {
    @ObservedObject var desk: DropOffDesk
    let theme: Theme
    let pending: DropOffDesk.Pending

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 14))
            Text(question).font(.system(size: 13)).lineLimit(2)
            Spacer()
            Button("取消") { desk.pending = nil }
                .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
            Button(desk.working ? "正在进行…" : action) { desk.confirm() }
                .buttonStyle(PillButton(theme: theme, filled: true, compact: true))
                .disabled(desk.working)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(theme.tones[2].color.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
    }

    private var symbol: String {
        switch pending {
        case .move: "arrow.turn.down.right"
        case .trash: "trash"
        case .importPhotos: "photo.badge.plus"
        }
    }

    private var question: String {
        switch pending {
        case .move(let names, let target):
            String(localized: "把\(Self.what(names))移到 \(DropOffDesk.title(of: target))？同名的不会被覆盖。")
        case .trash(let names):
            String(localized: "把\(Self.what(names))放进 Mac mini 的废纸篓？需要时可以在那里放回。")
        case .importPhotos(let names):
            String(localized: "把\(Self.what(names))放进照片库？原文件留在 Drop-off。")
        }
    }

    private var action: LocalizedStringKey {
        switch pending {
        case .move: "移动"
        case .trash: "放进废纸篓"
        case .importPhotos: "放进照片库"
        }
    }

    private static func what(_ names: [String]) -> String {
        names.count == 1 ? "「\(names[0])」" : String(localized: " \(names.count) 样")
    }
}

/// A scroll view in the window; plain content in snapshots, which cannot draw scroll views.
private struct Scrolling<Content: View>: View {
    let live: Bool
    @ViewBuilder let content: Content

    var body: some View {
        if live { ScrollView { content } } else { content.frame(maxHeight: .infinity, alignment: .top) }
    }
}

/// Shown when the Mac mini takes a moment to say what the butler has done; never for a blink.
private struct ButlerComing: View {
    let theme: Theme
    @State private var slow = false

    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("正在问 Mac mini…").font(.system(size: 13)).foregroundStyle(theme.secondaryText.color)
        }
        .opacity(slow ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            withAnimation(.easeOut(duration: 0.3)) { slow = true }
        }
    }
}
