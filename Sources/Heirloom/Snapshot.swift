import AppKit
import ScanCore
import SwiftUI

/// Renders the window to a PNG without showing it, from the made-up disk in DemoDisk. Used
/// while developing to look at the result as an image; it never reads real data.
///
///   Heirloom --snapshot OUT.png [--mode bubbles|flow] [--theme ID] [--size WxH]
///            [--focus sub/folder] [--select FILE] [--hover Name[/Inner]] [--tab dropoff]
///            [--state pairing] [--menu disks|settings] [--window on] [--scale N]
@MainActor
enum Snapshot {
    /// A form drawn through AppKit, so its switches and fields show: the picture renderer leaves them out.
    private static func drawWithControls(_ view: some View, dark: Bool, to output: String) -> Never {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fail("could not draw") }
        host.cacheDisplay(in: host.bounds, to: image)
        do { try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output)) } catch { fail("\(error)") }
        exit(0)
    }

    static func run(_ arguments: [String]) -> Never {
        var values: [String: String] = [:]
        var index = 0
        while index < arguments.count {
            if arguments[index].hasPrefix("--"), index + 1 < arguments.count {
                values[String(arguments[index].dropFirst(2))] = arguments[index + 1]
                index += 2
            } else {
                index += 1
            }
        }
        guard let output = values["snapshot"], true else {
            fail("usage: Heirloom --snapshot OUT.png [--mode bubbles|flow] [--theme ID] [--size WxH] [--focus sub/folder] [--select FILE] [--hover Name[/Inner]] [--tab dropoff] [--state pairing] [--menu disks|settings]")
        }
        var size = CGSize(width: 1280, height: 800)
        if let text = values["size"] {
            let parts = text.split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 { size = CGSize(width: parts[0], height: parts[1]) }
        }

        _ = NSApplication.shared
        let model = AppModel(interactive: false)
        let theme = Theme.named(values["theme"] ?? "abyss")
        let mode = values["mode"].flatMap(MapMode.init(rawValue:))
        let mapSize = Metrics.mapSize(inWindow: size)

        if values["state"] == "pairing" {
            model.theme = theme
            model.presentPairing()
        } else {
            model.volumeOverride = DemoDisk.volume
        model.health = DemoDisk.health
            let tree = DemoDisk.tree(scannedAt: Date().addingTimeInterval(-2 * 3600))
            var focus = FileTree.root
            for name in (values["focus"] ?? "").split(separator: "/") {
                guard let next = tree.children(of: focus).first(where: { tree.name(of: $0) == name }) else {
                    fail("no folder named \(name) there")
                }
                focus = next
            }
            model.present(tree, mode: mode, theme: theme, focus: focus, mapSize: mapSize)
            if let kinds = values["kinds"] {
                model.presentKinds(DemoDisk.kinds(scannedAt: Date().addingTimeInterval(-2 * 3600)), names: kinds.split(separator: "/").map(String.init))
            }
            model.presentDisks(DemoDisk.disks)
            if model.showsFiles { model.presentFiles(DemoDisk.files(in: tree.name(of: focus)), selected: values["select"]) }
            if values["tab"] == "dropoff" { model.menu = .dropOff }
            if values["page"] == "photos" {
                model.photos.showDemo(searching: values["search"])
                if let at = values["open"].flatMap(Int.init) { model.photos.openDemo(at) }
            }
            if values["page"] == "media" {
                model.media.showDemo()
                model.turn(to: .media)
                if let set = values["open"] { model.media.openDemo(set) }
                if let set = values["play"] { model.media.playDemo(set) }
                model.media.words = values["search"] ?? ""
            }
            if values["page"] == "home" {
                model.report = HomeReport.demo
                model.turn(to: .home)
            }
            if values["page"] == "dropoff" {
                model.showsDropOffPage = true
                model.desk.items = DemoDisk.dropOffItems
                model.desk.duplicates = DemoDisk.dropOffDuplicates
                model.desk.duplicatesReady = true
                model.desk.canTrash = true
                model.desk.canImport = true
                var places = PlaceMemory()
                places.remember(.documents, in: "Family/Documents", times: 3)
                places.remember(.archives, in: "Family/Old Computer", times: 2)
                model.desk.places = places
                model.tidy.tab = values["tab"].flatMap(TidyTab.init(rawValue:)) ?? .arrived
                model.tidy.show(DemoDisk.foundPhotos)
                model.tidy.show(DemoDisk.duplicateFiles)
                if values["butler"] != nil { model.butler.show(DemoDisk.butler) }
                if let presses = values["press"] { press(presses.split(separator: ",").map(String.init), in: model, size: size, at: values["at"].flatMap(Double.init)) }
                model.butler.settingsOpen = values["butler"] == "settings"
                model.tidy.confirming = values["confirm"] != nil
                if let pick = values["pick"] { model.desk.selection = Set(pick.split(separator: ",").map(String.init)) }
            }
            if let folder = values["folder"] { model.folders.open(folder) }
            if let file = values["look"] { model.folders.look(at: file, among: (model.folders.level?.items ?? []).map { Paths.join(Paths.parent(file), $0.name) }) }
            switch values["menu"] {
            case "disks": model.menu = .disks
            case "settings": model.menu = .settings
            default: break
            }
            if let other = values["switch"].flatMap(MapMode.init(rawValue:)) {
                model.presentSwap(to: other, after: Double(values["at"] ?? "") ?? 0.2)
            }
            if let hover = values["hover"] { point(model, at: hover.split(separator: "/").map(String.init)) }
        }

        if values["key"] == "unsent" {
            model.butler.keyMessage = String(localized: "没存进去：Mac mini 上的服务要先更新。")
        }
        if values["host"] == "choose" {
            let tb: Int64 = 1_000_000_000_000
            let found = [HostDisk.Candidate(name: "Arslan", path: "/Volumes/Arslan", capacity: 22 * tb),
                         HostDisk.Candidate(name: "Family", path: "/Volumes/Family", capacity: 22 * tb),
                         HostDisk.Candidate(name: "Photos", path: "/Volumes/Photos", capacity: 22 * tb)]
            drawWithControls(HostDiskChooser(theme: model.theme, current: [:], choose: { _ in }, cancel: {}, demo: found)
                                .frame(width: 640).background(model.theme.background.color),
                             dark: model.theme.isDark, to: output)
        } else if let host = values["host"] {
            drawWithControls(HostSetupView(theme: model.theme, list: HostDemo.checklist(host), notes: HostDemo.notes),
                             dark: model.theme.isDark, to: output)
        }
        if values["butler"] == "settings" {
            drawWithControls(ButlerSettingsView(model: model, desk: model.butler), dark: model.theme.isDark, to: output)
        }
        let window = RootView(model: model, live: false).frame(width: size.width, height: size.height)
        let renderer = values["window"] != nil
            ? ImageRenderer(content: AnyView(WindowFrame(isDark: model.theme.isDark) { window }))
            : ImageRenderer(content: AnyView(window))
        renderer.scale = Double(values["scale"] ?? "") ?? 2
        renderer.isOpaque = values["window"] == nil
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            fail("could not render")
        }
        do {
            try png.write(to: URL(fileURLWithPath: output))
        } catch {
            fail("could not write \(output): \(error.localizedDescription)")
        }
        print("wrote \(output)")
        exit(0)
    }

    /// Presses things on the butler's page one after the other. With `at`, the picture is taken
    /// that many seconds into the movement the last press started.
    private static func press(_ presses: [String], in model: AppModel, size: CGSize, at moment: Double?) {
        let desk = model.butler
        let room = CGSize(width: size.width - 44, height: size.height - Metrics.barHeight - 88)
        func arrange(_ animated: Bool) {
            guard let stage = desk.stage else { return }
            desk.motion.show(stage, ButlerMap(stage, size: room), speechHeight: 150, animated: animated)
        }
        if moment != nil, presses != ["open"] { arrange(false) }
        for press in presses {
            switch press {
            case "open": break
            case "next": desk.next()
            case "ask": desk.act(.nextAsk(0))
            case "skip": desk.act(.skip)
            case "rest": desk.rest()
            case "undo": if case .place(_, let id) = desk.scene, let done = desk.butler?.done.first(where: { $0.id == id }) { desk.undoOrRedo(done) }
            case "find": desk.hear(DemoDisk.heard("find invoices"))
            case "lost": desk.hear(DemoDisk.heard("find the cat"))
            case "many": desk.show(DemoDisk.crowded)
            case "first": desk.show(DemoDisk.firstDay)
            case "nodisk":
                var butler = DemoDisk.firstDay
                butler.disk = false
                desk.show(butler)
            case "partial":
                var butler = DemoDisk.butler
                butler.done[0].partial = true
                butler.notices = [Butler.Notice(id: "p", text: "Moved 89; 72 stayed in Drop-off (the last move stopped halfway)", action: nil)]
                desk.show(butler)
            case "both":
                var butler = DemoDisk.butler
                butler.stock = DemoDisk.firstDay.stock
                desk.show(butler)
            case "look": desk.look(for: "find invoices")
            case "empty": desk.show(Butler(.null))
            case "quiet":
                var butler = DemoDisk.butler
                butler.asks = []
                desk.show(butler)
            default: desk.press(press)
            }
            if moment != nil, press != presses.last { arrange(false) }
        }
        guard let moment else { return }
        arrange(true)
        ButlerCanvas.moment = moment
    }

    /// Puts the pointer on the mark with the given name (and optionally one inside it).
    private static func point(_ model: AppModel, at names: [String]) {
        switch model.scene {
        case nil:
            return
        case .bubbles(let scene):
            var candidates = scene.top
            var location: CGPoint?
            for name in names {
                guard let cell = candidates.first(where: { scene.cells[$0].item.title == name }) else { break }
                location = scene.cells[cell].center
                candidates = scene.cells[cell].children
            }
            if let location { model.pointerMoved(to: location) }
        case .flow(let scene):
            guard let name = names.last,
                  let bar = scene.bars.first(where: { $0.item.title == name }) else { return }
            model.pointerMoved(to: CGPoint(x: bar.rect.midX, y: bar.rect.midY))
        }
        model.motion.settle()
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(2)
    }
}

/// The window around a still picture: rounded corners, the three window buttons where macOS
/// puts them over a window without a title bar, a thin edge and a soft shadow.
struct WindowFrame<Content: View>: View {
    let isDark: Bool
    /// Room around the window for its shadow, so a still picture can be cropped to it.
    var padded = true
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .overlay(alignment: .topLeading) {
                HStack(spacing: 8) {
                    ForEach([Color(red: 1, green: 0.373, blue: 0.341), Color(red: 0.996, green: 0.737, blue: 0.180),
                             Color(red: 0.157, green: 0.784, blue: 0.251)], id: \.self) { color in
                        Circle().fill(color)
                            .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                            .frame(width: 12, height: 12)
                    }
                }
                .padding(.leading, 20).padding(.top, 20)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.28), radius: 28, y: 14)
            .padding(.horizontal, padded ? 56 : 0).padding(.top, padded ? 36 : 0).padding(.bottom, padded ? 76 : 0)
    }
}
