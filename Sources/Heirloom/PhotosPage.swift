import AVKit
import SwiftUI

/// 照片: what happened on this day in other years, two years to go back to, and below them
/// every photo by day, newest first.
struct PhotosPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: PhotoDesk

    var body: some View {
        VStack(spacing: 0) {
            PhotosHeader(model: model, desk: desk)
                .padding(.horizontal, 28).padding(.top, 2).padding(.bottom, 16)
                .frame(maxWidth: 1600)
            GeometryReader { room in
                let width = max(200, min(room.size.width, 1600) - 56)
                content(width)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .onChange(of: width, initial: true) { desk.fit(width) }
            }
        }
        .onAppear { desk.appear() }
    }

    @ViewBuilder private func content(_ width: Double) -> some View {
        if desk.lines.isEmpty {
            if let problem = desk.problem {
                PageNote(theme: model.theme, title: problem.title, detail: problem.detail) {
                    Button("再试一次") { desk.retry() }.buttonStyle(PillButton(theme: model.theme, filled: true))
                    Button("在 Immich 里看") { model.openImmich() }.buttonStyle(PillButton(theme: model.theme, filled: false))
                }
            } else if desk.loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let words = desk.searched {
                PageNote(theme: model.theme, title: String(localized: "没找到“\(words)”"),
                         detail: String(localized: "换个说法试试，说照片里看得到的东西，比如：海边、生日蛋糕、雪山。")) {
                    Button("看全部照片") { desk.clearSearch() }.buttonStyle(PillButton(theme: model.theme, filled: false))
                }
            } else {
                PageNote(theme: model.theme, title: String(localized: "照片库里还没有照片"),
                         detail: String(localized: "手机上的 Immich 备份以后，照片会出现在这里。")) { EmptyView() }
            }
        } else if model.interactive {
            ScrollViewReader { reader in
                ScrollView { wall(width) }
                    .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.3) { desk.see($0) }
                    .onAppear { if let top = desk.top { reader.scrollTo(top, anchor: .top) } }
            }
                // Starting somewhere else in time starts at the top again.
                .id(desk.start)
                .transition(.opacity)
        } else {
            wall(width)
        }
    }

    private func wall(_ width: Double) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if desk.year == nil, desk.searched == nil, !desk.cards.isEmpty {
                PhotoCards(desk: desk, theme: model.theme, width: width).padding(.bottom, 12)
            }
            ForEach(desk.lines) { line in
                Group {
                    switch line {
                    case .days(let first, let last, let photos, let videos):
                        DayHeading(theme: model.theme, first: first, last: last, photos: photos, videos: videos)
                    case .row(let row):
                        PhotoRow(row: row, desk: desk, theme: model.theme)
                    }
                }
                .onAppear { if line.id == desk.trigger { desk.more() } }
            }
            if desk.problem != nil {
                HStack(spacing: 12) {
                    Text("后面的照片没读出来。").foregroundStyle(model.theme.secondaryText.color)
                    Button("再试一次") { desk.retry() }.buttonStyle(PillButton(theme: model.theme, filled: false, compact: true))
                }
                .font(.system(size: 13)).frame(maxWidth: .infinity).padding(.vertical, 20)
            } else if desk.hasMore {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 24)
                    .onAppear { desk.more() }
            }
        }
        .scrollTargetLayout()
        .frame(width: width, alignment: .leading)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity)
    }
}

// MARK: The top of the page

