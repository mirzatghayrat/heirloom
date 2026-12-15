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
            model.presentDisks(DemoDisk.disks)
            if model.showsFiles { model.presentFiles(DemoDisk.files(in: tree.name(of: focus)), selected: values["select"]) }
            if values["tab"] == "dropoff" { model.menu = .dropOff }
            if values["page"] == "dropoff" {
                model.showsDropOffPage = true
                model.desk.items = DemoDisk.dropOffItems
                model.desk.duplicates = DemoDisk.dropOffDuplicates
                model.desk.duplicatesReady = true
                model.desk.canTrash = true
                model.desk.canImport = true
                var places = PlaceMemory()
                places.remember(.documents, in: "Family/文档", times: 3)
                places.remember(.archives, in: "Family/旧电脑", times: 2)
                model.desk.places = places
                if let pick = values["pick"] { model.desk.selection = Set(pick.split(separator: ",").map(String.init)) }
            }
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
