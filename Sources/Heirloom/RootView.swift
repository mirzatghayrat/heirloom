import AppKit
import ScanCore
import SwiftUI

/// The window: the side panel and the map, or what stands in for them before a scan exists.
struct RootView: View {
    @ObservedObject var model: AppModel
    var live = true
    @State private var dropping = false

    var body: some View {
        let theme = model.theme
        ZStack(alignment: .topLeading) {
            theme.background.color.ignoresSafeArea()
            WindowGrip()
            switch model.phase {
            case .checking:
                EmptyView()
            case .needsPairing:
                PairingView(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                if let catalog = model.catalog {
                    HStack(spacing: 0) {
                        // 照片 is the photo library: it takes the whole window.
                        if !model.fullPage {
                            SidePanel(model: model, catalog: catalog).frame(width: Metrics.panelWidth)
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }
                        MapArea(model: model, live: live)
                    }
                    .animation(.spring(response: 0.45, dampingFraction: 0.86), value: model.fullPage)
                } else if let problem = model.problem {
                    // Nothing saved yet, and the Mac mini cannot be reached.
                    VStack(alignment: .leading, spacing: 12) {
                        Text(problem.title).font(.system(size: 24, weight: .semibold))
                        Text(problem.detail).font(.system(size: 14)).foregroundStyle(theme.secondaryText.color)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            Button("再试一次") { model.refresh() }.buttonStyle(PillButton(theme: theme, filled: true))
                            Button("连接设置…") { model.connectionSettingsOpen = true }.buttonStyle(PillButton(theme: theme, filled: false))
                        }
                        .padding(.top, 6)
                        TailscaleButton(model: model)
                    }
                    .frame(width: 420, alignment: .leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if dropping {
                DropFrame(theme: theme).allowsHitTesting(false)
            }
            if let menu = model.menu, model.phase == .ready {
                // A click anywhere else closes the menu.
                Color.black.opacity(0.001)
                    .onTapGesture { model.show(menu: nil) }
                switch menu {
                case .disks:
                    DiskPicker(model: model)
                        .offset(x: 18, y: 96)
                        .transition(.scale(scale: 0.94, anchor: .topLeading).combined(with: .opacity))
                case .dropOff:
                    DropOffSection(model: model, height: 460)
                        .padding(14)
                        .frame(width: 340, alignment: .topLeading)
                        .fixedSize(horizontal: false, vertical: true)
                        .menuCard(theme)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, 50).padding(.top, 48)
                        .transition(.scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity))
                case .settings:
                    SettingsMenu(model: model)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, 14).padding(.top, 48)
                        .transition(.scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity))
                }
            }
        }
        .sheet(isPresented: $model.connectionSettingsOpen) { ConnectionSettings(model: model) }
        .overlay(alignment: .bottom) {
            if let notice = model.notice {
                Text(notice).font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(theme.background.lighter(theme.isDark ? 0.1 : -0.05).color, in: Capsule())
                    .overlay(Capsule().strokeBorder(theme.line.color.opacity(0.2)))
                    .padding(.bottom, 30)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.phase == .ready && !model.showsPhotos && model.drop(urls.filter(\.isFileURL))
        } isTargeted: { dropping = $0 && model.phase == .ready && !model.showsPhotos }
        .foregroundStyle(theme.text.color)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .ignoresSafeArea()
    }
}

/// The strip along the top of the window, as tall as the bar: the window can be dragged
/// from any empty spot in it, not only from the thin title bar macOS keeps. It sits behind
/// everything, so buttons in the bar still get their clicks.
private struct WindowGrip: View {
    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: Metrics.barHeight)
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .allowsWindowActivationEvents(true)
            .onTapGesture(count: 2) { Self.titleBarDoubleClick() }
    }

    /// Does what a double-click on a title bar does, as chosen in System Settings.
    private static func titleBarDoubleClick() {
        guard let window = NSApp.keyWindow else { return }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": window.performMiniaturize(nil)
        case "None": break
        default: window.performZoom(nil)
        }
    }
}

private struct MapArea: View {
    @ObservedObject var model: AppModel
    let live: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                if model.showsPhotos {
                    // Back to 照片 in Heirloom (its folders), where 「在 Immich 看照片」 comes back here.
                    BackButton(model: model, parent: "Heirloom") { model.photosAsFolders = true }
                } else if model.showsDropOffPage {
                    Button { model.closeDropOffPage() } label: {
                        Label("返回地图", systemImage: "chevron.left").font(.system(size: 13, weight: .medium))
                    }
                    .buttonStyle(PillButton(theme: model.theme, filled: false, compact: true))
                    .help("回到地图（Esc）")
                } else if let parent = parentName {
                    BackButton(model: model, parent: parent)
                        .transition(.scale(scale: 0.85, anchor: .leading).combined(with: .opacity))
                }
                Spacer()
                if !model.fullPage { DropOffButton(model: model) }
                if !model.showsPhotos { GearButton(model: model) }
            }
            .frame(height: Metrics.barHeight)
            // Without the panel, the bar starts after the window's traffic lights.
            // Without the panel, the bar starts just after the window's traffic lights.
            .padding(.leading, leading)
            .padding(.trailing, Metrics.mapInsets.trailing - 6)

            ZStack(alignment: .topLeading) {
                MapCanvas(model: model, live: live)
                    .opacity(model.showsFiles || model.fullPage ? 0 : 1)
                    .allowsHitTesting(!model.showsFiles && !model.fullPage)
                if model.showsDropOffPage {
                    DropOffPage(model: model, desk: model.desk).transition(.opacity)
                } else if model.showsPhotos {
                    PhotosView(model: model).transition(.opacity)
                } else if model.showsFiles {
                    FilesView(model: model).transition(.opacity)
                } else {
                    HoverCard(pointer: model.pointer, theme: model.theme, bounds: model.mapSize)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: model.showsFiles)
            // The photo library runs to the window's edges, like an app of its own.
            .padding(model.fullPage ? EdgeInsets() : Metrics.mapInsets)
        }
        // Above the photo library the bar takes Immich's own colour, so the two read as one page.
        .background { if model.showsPhotos { PhotosBarColor(web: model.immichWeb).ignoresSafeArea() } }
    }

    /// In full screen the photo bar lines up with Immich's logo; in a window it starts just
    /// after the traffic lights.
    private var leading: CGFloat {
        guard model.fullPage else { return Metrics.mapInsets.leading }
        return model.windowIsFullScreen && model.showsPhotos ? 17 : 76
    }

    /// The folder one level up, while inside a folder.
    private var parentName: String? {
        guard let catalog = model.catalog, model.canGoUp, model.canNavigate else { return nil }
        // The loose files of a folder go back to that folder's map.
        if model.files?.looseOnly == true { return catalog.crumbs(to: model.focus).last?.name }
        return catalog.crumbs(to: model.focus).dropLast().last?.name
    }
}