private struct PhotosHeader: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: PhotoDesk
    @FocusState private var typing: Bool

    var body: some View {
        let theme = model.theme
        HStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("照片").font(.system(size: 26, weight: .semibold))
                Text(about).font(.system(size: 13.5)).foregroundStyle(theme.secondaryText.color).lineLimit(1)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 12)
            if desk.searched == nil, desk.years.count > 1 { years }
            field
        }
        .frame(height: 44)
        .animation(.easeOut(duration: 0.2), value: desk.searched)
        .background {
            Button("") { typing = true }.keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true)
        }
        .onAppear { DispatchQueue.main.async { typing = false } }
        .onChange(of: desk.open == nil) { typing = false }
    }

    private var about: String {
        if let words = desk.searched { return desk.lines.isEmpty ? "" : String(localized: "找“\(words)”，最像的在最前面") }
        return desk.total > 0 ? String(localized: "\(Format.count(desk.total)) 张照片和视频，原片在硬盘的“照片”里") : ""
    }

    /// Which year the page starts at.
    private var years: some View {
        let theme = model.theme
        let label = HStack(spacing: 6) {
            Text(desk.year.map(Self.name) ?? String(localized: "最新的"))
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(theme.secondaryText.color)
        }
        .font(.system(size: 13.5, weight: .medium)).foregroundStyle(theme.text.color)
        .padding(.horizontal, 16).frame(height: 40)
        .background(theme.background.lighter(theme.isDark ? 0.055 : 0.03).color, in: Capsule())
        .contentShape(Capsule())
        return Group {
            if model.interactive {
                Menu {
                    Button("最新的") { desk.go(to: nil) }
                    Divider()
                    ForEach(desk.years, id: \.year) { year, count in
                        Button("\(Self.name(year))（\(Format.count(count)) 张）") { desk.go(to: year) }
                    }
                } label: { label }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("从哪一年看起").accessibilityLabel(Text("从哪一年看起"))
            } else { label }
        }
    }

    private static func name(_ year: Int) -> String {
        year == PhotoDay.unknownYear ? String(localized: "没有日期") : String(localized: "\(String(year)) 年")
    }

    private var field: some View {
        let theme = model.theme
        let prompt = Text("海边的日落、生日蛋糕、雪山").foregroundStyle(theme.secondaryText.color)
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.secondaryText.color)
            if model.interactive {
                TextField("", text: $desk.words, prompt: prompt).textFieldStyle(.plain).focused($typing)
                    .onSubmit { desk.search() }
                    .accessibilityLabel(Text("找照片"))
            } else {
                Group { if let words = desk.searched { Text(words) } else { prompt } }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if !desk.words.isEmpty || desk.searched != nil {
                Button { desk.clearSearch() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(theme.secondaryText.color)
                        .frame(width: 28, height: 28).contentShape(Circle())
                }
                .buttonStyle(.plain).accessibilityLabel(Text("不找了")).help("不找了（Esc）")
                .transition(.opacity)
            }
        }
        .font(.system(size: 14))
        .padding(.leading, 16).padding(.trailing, 6)
        .frame(height: 40).frame(minWidth: 180, idealWidth: 320, maxWidth: 320)
        .background(theme.background.lighter(theme.isDark ? 0.055 : 0.03).color, in: Capsule())
        .overlay(Capsule(style: .circular).strokeBorder(theme.line.color.opacity(typing ? 0.55 : 0.24)))
        .animation(.easeOut(duration: 0.15), value: typing)
        .contentShape(Capsule()).onTapGesture { typing = true }
    }
}

/// What only Immich can do, and where the files are.
struct PhotosMore: View {
    @ObservedObject var model: AppModel
    @State private var hovering = false

    var body: some View {
        let theme = model.theme
        let dots = Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium))
            .foregroundStyle(hovering ? theme.text.color : theme.secondaryText.color)
            .frame(width: 26, height: 26).contentShape(Rectangle())
        if model.interactive {
            Menu {
                if !model.isDemo { Button("在 Immich 里看（人物、相册、分享）") { model.openImmich() } }
                Button("看存放文件夹") { model.photosAsFolders = true }
                Button("重新读一遍") { model.photos.reload() }
            } label: { dots }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .onHover { hovering = $0 }
                .help("更多").accessibilityLabel(Text("更多"))
        } else { dots }
    }
}

