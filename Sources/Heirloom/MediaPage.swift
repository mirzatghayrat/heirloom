import AVKit
import SwiftUI

/// 影音: what was begun, the family's own films, then everything that came from elsewhere.
struct MediaPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: MediaDesk

    var body: some View {
        VStack(spacing: 0) {
            MediaHeader(model: model, desk: desk)
                .padding(.horizontal, 28).padding(.top, 2).padding(.bottom, 16)
                .frame(maxWidth: 1600)
            GeometryReader { room in
                let width = max(200, min(room.size.width, 1600) - 56)
                ZStack(alignment: .top) {
                    content(width)
                        .opacity(desk.open == nil ? 1 : 0).allowsHitTesting(desk.open == nil).accessibilityHidden(desk.open != nil)
                    if let set = desk.open {
                        Scrolling(on: model.interactive) { SetWall(model: model, desk: desk, set: set, width: width) }
                            .id(set.id).transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .onAppear { desk.appear() }
        // The note says Heirloom tries again by itself: it does, every 20 seconds while the page
        // is shown, and at once when the app finds the Mac mini again.
        .task(id: desk.problem) {
            guard desk.problem != nil, !model.isDemo else { return }
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled, desk.problem != nil { desk.reload() }
        }
        .onChange(of: model.problem) { _, now in if now == nil, desk.problem != nil { desk.reload() } }
    }

    @ViewBuilder private func content(_ width: Double) -> some View {
        if !desk.sets.isEmpty {
            // Stays as it was under an open set, so that coming back is where one left.
            Scrolling(on: model.interactive) { shelves(width) }
        } else if !desk.ready, !model.isDemo {
            PageNote(theme: model.theme, title: String(localized: "影音还差一步"),
                     detail: String(localized: "Mac mini 上的服务要先更新，才能列出盘里的片子。更新好以后，这里会自己出现。")) {
                Button("再看看") { Task { await model.loadStatus(); desk.appear() } }.buttonStyle(PillButton(theme: model.theme, filled: true))
            }
        } else if let problem = desk.problem {
            PageNote(theme: model.theme, title: problem.title, detail: problem.detail) {
                Button("再试一次") { desk.reload() }.buttonStyle(PillButton(theme: model.theme, filled: true))
            }
        } else if desk.loading {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            PageNote(theme: model.theme, title: String(localized: "盘里还没有视频"),
                     detail: String(localized: "把视频拖进窗口，归好类以后就会出现在这里。")) { EmptyView() }
        }
    }

    private func shelves(_ width: Double) -> some View {
        let theme = model.theme, gap = 20.0
        let wide = max(2, Int((width + gap) / (262 + gap))), narrow = max(3, Int((width + gap) / (164 + gap)))
        let home = desk.sets(.home), films = desk.sets(.film), series = desk.sets(.show, .course), other = desk.sets(.other), begun = desk.begun
        let fold = home.count > wide * 2 && !desk.showsAllHome && desk.words.isEmpty
        return VStack(alignment: .leading, spacing: 34) {
            if !begun.isEmpty {
                Shelf(theme: theme, title: "接着看") {
                    Cells(columns: wide, gap: gap) {
                        ForEach(begun.prefix(wide), id: \.file.id) { set, file in
                            VideoCard(model: model, desk: desk, file: file, title: set.kind == .film ? set.name : "\(set.title) \(MediaRules.label(file, in: set.kind))",
                                      detail: left(file)) { desk.play(file, in: set) }
                        }
                    }
                }
            }
            if !home.isEmpty {
                Shelf(theme: theme, title: "自己拍的") {
                    Cells(columns: wide, gap: gap) {
                        ForEach(fold ? Array(home.prefix(wide * 2)) : home) { SetCard(model: model, desk: desk, set: $0) }
                    }
                } trailing: {
                    if home.count > wide * 2, desk.words.isEmpty {
                        Button(fold ? "全部 \(home.count) 组" : "收起") { withAnimation(.easeOut(duration: 0.22)) { desk.showsAllHome.toggle() } }
                            .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                    }
                }
            }
            if !films.isEmpty {
                Shelf(theme: theme, title: "电影") {
                    Cells(columns: narrow, gap: gap) { ForEach(films) { Poster(model: model, desk: desk, set: $0) } }
                }
            }
            if !series.isEmpty {
                Shelf(theme: theme, title: "剧集和课程") { Cells(columns: wide, gap: gap) { ForEach(series) { SetCard(model: model, desk: desk, set: $0) } } }
            }
            if !other.isEmpty {
                Shelf(theme: theme, title: "其他视频") { Cells(columns: wide, gap: gap) { ForEach(other) { SetCard(model: model, desk: desk, set: $0) } } }
            }
            if home.isEmpty, films.isEmpty, series.isEmpty, other.isEmpty {
                Text("没找到“\(desk.words)”").font(.system(size: 15)).foregroundStyle(theme.secondaryText.color)
                    .frame(maxWidth: .infinity).padding(.top, 120)
            }
        }
        .frame(width: width, alignment: .leading).padding(.top, 4).padding(.bottom, 40)
        .frame(maxWidth: .infinity)
    }

    private func left(_ file: MediaFile) -> String {
        guard let seen = desk.watched[file.id] else { return "" }
        return String(localized: "还剩 \(max(1, Int((seen[1] - seen[0]) / 60))) 分钟")
    }
}

/// Scrolls on the screen; a still picture shows the top of it.
private struct Scrolling<Content: View>: View {
    let on: Bool
    @ViewBuilder let content: Content
    var body: some View { if on { ScrollView { content } } else { content } }
}

/// Columns of one width, only what is in sight being made.
private struct Cells<Content: View>: View {
    let columns: Int
    let gap: Double
    @ViewBuilder let content: Content
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap, alignment: .top), count: columns), alignment: .leading, spacing: 24) { content }
    }
}

