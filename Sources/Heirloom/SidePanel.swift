import ScanCore
import SwiftUI

/// The column beside the map: what is being looked at, how full it is, and what is largest
/// or waiting in Drop-off.
struct SidePanel: View {
    @ObservedObject var model: AppModel
    let catalog: MapCatalog

    private var theme: Theme { model.theme }
    private var atTop: Bool { model.focus == FileTree.root }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // What is being looked at; fades over when that changes.
            VStack(alignment: .leading, spacing: 0) {
                if !atTop {
                    folderHeader
                } else if catalog.volume != nil {
                    diskHeader
                    if model.canShowKinds { KindSwitch(model: model).padding(.top, 20) }
                } else {
                    scannedFolderHeader
                }
                Spacer().frame(height: atTop && model.canShowKinds ? 14 : 26)
                GeometryReader { geometry in
                    if model.showsPhotos {
                        Text("拖照片或视频到右边，就会放进照片库。手机上的 Immich 也会自动备份到这里。")
                            .font(.system(size: 12.5)).lineSpacing(2)
                            .foregroundStyle(theme.secondaryText.color)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if model.files != nil {
                        SelectedFile(model: model)
                    } else {
                        list(catalog.items(in: model.focus), rows: Int(geometry.size.height / ItemRow.height))
                            .id(catalog.byKind).transition(.opacity)
                    }
                }
            }
            .id(model.target.path + "#\(model.focus)")
            .transition(.opacity)

            footer.padding(.top, 16)
        }
        .padding(.leading, 28).padding(.trailing, 16).padding(.top, 58).padding(.bottom, 22)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Headers

    /// The disk or folder being looked at; opens the menu to look at another one.
    private var targetName: some View {
        TargetName(model: model, name: catalog.volume?.name ?? "家里的盘")
    }

    /// While the first scan runs: how far it has got.
    @ViewBuilder private var scanLine: some View {
        if let scan = model.scan, scan.isFirst {
            Text(String(localized: "正在扫描 · 已经看过 \(Format.count(Int(scan.entries))) 项"))
                .font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(theme.secondaryText.color)
                .padding(.top, 6)
        }
    }