/// Up to three pictures to go back to: one large, two beside it.
private struct PhotoCards: View {
    @ObservedObject var desk: PhotoDesk
    let theme: Theme
    let width: Double

    var body: some View {
        let height = min(max(width * 0.27, 230), 400), gap = 14.0
        let side = desk.cards.count > 1 ? (width - gap) / 3 : 0
        HStack(spacing: gap) {
            PhotoCardView(card: desk.cards[0], desk: desk, theme: theme, large: true)
                .frame(width: side > 0 ? width - gap - side : width, height: height)
            if side > 0 {
                VStack(spacing: gap) {
                    ForEach(desk.cards.dropFirst().prefix(2)) { card in
                        PhotoCardView(card: card, desk: desk, theme: theme, large: false).frame(width: side).frame(maxHeight: .infinity)
                    }
                }
                .frame(height: height)
            }
        }
    }
}

private struct PhotoCardView: View {
    let card: PhotoCard
    let desk: PhotoDesk
    let theme: Theme
    let large: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { place in
            Button { desk.press(card, from: place.frame(in: .global)) } label: {
                Picture(photo: card.cover, size: .large, early: .small, pictures: desk.pictures, theme: theme)
                    .scaleEffect(hovering && !still ? 1.03 : 1)
                    .overlay(alignment: .bottom) {
                        // Only as dark as white letters need.
                        LinearGradient(stops: [.init(color: .black.opacity(0), location: 0), .init(color: .black.opacity(0.08), location: 0.25),
                                               .init(color: .black.opacity(0.3), location: 0.55), .init(color: .black.opacity(0.6), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: place.size.height * 0.8)
                    }
                    .overlay(alignment: .bottomLeading) { words.padding(large ? 26 : 18) }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(PressesIn())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.45), value: hovering)
        }
        .accessibilityElement(children: .combine)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: large ? 6 : 4) {
            switch card.kind {
            case .today(let years):
                Text("历年今天").font(.system(size: large ? 34 : 20, weight: .semibold))
                let today = Format.days(.today, .today)
                Text(years == 1 ? "\(today)，\(String(card.cover.day.year)) 年的今天" : "\(today)，跨了 \(years) 年")
                    .font(.system(size: large ? 15 : 13.5))
            case .year(let year, let count):
                Text("\(String(year)) 这一年").font(.system(size: large ? 34 : 20, weight: .semibold))
                Text("\(Format.count(count)) 张").font(.system(size: large ? 15 : 13.5))
            }
        }
        .foregroundStyle(.white)
    }
}

struct PressesIn: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

// MARK: The photos

private struct DayHeading: View {
    let theme: Theme
    let first: PhotoDay
    let last: PhotoDay
    let photos: Int
    let videos: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Format.days(first, last)).font(.system(size: 15.5, weight: .semibold))
            Group {
                if videos == 0 { Text("\(photos) 张") } else if photos == 0 { Text("\(videos) 段视频") } else { Text("\(photos) 张，\(videos) 段视频") }
            }
            .font(.system(size: 13)).foregroundStyle(theme.secondaryText.color)
        }
        .padding(.top, 16).padding(.bottom, 10)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

private struct PhotoRow: View {
    let row: PhotoWall.Row
    let desk: PhotoDesk
    let theme: Theme

    var body: some View {
        HStack(spacing: PhotoWall.gap) {
            ForEach(row.cells) { cell in
                PhotoCell(photo: cell.photo, desk: desk, theme: theme).frame(width: cell.width, height: row.height)
            }
        }
        .padding(.bottom, PhotoWall.gap)
    }
}

private struct PhotoCell: View {
    let photo: LibraryPhoto
    let desk: PhotoDesk
    let theme: Theme
    @State private var hovering = false

