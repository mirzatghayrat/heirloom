import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// A folder with no folders worth a map: its files, as pictures when they are photos and
/// videos, as a list otherwise. Click picks one (the side column shows what can be done with
/// it); a double click opens it.
struct FilesView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let theme = model.theme
        Group {
            if let files = model.files {
                if let error = files.error, files.listing == nil {
                    message(LocalizedStringKey(error.title), error.detail)
                } else if files.listing == nil {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if files.items.isEmpty {
                    message("这里是空的", "")
                } else if Self.isMostlyMedia(files.items) {
                    grid(files)
                } else {
                    list(files)
                }
            }
        }
        .background(theme.line.color.opacity(0.035), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    static func isMostlyMedia(_ items: [BrowseItem]) -> Bool {
        let media = items.filter { !$0.isDir && FileKind.of($0.name).isMedia }.count
        return media * 2 >= items.count
    }

    private func message(_ title: LocalizedStringKey, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 15, weight: .medium))
            if !detail.isEmpty {
                Text(detail).font(.system(size: 12.5)).foregroundStyle(model.theme.secondaryText.color)
                    .multilineTextAlignment(.center).frame(maxWidth: 360)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Still pictures cannot draw a scroll view, so they get the contents without one.
    @ViewBuilder private func scrolling<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if model.interactive {
            ScrollView { content() }
        } else {
            content().frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func grid(_ files: FolderFiles) -> some View {
        scrolling {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 240), spacing: 14)], spacing: 16) {
                ForEach(files.items) { item in
                    FileTile(model: model, folder: files.path, item: item)
                }
            }
            .padding(18)
        }
    }

    private func list(_ files: FolderFiles) -> some View {
        let theme = model.theme
        return scrolling {
            LazyVStack(spacing: 0) {
                ForEach(files.items) { item in
                    let picked = model.selectedFile == item.name
                    HStack(spacing: 10) {
                        FileIcon(name: item.name, isDir: item.isDir, size: 20)
                        Text(item.name).font(.system(size: 13.5)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 10)
                        if let modified = item.modified {
                            Text(modified.formatted(date: .numeric, time: .omitted)).font(.system(size: 12))
                                .foregroundStyle(theme.secondaryText.color)
                        }
                        Text(Format.size(UInt64(max(0, item.bytes)))).font(.system(size: 13)).monospacedDigit()
                            .foregroundStyle(theme.secondaryText.color)
                            .frame(width: 76, alignment: .trailing)
                    }
                    .padding(.vertical, 8).padding(.horizontal, 12)
                    .background(theme.line.color.opacity(picked ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { model.lookInside(item.name) }
                    .onTapGesture { model.selectedFile = item.name }
                    .contextMenu { FileMenu(model: model, name: item.name) }
                }
            }
            .padding(14)
        }
    }
}

private struct FileMenu: View {
    let model: AppModel
    let name: String

    var body: some View {
        Button("打开") { model.openFile(name) }
        Button("在访达中显示") { model.revealFile(name) }
        Button("拷贝路径") { model.copyPath(name) }
    }
}

private struct FileTile: View {
    @ObservedObject var model: AppModel
    let folder: String
    let item: BrowseItem
    @State private var hovering = false

    var body: some View {
        TileFace(model: model, folder: folder, item: item, picked: model.selectedFile == item.name, hovering: hovering)
            .onHover { hovering = $0 }
            .onTapGesture(count: 2) { model.lookInside(item.name) }
            .onTapGesture { model.selectedFile = item.name }
            .contextMenu { FileMenu(model: model, name: item.name) }
    }
}

/// One photo or video: its picture when the share is mounted, else the Finder's icon.
struct TileFace: View {
    let model: AppModel
    let folder: String
    let item: BrowseItem
    let picked: Bool
    let hovering: Bool
    @State private var thumbnail: NSImage?

    /// Pictures already made, so a folder of thousands neither keeps them all nor makes them twice.
    private static let made: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 200_000_000
        return cache
    }()

    var body: some View {
        let theme = model.theme
        VStack(alignment: .leading, spacing: 7) {
            theme.line.color.opacity(item.isDir ? 0.05 : 0.08)
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay {
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().scaledToFill().transition(.opacity)
                    } else {
                        FileIcon(name: item.name, isDir: item.isDir, size: item.isDir ? 72 : 56)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if FileKind.of(item.name) == .video {
                        Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white).padding(6)
                            .background(.black.opacity(0.45), in: Circle()).padding(8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(theme.text.color.opacity(picked ? 0.85 : 0), lineWidth: 2))
                .scaleEffect(hovering ? 1.02 : 1)
            Text(verbatim: item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Text(Format.size(UInt64(max(0, item.bytes)))).font(.system(size: 11.5)).monospacedDigit()
                .foregroundStyle(theme.secondaryText.color)
        }
        .contentShape(Rectangle())
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovering)
        .task(id: folder + "/" + item.name) { await load() }
        .onDisappear { thumbnail = nil }
    }

    private func load() async {
        guard !item.isDir, let url = model.mountedURL(Paths.join(folder, item.name)) else { return }
        // The date tells a file from an earlier one of the same name.
        let key = "\(url.path)|\(item.modified?.timeIntervalSince1970 ?? 0)|\(item.bytes)" as NSString
        if let ready = Self.made.object(forKey: key) { thumbnail = ready; return }
        // Not for what is only being scrolled past.
        try? await Task.sleep(for: .milliseconds(90))
        guard !Task.isCancelled else { return }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 240, height: 180),
                                                   scale: 2, representationTypes: .thumbnail)
        let picture = await withTaskCancellationHandler {
            try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        } onCancel: { QLThumbnailGenerator.shared.cancel(request) }
        guard let picture, !Task.isCancelled else { return }
        let image = picture.nsImage
        Self.made.setObject(image, forKey: key, cost: picture.cgImage.bytesPerRow * picture.cgImage.height)
        withAnimation(.easeOut(duration: 0.2)) { thumbnail = image }
    }
}

enum FileKind: Equatable {
    case photo, video, other

    var isMedia: Bool { self != .other }

    static func of(_ name: String) -> FileKind {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return .other }
        if type.conforms(to: .image) { return .photo }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        return .other
    }
}