    /// The disk at a glance: a bar split into files, the rest in use, and free space, with
    /// the three figures under it.
    private var diskHeader: some View {
        let files = catalog.tree.nodes[FileTree.root].size
        let folders = model.folderCatalog ?? catalog
        let staging = folders.tree.index(ofPath: RemoteTree.treePath(forServerPath: Paths.staging))
            .map { folders.tree.nodes[$0].size } ?? 0
        let hidden = catalog.hiddenBytes
        let free = catalog.volume?.availableBytes ?? 0
        let solid = theme.tones[2].color
        let waiting = theme.tones[0].color
        let muted = theme.hidden.lighter(theme.isDark ? 0.07 : -0.08).color
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                targetName
                if let health = model.mainHealth { HealthBadge(theme: theme, health: health) }
            }
            scanLine
            CapacityBar(parts: [(files - min(staging, files), solid), (staging, waiting), (hidden, muted), (free, nil)],
                        outline: theme.line.color.opacity(0.42))
                .padding(.top, 18)
            HStack(alignment: .top, spacing: 0) {
                figure("已整理", Format.size(files - min(staging, files)), swatch: solid)
                figure("待整理", Format.size(staging), swatch: waiting)
                figure("可用", Format.size(free), swatch: nil)
            }
            .padding(.top, 13)
        }
    }

    /// A single folder was scanned: there is no disk to compare with.
    private var scannedFolderHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            targetName
            Text(catalog.tree.rootPath).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(theme.secondaryText.color).padding(.top, 6)
            scanLine
            HStack(alignment: .top, spacing: 0) {
                figure("大小", Format.size(catalog.tree.nodes[FileTree.root].size), swatch: theme.tones[2].color)
                if !catalog.isLive {
                    figure("文件和文件夹", Format.count(catalog.tree.entryCount), swatch: nil, outlined: false)
                }
            }
            .padding(.top, 18)
        }
    }

    private var folderHeader: some View {
        let crumbs = catalog.crumbs(to: model.focus)
        let node = catalog.tree.nodes[model.focus]
        let total = max(catalog.totalBytes, 1)
        let solid = theme.tones[2].color
        return VStack(alignment: .leading, spacing: 0) {
            // The way back: the nearest folders above this one.
            HStack(spacing: 5) {
                ForEach(Array(crumbs.dropLast().suffix(3)), id: \.index) { crumb in
                    Button(crumb.name) { model.go(to: crumb.index) }
                        .buttonStyle(.plain).lineLimit(1)
                    Text("›")
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(theme.secondaryText.color)
            Text(crumbs.last?.name ?? "")
                .font(.system(size: 24, weight: .semibold)).lineLimit(2)
                .padding(.top, 8)
            if !catalog.byKind, crumbs.count == 2, crumbs[1].name == RemoteTree.photosName, model.immichURL != nil || model.photos.ready {
                // 照片 shows photos; its folders are Immich's own storage.
                Button { model.photosAsFolders.toggle() } label: {
                    Label(!model.photosAsFolders ? "看存放文件夹" : model.photos.ready ? "看照片" : "在 Immich 看照片",
                          systemImage: model.photosAsFolders ? "photo.on.rectangle.angled" : "folder")
                }
                    .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                    .padding(.top, 10)
                    .help("照片的文件由 Immich 自己管理，看看就好，别手动改动")
            }
            CapacityBar(parts: [(node.size, solid), (total - min(node.size, total), nil)], outline: theme.line.color.opacity(0.42))
                .padding(.top, 18)
            HStack(alignment: .top, spacing: 0) {
                figure("大小", Format.size(node.size), swatch: solid)
                figure(catalog.volume == nil ? "占整个文件夹" : "占整块磁盘", Format.percent(Double(node.size) / Double(total)), swatch: nil)
            }
            .padding(.top, 13)
        }
    }

    /// One labelled number; the swatch ties it to its part of the bar.
    private func figure(_ label: LocalizedStringKey, _ value: String, swatch: Color?, outlined: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if swatch != nil || outlined {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(swatch ?? .clear)
                        .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .strokeBorder(theme.line.color.opacity(swatch == nil ? 0.55 : 0), lineWidth: 1))
                        .frame(width: 8, height: 8)
                }
                Text(label).font(.system(size: 11.5)).foregroundStyle(theme.secondaryText.color).lineLimit(1)
            }
            Text(value).font(.system(size: 17, weight: .medium)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Lists

    private func list(_ items: [MapItem], rows: Int) -> some View {
        let shown = items.filter { $0.kind != .free }.prefix(max(1, min(9, rows)))
        return VStack(spacing: 0) {
            ForEach(Array(shown)) { item in
                ItemRow(model: model, item: item, swatch: swatch(for: item), isOn: model.highlighted == item.id)
                divider
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(theme.line.color.opacity(0.1)).frame(height: 1)
    }

    /// The colour the item has on the map, so list and map can be matched at a glance.
    private func swatch(for item: MapItem) -> Color {
        theme.fill(model.scene?.tone(ofTopItem: item.id) ?? Tone(role: .neutral)).color
    }

    private var footer: some View {
        RefreshBar(model: model, scannedAt: catalog.tree.scannedAt)
    }
}

private struct ItemRow: View {
    /// Height of a row with its divider, for working out how many fit.
    static let height: CGFloat = 36.5

    @ObservedObject var model: AppModel
    let item: MapItem
    let swatch: Color
    let isOn: Bool
    @State private var hovering = false

    var body: some View {
        let theme = model.theme
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(swatch).frame(width: 11, height: 11)
            Text(item.title).font(.system(size: 13.5)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            if hovering, model.isPlace(item), model.canNavigate {
                Button { model.reveal(item) } label: { Image(systemName: "magnifyingglass") }
                    .help("在访达中显示")
            }
            Text(Format.size(item.size)).font(.system(size: 13)).monospacedDigit()
                .foregroundStyle(theme.secondaryText.color)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 9).padding(.horizontal, 8)
        .background(theme.line.color.opacity(isOn ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            model.listHover(inside ? item : nil)
        }
        .onTapGesture { model.open(item) }
    }
}

/// The whole disk by folder or by kind of file.
private struct KindSwitch: View {
    @ObservedObject var model: AppModel
    @Namespace private var pill

    var body: some View {
        let theme = model.theme
        HStack(spacing: 0) {
            choice("按文件夹", kinds: false)
            choice("按类型", kinds: true)
        }
        .padding(3)
        .background(theme.line.color.opacity(0.08), in: Capsule())
    }

    private func choice(_ title: LocalizedStringKey, kinds: Bool) -> some View {
        let theme = model.theme, on = model.byKind == kinds
        return Button { model.show(byKind: kinds) } label: {
            Text(title).font(.system(size: 12.5, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? theme.ink(on: theme.accent).color : theme.text.color)
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .background { if on { Capsule().fill(theme.accent.color).matchedGeometryEffect(id: "on", in: pill) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The name of the disk or folder at the top of the panel, which opens the disk menu.
private struct TargetName: View {
    @ObservedObject var model: AppModel
    let name: String
    @State private var hovering = false

    var body: some View {
        let theme = model.theme
        let open = model.menu == .disks
        Button { model.show(menu: .disks) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(name).font(.system(size: 24, weight: .semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(theme.secondaryText.color)
                    .rotationEffect(.degrees(open ? 180 : 0))
                    .offset(y: hovering && !open ? 1.5 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: hovering)
        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: open)
        .help("Mac mini 上的磁盘")
    }
}

/// How full a disk is: a filled part, then an outline for what is free.
struct UsageBar: View {
    let share: Double
    let fill: Color
    let outline: Color

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let used = max(3, min(width - 6, width * share))
            HStack(spacing: 2) {
                Capsule().fill(fill).frame(width: used)
                Capsule(style: .circular).strokeBorder(outline, lineWidth: 1)
            }
        }
        .frame(height: 5)
    }
}

/// A thin bar split in proportion. A part without a colour is drawn as an empty outline.
private struct CapacityBar: View {
    let parts: [(size: UInt64, color: Color?)]
    let outline: Color

    var body: some View {
        GeometryReader { geometry in
            let shown = parts.filter { $0.size > 0 }
            let total = Double(shown.reduce(0) { $0 + $1.size })
            let usable = geometry.size.width - 3 * CGFloat(max(shown.count - 1, 0))
            HStack(spacing: 3) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, part in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(part.color ?? .clear)
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(outline.opacity(part.color == nil ? 1 : 0), lineWidth: 1))
                        .frame(width: max(4, usable * CGFloat(Double(part.size) / max(total, 1))))
                }
            }
        }
        .frame(height: 10)
    }
}
