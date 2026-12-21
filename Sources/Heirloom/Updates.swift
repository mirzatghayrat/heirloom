import Foundation
import Sparkle

/// Self-update (Sparkle): checks the project's GitHub releases once a day and installs a signed
/// update when Heirloom quits. Only a signed update whose key matches SUPublicEDKey is accepted.
/// On the home host the new app restarts the service at its next launch (HostAgent).
@MainActor
enum Updates {
    private static var controller: SPUStandardUpdaterController?

    /// Starts checking, but only for the installed app: not for a bare binary in a build folder,
    /// snapshots or tests.
    static func start() {
        guard controller == nil, Bundle.main.bundleURL.pathExtension == "app",
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }

    static var canCheck: Bool { controller != nil }

    static func checkNow() {
        controller?.checkForUpdates(nil)
    }
}