    var body: some View {
        GeometryReader { place in
            Button { desk.show(photo, from: place.frame(in: .global)) } label: {
                Picture(photo: photo, size: .small, early: nil, pictures: desk.pictures, theme: theme)
                    .overlay(alignment: .bottomTrailing) { if photo.isVideo { VideoMark(length: photo.length) } }
                    .overlay { Color.white.opacity(hovering ? 0.1 : 0) }
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressesIn())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .accessibilityLabel(photo.isVideo ? Text("\(Format.days(photo.day, photo.day))的视频") : Text("\(Format.days(photo.day, photo.day))的照片"))
        }
    }
}

private struct VideoMark: View {
    let length: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "play.fill").font(.system(size: 8))
            if let length { Text(length).font(.system(size: 11, weight: .medium)).monospacedDigit() }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7).padding(.vertical, 3.5)
        .background(.black.opacity(0.5), in: Capsule())
        .padding(7)
    }
}

/// One picture filling the room it is given; a quiet patch of colour until it is there.
struct Picture: View {
    let photo: LibraryPhoto
    let size: LibraryPhoto.Size
    /// A smaller one that may be at hand already, to look at meanwhile.
    let early: LibraryPhoto.Size?
    let pictures: PictureStore
    let theme: Theme
    @State private var image: Image?

    init(photo: LibraryPhoto, size: LibraryPhoto.Size, early: LibraryPhoto.Size?, pictures: PictureStore, theme: Theme) {
        (self.photo, self.size, self.early, self.pictures, self.theme) = (photo, size, early, pictures, theme)
        _image = State(initialValue: pictures.ready(photo, size) ?? early.flatMap { pictures.ready(photo, $0) })
    }

    var body: some View {
        theme.background.lighter(theme.isDark ? 0.06 : -0.06).color
            .overlay {
                if let image {
                    image.resizable().interpolation(.high).scaledToFill().transition(.opacity)
                }
            }
            .clipped()
            .task(id: photo.id) {
                if pictures.ready(photo, size) != nil { return }
                if let early, image == nil, let first = await pictures.picture(photo, early), !Task.isCancelled {
                    withAnimation(.easeOut(duration: 0.2)) { image = first }
                }
                guard let full = await pictures.picture(photo, size), !Task.isCancelled else { return }
                if image == nil { withAnimation(.easeOut(duration: 0.25)) { image = full } } else { image = full }
            }
    }
}

struct PageNote<Buttons: View>: View {
    let theme: Theme
    let title: String
    let detail: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 22, weight: .semibold))
            Text(detail).font(.system(size: 14)).foregroundStyle(theme.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) { buttons }.padding(.top, 6)
        }
        .frame(width: 420, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: One photo

/// The open photo over the whole window.
struct OpenPhotoLayer: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: PhotoDesk

    var body: some View {
        if let open = desk.open { PhotoViewer(model: model, desk: desk, open: open) }
    }
}