private struct Shelf<Content: View, Trailing: View>: View {
    let theme: Theme
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    @ViewBuilder let trailing: Trailing

    init(theme: Theme, title: LocalizedStringKey, @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        (self.theme, self.title, self.content, self.trailing) = (theme, title, content(), trailing())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                trailing
            }
            .frame(height: 26)
            content
        }
    }
}

private struct MediaHeader: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: MediaDesk
    @FocusState private var typing: Bool

    var body: some View {
        let theme = model.theme
        HStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: desk.open?.name ?? String(localized: "影音")).font(.system(size: 26, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(about).font(.system(size: 13.5)).foregroundStyle(theme.secondaryText.color).lineLimit(1)
            }
            Spacer(minLength: 12)
            if desk.open == nil, !desk.sets.isEmpty { field }
        }
        .frame(height: 44)
        .background {
            Button("") { typing = true }.keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true)
        }
        .onAppear { DispatchQueue.main.async { typing = false } }
    }

    private var about: String {
        if let set = desk.open { return String(localized: "\(set.files.count) 段，\(Format.size(UInt64(max(0, set.bytes))))") }
        guard !desk.sets.isEmpty else { return "" }
        func number(_ kind: MediaSet.Kind) -> Int { desk.sets.lazy.filter { $0.kind == kind }.count }
        let own = desk.sets.filter { $0.kind == .home }.reduce(0) { $0 + $1.files.count }
        let parts = [own > 0 ? String(localized: "自己拍的 \(Format.count(own)) 段") : "", number(.film) > 0 ? String(localized: "电影 \(number(.film)) 部") : "",
                     number(.show) > 0 ? String(localized: "剧 \(number(.show)) 部") : "", number(.course) > 0 ? String(localized: "课程 \(number(.course)) 门") : ""]
        return parts.filter { !$0.isEmpty }.joined(separator: Format.comma)
    }

    private var field: some View {
        let theme = model.theme
        let prompt = Text("找片子").foregroundStyle(theme.secondaryText.color)
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.secondaryText.color)
            if model.interactive {
                TextField("", text: $desk.words, prompt: prompt).textFieldStyle(.plain).focused($typing).accessibilityLabel(Text("找片子"))
            } else {
                Group { if desk.words.isEmpty { prompt } else { Text(desk.words) } }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if !desk.words.isEmpty {
                Button { desk.words = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(theme.secondaryText.color)
                        .frame(width: 28, height: 28).contentShape(Circle())
                }
                .buttonStyle(.plain).accessibilityLabel(Text("不找了")).help("不找了（Esc）")
            }
        }
        .font(.system(size: 14))
        .padding(.leading, 16).padding(.trailing, 6)
        .frame(width: 240, height: 40)
        .background(theme.background.lighter(theme.isDark ? 0.055 : 0.03).color, in: Capsule())
        .overlay(Capsule(style: .circular).strokeBorder(theme.line.color.opacity(typing ? 0.55 : 0.24)))
        .animation(.easeOut(duration: 0.15), value: typing)
        .contentShape(Capsule()).onTapGesture { typing = true }
    }
}

// MARK: Cards

/// A frame of the video; until there is one, a quiet colour of the theme.
private struct Frame: View {
    @ObservedObject var model: AppModel
    let file: MediaFile
    @State private var image: Image?

