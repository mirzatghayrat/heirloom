import MapLayout
import SwiftUI

/// The butler's page: the home map come alive. The light pebble is the butler and does the
/// talking; the cells around it are the places, with everything it put there. Pressing is
/// enough for all of it, and the only field is the one for talking to it.
struct ButlerView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: ButlerDesk
    let stage: ButlerStage
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 18) {
            GeometryReader { geometry in
                ButlerMapView(model: model, desk: desk, stage: stage, map: ButlerMap(stage, size: geometry.size),
                              still: still || !model.interactive)
            }
            SayBar(model: model, desk: desk)
        }
        .padding(.horizontal, 22).padding(.bottom, 22)
        .background { Color.clear.contentShape(Rectangle()).onTapGesture { desk.pressAside() } }
        .sheet(isPresented: model.interactive ? $desk.settingsOpen : .constant(false)) {
            ButlerSettingsView(model: model, desk: desk)
        }
    }
}

/// Runs the page's movements: at full speed while something is on its way, calmly while the
/// butler only breathes, and not at all while nobody is looking.
@MainActor
final class ButlerClock: ObservableObject {
    let motion: ButlerMotion
    @Published private(set) var moving = false
    /// What the arrow keys stand on.
    @Published private(set) var choice: String?
    private var hover: String?
    private var press: String?

    init(motion: ButlerMotion) { self.motion = motion }

    func wake() {
        if !moving { moving = true }
    }

    /// Called from drawing, so the change waits until that is over.
    func rested() {
        DispatchQueue.main.async { [self] in if moving { moving = false } }
    }

    func hover(_ id: String?) {
        hover = id
        if id != nil, choice != nil { choice = nil }
        touch()
    }

    func press(_ id: String?) {
        guard press != id else { return }
        press = id
        touch()
    }

    func choose(_ id: String?) {
        guard choice != id else { return }
        choice = id
        touch()
    }

    private func touch() {
        motion.touch(hover: choice ?? hover, press: press)
        wake()
    }
}

private struct ButlerMapView: View {
    @ObservedObject var model: AppModel
    let desk: ButlerDesk
    let stage: ButlerStage
    let map: ButlerMap
    let still: Bool
    @State private var speechHeight: CGFloat = 120
    /// What the pointer is over, and what it went down on.
    @State private var over: ButlerMap.Hit = .nothing
    @State private var down: Press?
    @GestureState private var touching = false

    private struct Press {
        let hit: ButlerMap.Hit
        let stage: ButlerStage
    }

    /// Everything that gives the motion a new goal.
    private struct Goal: Equatable {
        let stage: ButlerStage
        let map: ButlerMap
        let speechHeight: CGFloat
        let still: Bool
    }

