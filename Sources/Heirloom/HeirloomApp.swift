import AppKit
import SwiftUI

struct HeirloomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Heirloom", id: "main") {
            RootView(model: model)
                .frame(minWidth: 1040, minHeight: 660)
                .onAppear {
                    model.start()
                    delegate.model = model
                }
                .modifier(RemembersOpenWindow())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { model.show(menu: .settings) }.keyboardShortcut(",", modifiers: .command)
                Button("管家设置…") { model.openButlerSettings() }
            }
            CommandGroup(after: .appInfo) {
                Button("检查更新…") { Updates.checkNow() }
            }
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                ForEach(AppModel.Page.allCases, id: \.self) { page in
                    Button(page.title) { model.turn(to: page) }.keyboardShortcut(KeyEquivalent(Character("\(page.rawValue + 1)")), modifiers: .command)
                }
                Divider()
                Button("回到上一层") { model.goUp() }.keyboardShortcut(.upArrow, modifiers: .command)
                Button("现在清点") { model.countNow() }.keyboardShortcut("r", modifiers: .command)
                Button("Drop-off") { model.openDropOffPage() }.keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            MenuBarContent(model: model)
                .onAppear { model.start() }
        } label: {
            Image(systemName: model.transfers.isRunning ? "arrow.up.circle.fill"
                  : model.issues.isEmpty ? "externaldrive.fill" : "externaldrive.badge.exclamationmark")
        }
        .menuBarExtraStyle(.window)
    }
}

/// Closing the window does not quit: Heirloom stays in the menu bar so uploads carry on, and
/// leaves the Dock until the window is opened again.
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    /// Opens the main window; set by the window itself (SwiftUI owns the opening).
    static var openMain: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when the binary is run outside its bundle during development.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        MainActor.assumeIsolated {
            HostAgent().restartAfterUpdate()
            Updates.start()
        }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            guard let closing = note.object as? NSWindow, closing.identifier?.rawValue.hasPrefix("main") == true else { return }
            DispatchQueue.main.async {
                let others = NSApp.windows.contains { $0 !== closing && $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }
                if !others { NSApp.setActivationPolicy(.accessory) }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening Heirloom again (Finder, Launchpad, Spotlight) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Self.showMain() }
        return true
    }

    static func showMain() {
        NSApp.setActivationPolicy(.regular)
        openMain?()
        NSApp.activate()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model?.transfers.isRunning == true else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = String(localized: "还在往 Mac mini 上传")
        alert.informativeText = String(localized: "现在退出，正在传的文件会中断，要重新拖一次。关掉窗口不会中断，Heirloom 会在菜单栏里继续传。")
        alert.addButton(withTitle: String(localized: "继续上传"))
        alert.addButton(withTitle: String(localized: "退出"))
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

/// Hands the window's open action to the app delegate, which has none of its own.
private struct RemembersOpenWindow: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear { AppDelegate.openMain = { openWindow(id: "main") } }
    }
}