    init(model: AppModel, file: MediaFile) {
        (self.model, self.file) = (model, file)
        _image = State(initialValue: model.isDemo || !model.interactive ? ButlerArt.scene(DemoMedia.look(file)) : model.photos.pictures.ready(at: file.picturePath))
    }

    var body: some View {
        let theme = model.theme
        theme.background.lighter(theme.isDark ? 0.07 : -0.06).color
            .overlay { if let image { image.resizable().interpolation(.high).scaledToFill().transition(.opacity) } }
            .clipped()
            .task(id: file.id) {
                guard image == nil, let new = await model.photos.pictures.picture(at: file.picturePath), !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { image = new }
            }
    }
}

/// How much was watched, along the lower edge.
private struct Watched: View {
    let share: Double
    var body: some View {
        GeometryReader { room in
            ZStack(alignment: .leading) {
                Color.black.opacity(0.45)
                Color.white.opacity(0.92).frame(width: room.size.width * share)
            }
        }
        .frame(height: 3).clipShape(Capsule()).padding(.horizontal, 10).padding(.bottom, 9)
    }
}

/// A picture 16 wide and 9 high, with two lines under it.
private struct Card<Corner: View>: View {
    @ObservedObject var model: AppModel
    let file: MediaFile
    let share: Double?
    let title: String
    let detail: String
    let action: () -> Void
    @ViewBuilder let corner: Corner
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let theme = model.theme, shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { Frame(model: model, file: file).scaleEffect(hovering && !still ? 1.03 : 1) }
                    .overlay(alignment: .bottomTrailing) { if share == nil { corner } }
                    .overlay(alignment: .bottom) { if let share { Watched(share: share) } }
                    .clipShape(shape)
                Text(verbatim: title).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle).padding(.top, 9)
                Text(verbatim: detail).font(.system(size: 12.5)).foregroundStyle(theme.secondaryText.color).lineLimit(1).padding(.top, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressesIn())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.35), value: hovering)
        .contextMenu { FileChoices(model: model, file: file) }
        .help(title)
    }
}

private struct FileChoices: View {
    let model: AppModel
    let file: MediaFile
    var body: some View {
        Button("在访达中显示") { model.revealServerPath(file.path, select: true) }
        Button("用默认 App 打开") { model.openServerPath(file.path) }
    }
}

private struct Tag: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 3.5).background(.black.opacity(0.5), in: Capsule()).padding(8)
    }
}

private struct VideoCard: View {
    let model: AppModel
    let desk: MediaDesk
    let file: MediaFile
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Card(model: model, file: file, share: desk.share(file), title: title, detail: detail, action: action) {
            if let length = file.length { Tag(text: length) }
        }
    }
}

private struct SetCard: View {
    let model: AppModel
    let desk: MediaDesk
    let set: MediaSet

    var body: some View {
        let count = set.files.count, size = Format.size(UInt64(max(0, set.bytes)))
        let unit = switch set.kind {
        case .show: String(localized: "\(count) 集，\(size)")
        case .course: String(localized: "\(count) 课，\(size)")
        default: String(localized: "\(count) 段，\(size)")
        }
        Card(model: model, file: set.cover, share: nil, title: set.name, detail: unit, action: { desk.press(set) }) {
            if count == 1, let length = set.cover.length { Tag(text: length) }
        }
    }
}

/// A film: tall, with its name on it.
private struct Poster: View {
    @ObservedObject var model: AppModel
    let desk: MediaDesk
    let set: MediaSet
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let file = set.files[0], theme = model.theme, shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button { desk.press(set) } label: {
            Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                .overlay { Frame(model: model, file: file).scaleEffect(hovering && !still ? 1.03 : 1) }
                .overlay {
                    LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.35), .init(color: .black.opacity(0.35), location: 0.68),
                                           .init(color: .black.opacity(0.72), location: 1)], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: set.title).font(.system(size: 15.5, weight: .semibold)).lineLimit(3).multilineTextAlignment(.leading)
                        Text(verbatim: about(file)).font(.system(size: 12)).opacity(0.82).lineLimit(1)
                    }
                    .foregroundStyle(.white).padding(.horizontal, 12).padding(.bottom, desk.share(file) == nil ? 12 : 20)
                }
                .overlay(alignment: .bottom) { if let share = desk.share(file) { Watched(share: share) } }
                .clipShape(shape).contentShape(shape)
        }
        .buttonStyle(PressesIn())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.35), value: hovering)
        .contextMenu { FileChoices(model: model, file: file) }
        .help(set.files[0].name)
        .foregroundStyle(theme.text.color)
    }

    private func about(_ file: MediaFile) -> String {
        switch file.copy {
        case .waiting: String(localized: "排队转换")
        case .preparing(let share): share.map { String(localized: "正在转换 \(Format.percent($0))") } ?? String(localized: "正在转换")
        default:
            [set.year.map(String.init), file.seconds.map { String(localized: "\(Int(($0 / 60).rounded())) 分钟") }].compactMap { $0 }.joined(separator: Format.comma)
        }
    }
}