/// One dot per colour scheme.
struct ThemeDots: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 9) {
            ForEach(Theme.all) { theme in
                Button { model.theme = theme } label: {
                    Circle()
                        .fill(LinearGradient(colors: [theme.tones[0].color, theme.tones[1].color],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 15, height: 15)
                        .overlay(Circle().strokeBorder(model.theme.text.color.opacity(model.theme == theme ? 0.9 : 0), lineWidth: 1.5).padding(-3.5))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(theme.name)
            }
        }
    }
}

/// The whole window takes files: they are copied into Drop-off on the Mac mini. While files
/// are dragged over it, a frame says so.
private struct DropFrame: View {
    let theme: Theme

    var body: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(theme.text.color.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .background(theme.background.color.opacity(0.6), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 30, weight: .medium))
                    Text("放进 Drop-off").font(.system(size: 18, weight: .semibold))
                    Text("拷完逐个核对，同名文件不覆盖").font(.system(size: 12.5))
                        .foregroundStyle(theme.secondaryText.color)
                }
            }
            .padding(14)
    }
}

struct PillButton: ButtonStyle {
    let theme: Theme
    let filled: Bool
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .padding(.horizontal, compact ? 11 : 16).padding(.vertical, compact ? 5 : 8)
            .foregroundStyle(filled ? theme.background.color : theme.text.color)
            .background(filled ? theme.text.color : .clear, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.text.color.opacity(filled ? 0 : 0.5)))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Goes up one folder; shown above the map while inside a folder.
private struct BackButton: View {
    @ObservedObject var model: AppModel
    let parent: String
    var action: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        let theme = model.theme
        Button { if let action { action() } else { model.goUp() } } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                    .offset(x: hovering ? -2 : 0)
                Text(parent).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(hovering ? theme.text.color : theme.secondaryText.color)
            .padding(.leading, 12).padding(.trailing, 15).padding(.vertical, 8)
            .background(theme.line.color.opacity(hovering ? 0.12 : 0.06), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 260, alignment: .leading)
        .fixedSize()
        .scaleEffect(hovering ? 1.03 : 1, anchor: .leading)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.35, dampingFraction: 0.55), value: hovering)
        .help("回到上一层（Esc）")
    }
}

/// Drop-off, the one folder on the Mac mini this app puts files into: a tray beside the
/// settings, with how many things wait there and a ring while files are going in. Files can
/// be dropped anywhere on the window.
private struct DropOffButton: View {
    @ObservedObject var model: AppModel
    @State private var hovering = false

    var body: some View {
        let theme = model.theme
        let open = model.menu == .dropOff
        let queue = model.transfers
        Button { model.showDropOff() } label: {
            HStack(spacing: 6) {
                ZStack {
                    if queue.isRunning {
                        Circle().stroke(theme.line.color.opacity(0.2), lineWidth: 2)
                        Circle().trim(from: 0, to: max(0.03, queue.progress))
                            .stroke(theme.tones[2].color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    Image(systemName: "tray.and.arrow.down").font(.system(size: queue.isRunning ? 10 : 13, weight: .medium))
                }
                .frame(width: 22, height: 22)
                Text("Drop-off").font(.system(size: 12.5, weight: .medium))
                if let count = model.dropOffCount, count > 0 {
                    Text("\(count)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 1.5)
                        .background(theme.line.color.opacity(0.16), in: Capsule())
                }
            }
            .foregroundStyle(hovering || open ? theme.text.color : theme.secondaryText.color)
            .padding(.leading, 8).padding(.trailing, 12).padding(.vertical, 4)
            .background(theme.line.color.opacity(open ? 0.14 : hovering ? 0.1 : 0.05), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: hovering)
        .help("拖进窗口的文件会放进 Mac mini 的 Drop-off（⇧⌘D）")
    }
}

private struct PhotosBarColor: View {
    @ObservedObject var web: ImmichWebView
    var body: some View { web.pageColor }
}

/// Opens the settings.
private struct GearButton: View {
    @ObservedObject var model: AppModel
    @State private var hovering = false

    var body: some View {
        let theme = model.theme
        let open = model.menu == .settings
        Button { model.show(menu: .settings) } label: {
            Image(systemName: "gearshape").font(.system(size: 14, weight: .medium))
                .foregroundStyle(hovering || open ? theme.text.color : theme.secondaryText.color)
                .rotationEffect(.degrees(hovering || open ? 40 : 0))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.4, dampingFraction: 0.6), value: hovering || open)
        .help("设置")
    }
}
