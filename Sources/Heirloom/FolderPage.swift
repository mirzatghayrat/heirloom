import AppKit
import QuickLookUI
import SwiftUI

/// A folder opened inside the app: photos and videos as pictures, anything else as a list.
/// One press opens a thing; what else can be done with it is in its menu.
struct FolderPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: FolderDesk
    @Environment(\.accessibilityReduceMotion) private var still

    private static let gap: CGFloat = 14, side: CGFloat = 28

    var body: some View {
        ZStack {
            if let level = desk.level {
                VStack(alignment: .leading, spacing: 16) {
                    header(level)
                    things(level)
                }
                .id(level.id)
                .transition(.opacity.combined(with: .scale(scale: still ? 1 : 0.985)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Header

    private func header(_ level: FolderDesk.Level) -> some View {
        let theme = model.theme, crumbs = FolderDesk.crumbs(level.path)
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: level.name).font(.system(size: 26, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)
                    if let items = level.items, !items.isEmpty {
                        Text(String(localized: "\(items.count) 样 · \(Format.size(UInt64(level.bytes)))")).font(.system(size: 13)).monospacedDigit()
                            .foregroundStyle(theme.secondaryText.color).fixedSize()
                    }
                    if !level.sides.isEmpty {
                        CrumbLink(theme: theme, title: level.showsSides ? String(localized: "收起相机附带文件")
                                  : String(localized: "另有 \(level.sides.count) 个相机附带文件")) { desk.toggleSides() }
                            .fixedSize().help("相机存的小样和说明，跟照片、视频同名")
                    }
                }
                if crumbs.count > 1 {
                    HStack(spacing: 5) {
                        ForEach(Array(crumbs.dropLast().enumerated()), id: \.offset) { index, crumb in
                            if index > 0 { chevron }
                            CrumbLink(theme: theme, title: crumb.title) { desk.up(to: crumb.path) }
                        }
                    }
                }
            }
            Spacer(minLength: 12)
            Button("在访达中显示") { model.revealServerPath(level.path, select: true) }
                .buttonStyle(PillButton(theme: theme, filled: false, compact: true)).fixedSize().padding(.top, 6)
        }
        .padding(.horizontal, Self.side).padding(.top, 4)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(model.theme.secondaryText.color.opacity(0.6)).accessibilityHidden(true)
    }

    // MARK: Contents

    @ViewBuilder private func things(_ level: FolderDesk.Level) -> some View {
        if let error = level.error, level.items == nil {
            message(error.title, error.detail) { desk.retry() }
        } else if let items = level.items {
            if items.isEmpty { message(String(localized: "这里是空的"), "", retry: nil) } else { scroll(level, items) }
        } else {
            LateSpinner().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func message(_ title: String, _ detail: String, retry: (() -> Void)?) -> some View {
        VStack(spacing: 8) {
            Text(verbatim: title).font(.system(size: 15, weight: .medium))
            if !detail.isEmpty {
                Text(verbatim: detail).font(.system(size: 12.5)).foregroundStyle(model.theme.secondaryText.color)
                    .multilineTextAlignment(.center).frame(maxWidth: 360)
            }
            if let retry { Button("再试一次", action: retry).buttonStyle(PillButton(theme: model.theme, filled: false, compact: true)).padding(.top, 4) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func scroll(_ level: FolderDesk.Level, _ items: [BrowseItem]) -> some View {
        if model.interactive {
            ScrollViewReader { reader in
                ScrollView { contents(level, items) }
                    // Back from a folder or a file: where it was left.
                    .onAppear { if let picked = level.picked { reader.scrollTo(picked, anchor: .center) } }
                    .onChange(of: level.picked) { _, picked in if let picked { reader.scrollTo(picked) } }
            }
        } else {
            contents(level, items).frame(maxHeight: .infinity, alignment: .top).clipped()
        }
    }

    @ViewBuilder private func contents(_ level: FolderDesk.Level, _ items: [BrowseItem]) -> some View {
        if FilesView.isMostlyMedia(items) {
            GridOfThings(minimum: 168, gap: Self.gap, desk: desk) {
                ForEach(items) { item in
                    FolderThing(model: model, desk: desk, folder: level.path, item: item, picked: level.picked == item.name, tile: true)
                }
            }
            .padding(.horizontal, Self.side).padding(.top, 4).padding(.bottom, 28)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    FolderThing(model: model, desk: desk, folder: level.path, item: item, picked: level.picked == item.name, tile: false)
                }
            }
            .padding(.horizontal, Self.side - 12).padding(.bottom, 28)
            .onAppear { desk.columns = 1 }
        }
    }
}

/// As many columns as fit; the arrow keys need to know how many that are.
private struct GridOfThings<Content: View>: View {
    let minimum: CGFloat
    let gap: CGFloat
    let desk: FolderDesk
    @ViewBuilder let content: Content
    @State private var columns = 6

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns), spacing: 18) { content }
            .onGeometryChange(for: Int.self) { max(1, Int(($0.size.width + gap) / (minimum + gap))) } action: { columns = $0; desk.columns = $0 }
            .onAppear { desk.columns = columns }
    }
}

/// One thing in the folder, as a picture or as a line.
private struct FolderThing: View {
    let model: AppModel
    let desk: FolderDesk
    let folder: String
    let item: BrowseItem
    let picked: Bool
    let tile: Bool
    @State private var hovering = false

    var body: some View {
        let path = Paths.join(folder, item.name)
        Button { desk.press(item) } label: {
            if tile { TileFace(model: model, folder: folder, item: item, picked: picked, hovering: hovering) } else { line }
        }
        .buttonStyle(PressesIn())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .contextMenu {
            Button("打开") { desk.press(item) }
            if !item.isDir { Button("用默认 App 打开") { model.openServerPath(path) } }
            Button("在访达中显示") { model.revealServerPath(path, select: true) }
            Button("拷贝路径") { model.copyServerPath(path) }
        }
        .accessibilityLabel(Text(verbatim: item.name + Format.comma + Format.size(UInt64(max(0, item.bytes)))))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .id(item.name)
    }

    private var line: some View {
        let theme = model.theme
        return HStack(spacing: 12) {
            FileIcon(name: item.name, isDir: item.isDir, size: 24)
            Text(verbatim: item.name).font(.system(size: 13.5)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 12)
            if item.isDir, let count = item.itemsCount {
                Text("\(count) 样").font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.secondaryText.color)
            }
            Text(verbatim: item.modified.map { $0.formatted(date: .numeric, time: .omitted) } ?? "")
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.secondaryText.color)
                .frame(width: 92, alignment: .trailing)
            Text(Format.size(UInt64(max(0, item.bytes)))).font(.system(size: 13)).monospacedDigit()
                .foregroundStyle(theme.secondaryText.color).frame(width: 76, alignment: .trailing)
        }
        .padding(.vertical, 8).padding(.horizontal, 12)
        .background(theme.line.color.opacity(picked ? 0.13 : hovering ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
    }
}

private struct CrumbLink: View {
    let theme: Theme
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: title).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(hovering ? theme.text.color : theme.secondaryText.color)
                .padding(.vertical, 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// Only when there is something to wait for: most folders are there before it would show.
struct LateSpinner: View {
    @State private var late = false
    var body: some View {
        ProgressView().controlSize(.small).opacity(late ? 1 : 0)
            .task { try? await Task.sleep(for: .milliseconds(300)); withAnimation(.easeOut(duration: 0.2)) { late = true } }
    }
}

// MARK: - A file, as large as the window

/// Above everything else in the window, whichever page the file was pressed on.
struct FileLookLayer: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: FolderDesk

    var body: some View {
        if let look = desk.look {
            FileLook(model: model, desk: desk, look: look).transition(.opacity.combined(with: .scale(scale: 0.985)))
        }
    }
}

private struct FileLook: View {
    @ObservedObject var model: AppModel
    let desk: FolderDesk
    let look: FolderDesk.Look

    var body: some View {
        let theme = model.theme
        ZStack {
            theme.background.color.contentShape(Rectangle()).onTapGesture { desk.closeLook() }
            Group {
                if let trouble = look.trouble {
                    VStack(spacing: 12) {
                        FileIcon(name: look.name, isDir: false, size: 72)
                        Text(verbatim: trouble).font(.system(size: 13.5)).foregroundStyle(theme.secondaryText.color)
                            .multilineTextAlignment(.center).frame(maxWidth: 380)
                    }
                } else if let url = look.url, model.interactive {
                    SystemPreview(url: url).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        // A large film takes a moment to come over the network; then it covers this.
                        .background { if FileKind.of(look.name) == .video { LateSpinner().id(look.path) } }
                } else {
                    LateSpinner()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 76).padding(.top, Metrics.barHeight + 4).padding(.bottom, 26)
            VStack(spacing: 0) {
                bar
                Spacer()
            }
            HStack {
                PageArrow(theme: theme, symbol: "chevron.left", label: "上一个") { desk.turn(-1) }.opacity(look.at > 0 ? 1 : 0)
                Spacer()
                PageArrow(theme: theme, symbol: "chevron.right", label: "下一个") { desk.turn(1) }.opacity(look.at + 1 < look.paths.count ? 1 : 0)
            }
            .padding(.horizontal, 18)
        }
        .accessibilityAddTraits(.isModal)
    }

    private var bar: some View {
        let theme = model.theme
        return HStack(spacing: 10) {
            BackButton(model: model, parent: desk.level?.name ?? model.pageName) { desk.closeLook() }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                Text(verbatim: look.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if look.paths.count > 1 {
                    Text(verbatim: "\(look.at + 1) / \(look.paths.count)").font(.system(size: 12)).monospacedDigit()
                        .foregroundStyle(theme.secondaryText.color).fixedSize()
                }
            }
            Spacer(minLength: 12)
            if let app = opener {
                Button("用\(app)打开") { model.openServerPath(look.path) }.fixedSize()
            }
            Button("在访达中显示") { model.revealServerPath(look.path, select: true) }.fixedSize()
        }
        .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
        .padding(.leading, model.windowIsFullScreen ? 17 : 76).padding(.trailing, 18)
        .frame(height: Metrics.barHeight)
    }

    /// The app this Mac opens such a file with.
    private var opener: String? {
        guard let url = look.url, let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return nil }
        return "「" + FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "") + "」"
    }
}

/// macOS's own preview, inside the window: photos, films, PDFs, documents.
private struct SystemPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.shouldCloseWithWindow = false
        view.autostarts = true
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) != url as NSURL { view.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        // A film would play on otherwise.
        view.previewItem = nil
        view.close()
    }
}