/// One photo as large as the window allows. It grows out of where it was pressed and goes
/// back there; the arrows, on screen or on the keyboard, page through the others.
private struct PhotoViewer: View {
    @ObservedObject var model: AppModel
    let desk: PhotoDesk
    let open: OpenPhoto
    @State private var grown = false
    @State private var player: AVPlayer?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let theme = model.theme, photo = open.photo, big = grown || !model.interactive
        GeometryReader { room in
            let whole = room.frame(in: .global)
            let place = big ? fitted(photo, in: room.size) : start(photo, in: room.size, whole.origin)
            ZStack {
                theme.background.color.opacity(big ? 1 : 0)
                    .contentShape(Rectangle()).onTapGesture { desk.close() }
                Picture(photo: photo, size: .large, early: .small, pictures: desk.pictures, theme: theme)
                    .overlay { if let player, big { PlayerView(player: player).transition(.opacity) } }
                    .clipShape(RoundedRectangle(cornerRadius: big ? 10 : 7, style: .continuous))
                    .frame(width: place.width, height: place.height)
                    .id(photo.id)
                    .transition(.opacity)
                    .position(x: place.midX, y: place.midY)
                    .opacity(big || (open.from != nil && !still) ? 1 : 0)
                    .accessibilityLabel(Text(caption(photo)))
                controls(photo).opacity(big ? 1 : 0)
            }
        }
        .onAppear { withAnimation(move) { grown = true } }
        .onChange(of: open.closing) { _, closing in
            guard closing else { return }
            player = nil
            open.player.stop()
            withAnimation(move) { grown = false } completion: { desk.open = nil }
        }
        .task(id: photo.id) {
            player = nil
            guard model.interactive else { return }
            if photo.isVideo {
                // Not while it is still growing.
                try? await Task.sleep(for: .milliseconds(open.from == nil ? 120 : 380))
                guard !Task.isCancelled, !open.closing else { return }
                let ready = open.player.play(photo, model.isDemo ? nil : model.client)
                withAnimation(.easeOut(duration: 0.2)) { player = ready }
            } else {
                open.player.stop()
                for near in [open.at + 1, open.at - 1] where open.photos.indices.contains(near) && !Task.isCancelled {
                    _ = await desk.pictures.picture(open.photos[near], .large)
                }
            }
        }
        .onDisappear { open.player.stop() }
        .accessibilityAddTraits(.isModal)
    }

    private var move: Animation { still ? .easeOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.88) }

    private func fitted(_ photo: LibraryPhoto, in size: CGSize) -> CGRect {
        let room = CGRect(x: 76, y: Metrics.barHeight + 4, width: max(size.width - 152, 80), height: max(size.height - Metrics.barHeight - 30, 80))
        let width = min(room.width, room.height * photo.ratio), height = width / photo.ratio
        return CGRect(x: room.midX - width / 2, y: room.midY - height / 2, width: width, height: height)
    }

    /// Where it was pressed; without that, a little smaller than it will be.
    private func start(_ photo: LibraryPhoto, in size: CGSize, _ origin: CGPoint) -> CGRect {
        let full = fitted(photo, in: size)
        guard let from = open.from, !still else { return still ? full : full.insetBy(dx: full.width * 0.03, dy: full.height * 0.03) }
        return from.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    private func caption(_ photo: LibraryPhoto) -> String {
        [Format.days(photo.day, photo.day), photo.day.year == PhotoDay.unknownYear ? "" : photo.time, photo.place ?? ""].filter { !$0.isEmpty }.joined(separator: "  ")
    }

    private func controls(_ photo: LibraryPhoto) -> some View {
        let theme = model.theme
        return ZStack {
            VStack {
                HStack(spacing: 12) {
                    BackButton(model: model, parent: String(localized: "照片")) { desk.close() }
                    Spacer()
                    if !model.isDemo, model.interactive {
                        Button("在 Immich 里打开") { model.openImmich(at: photo) }
                            .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                            .help("下载、分享、改日期都在 Immich 里")
                    }
                }
                .padding(.leading, 76).padding(.trailing, 18)
                .frame(height: Metrics.barHeight)
                .overlay { Text(caption(photo)).font(.system(size: 13.5, weight: .medium)).monospacedDigit() }
                Spacer()
            }
            HStack {
                PageArrow(theme: theme, symbol: "chevron.left", label: "上一张") { desk.step(-1) }.opacity(open.at > 0 ? 1 : 0)
                Spacer()
                PageArrow(theme: theme, symbol: "chevron.right", label: "下一张") { desk.step(1) }.opacity(open.at + 1 < open.photos.count ? 1 : 0)
            }
            .padding(.horizontal, 18)
        }
    }
}

struct PageArrow: View {
    let theme: Theme
    let symbol: String
    let label: LocalizedStringKey
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(hovering ? theme.text.color : theme.secondaryText.color)
                .frame(width: 42, height: 42)
                .background(theme.line.color.opacity(hovering ? 0.14 : 0.07), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressesIn())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityLabel(Text(label)).help(Text(label))
    }
}
