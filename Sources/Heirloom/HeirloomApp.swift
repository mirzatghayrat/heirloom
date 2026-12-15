import AppKit
import SwiftUI

struct HeirloomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Heirloom", id: "main") {
            RootView(model: model)
                .frame(minWidth: 1040, minHeight: 660)
                .onAppear { model.start() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { model.show(menu: .settings) }.keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                Button("回到上一层") { model.goUp() }.keyboardShortcut(.upArrow, modifiers: .command)
                Button("现在清点") { model.countNow() }.keyboardShortcut("r", modifiers: .command)
                Button("Drop-off") { model.openDropOffPage() }.keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            MenuBarContent(model: model)
                .onAppear { model.start() }
        } label: {
            Image(systemName: model.issues.isEmpty ? "externaldrive.fill" : "externaldrive.badge.exclamationmark")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when the binary is run outside its bundle during development.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