    var body: some View {
        let theme = model.theme, pace = desk.motion.pace(to: stage)
        ZStack(alignment: .topLeading) {
            ButlerCanvas(clock: desk.clock, theme: theme, live: model.interactive, still: still, floats: !stage.ring.isEmpty, asleep: model.showsFolder,
                         snapshot: model.interactive ? nil : { desk.motion.still = false; arrange(Goal(stage: stage, map: map, speechHeight: speechHeight, still: true), animated: false) })
                .allowsHitTesting(false)
            // These say what can be pressed and take the keyboard's and VoiceOver's presses.
            // The pointer is asked about the shapes instead, see `hit`.
            Group {
                ForEach(stage.cells) { cell in
                    if let outline = map.outlines[cell.id] { cellButton(cell, outline) }
                }
                if stage.shape == .close, let cell = stage.cells.first {
                    ForEach(cell.piles, id: \.id) { pile in
                        if let area = map.batches[pile.id], let caption = map.captions[pile.id] { batchButton(pile, area, caption) }
                    }
                }
                ForEach(Array(zip(stage.ring, map.ring)), id: \.0.id) { file, point in ringButton(file, point) }
            }
            .allowsHitTesting(false)
            ButlerWords(desk: desk, theme: theme, stage: stage, radius: map.butler.size, height: $speechHeight)
                .position(map.butler.center)
        }
        // By the stage, not the map: a window being resized moves words and shapes at once.
        .animation(still ? nil : .spring(pace), value: stage)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { touch in
                let press = down ?? Press(hit: map.hit(touch.startLocation, in: stage), stage: stage)
                if down == nil { down = press }
                desk.clock.press(press.stage == stage && map.hit(touch.location, in: stage) == press.hit ? thing(press.hit) : nil)
            }
            .onEnded { touch in
                // Like any button: let go beside it, and nothing happens. The same when the page
                // went on to something else meanwhile, such as the next question.
                guard let press = down, press.stage == stage, map.hit(touch.location, in: stage) == press.hit else { return }
                switch press.hit {
                case .thing(let id): if pressable { desk.press(id) }
                case .butler: desk.pressButler()
                case .nothing: desk.pressAside()
                case .edge: break
                }
            })
        // Also after a press that was cut off and never ended.
        .onChange(of: touching) { if !touching { down = nil; desk.clock.press(nil) } }
        .onContinuousHover { phase in
            var now = ButlerMap.Hit.nothing
            switch phase {
            case .active(let point): desk.motion.look(at: point); now = map.hit(point, in: stage)
            case .ended: desk.motion.look(at: nil)
            }
            if now != over { over = now; desk.clock.hover(thing(now)) } else { desk.clock.wake() }
        }
        .onChange(of: stage) { if over != .nothing { over = .nothing; desk.clock.hover(nil) } }
        .help(Text(verbatim: tip))
        .onChange(of: Goal(stage: stage, map: map, speechHeight: speechHeight, still: still), initial: true) { old, new in
            // While the window is being resized everything keeps to its place.
            arrange(new, animated: old.map.size == new.map.size)
        }
        .task(id: stage.cells.flatMap(\.piles).flatMap(\.previews)) { await loadPhotos() }
        .accessibilityElement(children: .contain)
    }

    /// An answer was given already and is on its way.
    private var pressable: Bool { stage.held.allSatisfy { $0.to == nil } }

    private func thing(_ hit: ButlerMap.Hit) -> String? {
        if pressable, case .thing(let id) = hit { id } else { nil }
    }

    private var tip: String {
        switch over {
        case .thing(let id): id.after("found:") ?? ""
        case .butler where stage.speech.title.contains("…") && !stage.thinking: stage.speech.title
        default: ""
        }
    }

    private func arrange(_ goal: Goal, animated: Bool) {
        let motion = desk.motion
        if model.interactive { motion.still = goal.still }
        motion.landed = { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted) }
        motion.show(goal.stage, goal.map, speechHeight: goal.speechHeight, animated: animated)
        if model.interactive { desk.clock.wake() }
    }

    /// Photos from the Mac mini replace their drawings, a few at a time.
    private func loadPhotos() async {
        let paths = stage.cells.flatMap(\.piles).flatMap { $0.previews.prefix($0.count) }.filter { !desk.motion.has($0) }
        await withTaskGroup(of: (String, CGImage?).self) { group in
            var rest = paths.prefix(ButlerStage.drawn).makeIterator()
            func more() {
                guard !Task.isCancelled, let path = rest.next() else { return }
                group.addTask { (path, await Self.small(desk.preview(path))) }
            }
            for _ in 0..<6 { more() }
            for await (path, image) in group {
                if let image { desk.motion.add(image, for: path); desk.clock.wake() }
                more()
            }
        }
    }

    /// Cut down to what is drawn, so that hundreds of them stay light.
    nonisolated private static func small(_ image: sending NSImage?) async -> CGImage? {
        guard let full = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(1, 180 / CGFloat(max(full.width, full.height, 1)))
        let width = max(1, Int(CGFloat(full.width) * scale)), height = max(1, Int(CGFloat(full.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(full, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    // MARK: What can be pressed

    private func cellButton(_ cell: ButlerStage.Cell, _ outline: MapLayout.Polygon) -> some View {
        let shape = ButlerOutline(points: outline, corner: map.sites[cell.id]?.round == true ? 400 : 34)
        let pressable = stage.shape != .close && pressable
        let way = map.way(cell.id), far = ButlerMotion.drift, aside = stage.seeking ? ButlerMotion.aside * far : 0
        let ink = model.theme.ink(on: model.theme.fill(cell.tone)).color
        func away(_ length: CGFloat) -> AnyTransition { .offset(x: way.dx * length, y: way.dy * length) }
        return Button { desk.press(cell.id) } label: {
            ZStack(alignment: .topLeading) {
                Color.clear
                VStack(spacing: 2) {
                    Text(verbatim: cell.title).font(.system(size: 15.5, weight: .semibold))
                    if !cell.detail.isEmpty {
                        Text(verbatim: cell.detail).font(.system(size: 12.5)).monospacedDigit().opacity(0.82)
                            .contentTransition(.numericText())
                    }
                }
                .lineLimit(1).foregroundStyle(ink)
                .frame(maxWidth: 260).fixedSize()
                .position(map.labels[cell.id] ?? .zero)
                if let more = map.more[cell.id] { MoreTile(more: more, ink: ink).position(more.spot.point) }
            }
        }
        .buttonStyle(ButlerPress(shape: shape))
        .accessibilityLabel(Text(verbatim: cell.spoken))
        .accessibilityRemoveTraits(pressable ? [] : .isButton)
        .opacity(stage.seeking ? 1 - ButlerMotion.pale : 1)
        .offset(x: way.dx * aside, y: way.dy * aside)
        // Out of the way of what was found and back again, together with its cell.
        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.4)).combined(with: away(desk.motion.returns(to: stage) ? far : 0)),
                                removal: .opacity.animation(.easeOut(duration: stage.seeking ? 0.35 : 0.2)).combined(with: away(stage.seeking ? far - aside : 0))))
    }

    private func batchButton(_ pile: ButlerStage.Pile, _ area: CGRect, _ caption: CGPoint) -> some View {
        Button { desk.press(pile.id) } label: {
            ZStack(alignment: .topLeading) {
                Color.clear
                VStack(spacing: 2) {
                    Text(verbatim: pile.title).font(.system(size: 13, weight: .semibold))
                    Text(verbatim: pile.detail).font(.system(size: 12)).opacity(0.8)
                }
                .lineLimit(1).truncationMode(.middle).frame(width: area.width - 8)
                .foregroundStyle(.white).opacity(pile.dim ? 0.6 : 1)
                .position(x: caption.x - area.minX, y: caption.y - area.minY)
                if let more = map.more[pile.id] {
                    MoreTile(more: more, ink: .white).opacity(pile.dim ? 0.45 : 1)
                        .position(x: more.spot.point.x - area.minX, y: more.spot.point.y - area.minY)
                }
            }
        }
        .buttonStyle(ButlerPress(shape: RoundedRectangle(cornerRadius: 14, style: .continuous),
                                 glow: model.theme.text.color, lit: over == .thing(pile.id)))
        .frame(width: area.width, height: area.height).position(x: area.midX, y: area.midY)
        .accessibilityLabel(Text(verbatim: pile.title + Format.comma + pile.detail))
        .accessibilityAddTraits(pile.dim ? [] : .isSelected)
        .transition(.opacity.animation(.easeOut(duration: 0.2)))
    }

    private func ringButton(_ file: ButlerDesk.Found, _ point: CGPoint) -> some View {
        let id = "found:" + file.path, area = ButlerMap.area(of: point)
        return Button { desk.press(id) } label: {
            // The drawing floats with its name; see ButlerMotion.drawFound.
            Color.clear
        }
        .buttonStyle(ButlerPress(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .frame(width: area.width, height: area.height).position(x: area.midX, y: area.midY)
        .accessibilityLabel(Text(verbatim: file.label)).accessibilityHint(Text("打开"))
    }
}

/// The last tile of a grid: how many more there are than fit.
private struct MoreTile: View {
    let more: ButlerMap.More
    let ink: Color

    var body: some View {
        let size = CGSize(width: more.slot.width * more.spot.scale, height: more.slot.height * more.spot.scale)
        Text(verbatim: "+" + Format.count(more.count))
            .font(.system(size: min(17, max(11, size.height * 0.4)), weight: .semibold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 2).foregroundStyle(ink.opacity(0.92))
            .frame(width: size.width, height: size.height)
            .background(ink.opacity(0.16), in: RoundedRectangle(cornerRadius: 4 * more.spot.scale, style: .continuous))
    }
}

/// Where a button is, for the keyboard and VoiceOver. The shape under it is drawn elsewhere.
private struct ButlerPress<Outline: Shape>: ButtonStyle {
    let shape: Outline
    var glow: Color?
    var lit = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background { if let glow { shape.fill(glow.opacity(configuration.isPressed ? 0.1 : lit ? 0.06 : 0)).animation(.easeOut(duration: 0.15), value: lit) } }
            .contentShape(.interaction, shape).contentShape(.focusEffect, shape).contentShape(.accessibility, shape)
    }
}

struct ButlerOutline: Shape {
    let points: MapLayout.Polygon
    let corner: CGFloat
    nonisolated func path(in rect: CGRect) -> Path { ButlerMotion.path(points, corner: corner) }
}

struct ButlerCanvas: View {
    @ObservedObject var clock: ButlerClock
    let theme: Theme
    let live: Bool
    let still: Bool
    var floats = false
    /// Something else covers the page.
    var asleep = false
    /// Sets the scene for a still picture, where nothing else would.
    let snapshot: (() -> Void)?
    /// For still pictures of a movement: seconds since it began.
    static var moment: Double?
    @Environment(\.appearsActive) private var active

    var body: some View {
        if live {
            TimelineView(.animation(minimumInterval: clock.moving ? nil : floats ? 1.0 / 60 : 1.0 / 30, paused: asleep || (!clock.moving && (still || !active)))) { timeline in
                Canvas { context, _ in
                    if !clock.motion.advance(to: timeline.date), clock.moving { clock.rested() }
                    clock.motion.draw(in: context, theme: theme)
                }
            }
            .accessibilityHidden(true)
        } else {
            Canvas { context, _ in
                if let moment = Self.moment {
                    for _ in 0..<Int(moment * 120) { _ = clock.motion.step(1.0 / 120) }
                } else {
                    snapshot?()
                }
                clock.motion.draw(in: context, theme: theme)
            }
        }
    }
}

// MARK: - What the butler says

struct ButlerWords: View {
    let desk: ButlerDesk
    let theme: Theme
    let stage: ButlerStage
    let radius: CGFloat
    @Binding var height: CGFloat

    var body: some View {
        let ink = theme.ink(on: theme.butler)
        let width = radius * ButlerMap.wide * 1.62
        let title = ButlerWords.title(stage.speech.title, width: width, size: min(27, max(18, radius * 0.112)))
        VStack(spacing: 0) {
            Color.clear.frame(width: 1, height: ButlerMotion.room(for: stage))
            Text(verbatim: title.text).font(.system(size: title.size, weight: .semibold)).lineSpacing(2)
                .lineLimit(title.lines).truncationMode(.middle).minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            if !stage.speech.detail.isEmpty {
                let detail = ButlerWords.title(stage.speech.detail, width: width * 0.94, size: radius < 170 ? 12.5 : 14)
                Text(verbatim: detail.text).font(.system(size: detail.size)).lineSpacing(3).lineLimit(3)
                    .foregroundStyle(ink.color.opacity(0.82)).padding(.top, 7)
            }
            if !stage.speech.actions.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(stage.speech.actions.enumerated()), id: \.offset) { _, action in
                        QuietLink(title: action.title, ink: ink) { desk.act(action) }
                    }
                }
                .padding(.top, 5)
            }
        }
        .multilineTextAlignment(.center)
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(ink.color)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .id(stage.speech.key)
        // One sentence dissolves into the next.
        .transition(.blurReplace.animation(.smooth(duration: 0.42)))
    }

    /// A line broken where it reads best: in one line if it fits, else in two of about the same
    /// length, after a comma or a space. Text has no balance of its own.
    nonisolated static func title(_ text: String, width: CGFloat, size: CGFloat) -> (text: String, size: CGFloat, lines: Int) {
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        func measure(_ part: some StringProtocol) -> CGFloat { (String(part) as NSString).size(withAttributes: [.font: font]).width }
        if measure(text) <= width { return (text, size, 1) }
        var best: (String, CGFloat)?
        // A comma reads better than a space, which may sit between a number and its unit.
        for marks in ["，。、；：？！,;:?", " "] where best == nil {
            for index in text.indices where marks.contains(text[index]) {
                let next = text.index(after: index)
                guard next < text.endIndex else { break }
                let widest = max(measure(text[..<next]), measure(text[next...]))
                if widest <= width, widest < best?.1 ?? .infinity {
                    best = (text[..<next].trimmingCharacters(in: .whitespaces) + "\n" + text[next...].trimmingCharacters(in: .whitespaces), widest)
                }
            }
        }
        if let best { return (best.0, size, 2) }
        // A long sentence: smaller, as a few lines.
        return (text, size > 16 ? max(15, size * 0.74) : size, 4)
    }
}

