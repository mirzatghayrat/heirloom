import AppKit
import SwiftUI

/// A walk through the demo that plays by itself, for recording the product film:
/// `Heirloom -HeirloomDemo YES -HeirloomTour YES`. Only ever runs on the made-up data.
@MainActor
enum DemoTour {
    /// The window size the film is recorded at, in points.
    static let size = CGSize(width: 1440, height: 900)

    static func start(_ model: AppModel) {
        Task { @MainActor in
            await wait(1.0)
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
                window.setContentSize(size)
                window.center()
                // The film is made without a pointer: hover from wherever the mouse is would show.
                window.ignoresMouseEvents = true
            }
            // The recorder starts on this line, so the film begins on a settled window.
            FileHandle.standardError.write(Data("tour: ready\n".utf8))
            await wait(2.0)
            await run(model)
            FileHandle.standardError.write(Data("tour: done\n".utf8))
        }
    }

    private static func wait(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    private static func run(_ model: AppModel) async {
        let butler = model.butler
        // The disk, as folders and then by kind.
        FileHandle.standardError.write(Data("tour: disk\n".utf8))
        await wait(3.5)
        model.show(byKind: true)
        await wait(4.0)
        model.show(byKind: false)
        await wait(1.5)
        // Photos and films.
        FileHandle.standardError.write(Data("tour: photos\n".utf8))
        model.turn(to: .photos)
        await wait(4.5)
        FileHandle.standardError.write(Data("tour: media\n".utf8))
        model.turn(to: .media)
        await wait(4.5)
        // The butler: what came in, a question, and a search.
        FileHandle.standardError.write(Data("tour: butler\n".utf8))
        model.openDropOffPage()
        await wait(4.5)
        butler.open("文档")
        await wait(4.0)
        butler.rest()
        await wait(1.5)
        butler.act(.nextAsk(0))
        await wait(3.5)
        if case .ask(let id) = butler.scene, let ask = butler.butler?.asks.first(where: { $0.id == id }), let choice = ask.choices.first {
            butler.answer(ask, choice)
        }
        await wait(3.0)
        butler.rest()
        await wait(1.5)
        FileHandle.standardError.write(Data("tour: search\n".utf8))
        for letter in "find invoices" {
            butler.words.append(letter)
            await wait(0.075)
        }
        await wait(0.6)
        butler.say()
        await wait(6.0)
        butler.rest()
        await wait(1.0)
        // What would survive, and the host that runs it all.
        FileHandle.standardError.write(Data("tour: home\n".utf8))
        model.closeDropOffPage()
        model.turn(to: .home)
        await wait(4.5)
        FileHandle.standardError.write(Data("tour: host\n".utf8))
        model.hostSetupOpen = true
        await wait(5.5)
        model.hostSetupOpen = false
        await wait(1.0)
        model.turn(to: .disk)
        await wait(2.5)
    }
}