/// Every video of one set.
private struct SetWall: View {
    let model: AppModel
    let desk: MediaDesk
    let set: MediaSet
    let width: Double

    var body: some View {
        let gap = 18.0, columns = max(2, Int((width + gap) / (222 + gap)))
        Cells(columns: columns, gap: gap) {
            ForEach(model.interactive ? set.files : Array(set.files.prefix(columns * 5))) { file in
                VideoCard(model: model, desk: desk, file: file, title: MediaRules.label(file, in: set.kind), detail: detail(file)) { desk.play(file, in: set) }
            }
        }
        .frame(width: width, alignment: .leading).padding(.top, 4).padding(.bottom, 40).frame(maxWidth: .infinity)
    }

    private func detail(_ file: MediaFile) -> String {
        let size = Format.size(UInt64(max(0, file.bytes)))
        guard let height = file.height, let width = file.width, min(height, width) >= 2000 else { return size }
        return "4K，\(size)"
    }
}

// MARK: Playing

/// The film over the whole window.
struct FilmLayer: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: MediaDesk

    var body: some View {
        if let now = desk.playing {
            let theme = model.theme, file = now.file
            ZStack {
                theme.background.color.contentShape(Rectangle()).onTapGesture { desk.close() }
                Group {
                    if let trouble = now.trouble {
                        note(theme, String(localized: "现在放不了"), trouble)
                    } else if let player = now.player {
                        PlayerView(player: player).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).transition(.opacity)
                    } else if !file.plays {
                        preparing(theme, file)
                    } else if !model.interactive {
                        Frame(model: model, file: file).aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        LateSpinner()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 76).padding(.top, Metrics.barHeight + 4).padding(.bottom, 26)
                VStack { bar(theme, now); Spacer() }
                HStack {
                    PageArrow(theme: theme, symbol: "chevron.left", label: "上一个") { desk.step(-1) }.opacity(now.at > 0 ? 1 : 0)
                    Spacer()
                    PageArrow(theme: theme, symbol: "chevron.right", label: "下一个") { desk.step(1) }.opacity(now.at + 1 < now.files.count ? 1 : 0)
                }
                .padding(.horizontal, 18)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.985)))
            .accessibilityAddTraits(.isModal)
        }
    }

    private func bar(_ theme: Theme, _ now: MediaDesk.Playing) -> some View {
        let label = MediaRules.label(now.file, in: now.kind)
        return HStack(spacing: 10) {
            BackButton(model: model, parent: desk.open?.name ?? String(localized: "影音")) { desk.close() }
            Spacer(minLength: 12)
            Button("在访达中显示") { model.revealServerPath(now.file.path, select: true) }.fixedSize()
                .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
        }
        .padding(.leading, model.windowIsFullScreen ? 17 : 76).padding(.trailing, 18)
        .frame(height: Metrics.barHeight)
        .overlay {
            HStack(spacing: 8) {
                Text(verbatim: now.kind == .film ? now.title : "\(now.title)  \(label)").font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if now.files.count > 1 {
                    Text(verbatim: "\(now.at + 1) / \(now.files.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.secondaryText.color)
                }
            }
            .padding(.horizontal, 300)
        }
    }

    private func preparing(_ theme: Theme, _ file: MediaFile) -> some View {
        VStack(spacing: 14) {
            Text("Mac mini 正在转一份能放的").font(.system(size: 20, weight: .semibold))
            Text("\(file.ending.uppercased()) 这种格式这台 Mac 放不了。只用转一次，原片不动；关掉这一页也会接着转。")
                .font(.system(size: 13.5)).foregroundStyle(theme.secondaryText.color).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            switch file.copy {
            case .preparing(let share?):
                UsageBar(share: share, fill: theme.accent.color, outline: theme.line.color.opacity(0.32)).frame(width: 260).animation(.easeOut(duration: 0.4), value: share)
                Text(Format.percent(share)).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(theme.secondaryText.color)
            case .waiting:
                Text("前面还有片子在转，排着队").font(.system(size: 12.5)).foregroundStyle(theme.secondaryText.color)
            default: ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: 420)
    }

    private func note(_ theme: Theme, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 12) {
            Text(verbatim: title).font(.system(size: 20, weight: .semibold))
            Text(verbatim: detail).font(.system(size: 13.5)).foregroundStyle(theme.secondaryText.color)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 400)
    }
}