private struct QuietLink: View {
    let title: String
    let ink: OKColor
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: title).font(.system(size: 13.5, weight: .medium))
                .underline(true, color: ink.color.opacity(over ? 0.9 : 0.32))
                .padding(.horizontal, 10).padding(.vertical, 8).contentShape(Capsule())
        }
        .buttonStyle(Fading())
        .foregroundStyle(ink.color.opacity(over ? 1 : 0.8))
        .pointerStyle(.link)
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.12), value: over)
    }

    private struct Fading: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(configuration.isPressed ? 0.55 : 1).scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

// MARK: - Talking to it

private struct SayBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: ButlerDesk
    @FocusState private var typing: Bool

    var body: some View {
        let theme = model.theme
        let ready = !desk.words.trimmingCharacters(in: .whitespaces).isEmpty
        let prompt = Text("跟管家说一句，比如：找发票").foregroundStyle(theme.secondaryText.color)
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Group {
                    if model.interactive {
                        TextField("", text: $desk.words, prompt: prompt).textFieldStyle(.plain).focused($typing)
                            .onSubmit { desk.say() }
                            .accessibilityLabel(Text("跟管家说一句"))
                    } else {
                        prompt.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.system(size: 14.5))
                Button { desk.say() } label: {
                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).frame(width: 36, height: 36)
                        .foregroundStyle(theme.ink(on: theme.butler).color).background(theme.butler.color, in: Circle()).contentShape(Circle())
                }
                .buttonStyle(.plain).accessibilityLabel(Text("说"))
                .scaleEffect(ready ? 1 : 0.5).opacity(ready ? 1 : 0).allowsHitTesting(ready).accessibilityHidden(!ready)
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: ready)
            }
            .padding(.leading, 20).padding(.trailing, 6).frame(height: 48).frame(maxWidth: 520)
            .background(theme.background.lighter(theme.isDark ? 0.055 : 0.03).color, in: Capsule())
            .overlay(Capsule(style: .circular).strokeBorder(theme.line.color.opacity(typing ? 0.55 : 0.24)))
            .animation(.easeOut(duration: 0.15), value: typing)
            .contentShape(Capsule()).onTapGesture { typing = true }
            more
        }
        .background {
            // ⌘F goes to the field, as it does everywhere.
            Button("") { typing = true }.keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true)
        }
        .onAppear { DispatchQueue.main.async { typing = false } }
    }

    /// The lists behind the page, for when the user wants to do it themselves.
    private var more: some View {
        let theme = model.theme
        let circle = Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).frame(width: 48, height: 48)
            .foregroundStyle(theme.text.color)
            .background(theme.background.lighter(theme.isDark ? 0.055 : 0.03).color, in: Circle())
            .overlay(Circle().strokeBorder(theme.line.color.opacity(0.14)))
            .contentShape(Circle())
        return Group {
            if model.interactive {
                Menu {
                    Button("自己动手放") { list(.arrived) }
                    Button("认出的照片") { list(.photos) }
                    Button("重复的文件") { list(.duplicates) }
                    Divider()
                    Button("管家设置…") { desk.settingsOpen = true }
                } label: { circle }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("更多").accessibilityLabel(Text("更多"))
            } else { circle }
        }
    }

    private func list(_ tab: TidyTab) {
        model.tidy.tab = tab
        desk.away = true
    }
}
