import Foundation

/// Where the home host lives on disk.
///
/// The service runs from a copy of the app's `Contents/Resources/Host`, one folder per app
/// version under `runtime/`, so replacing the app (an update, a move) never pulls files out
/// from under a running service. Data, settings and logs are shared by every version.
public struct HostLayout: Sendable {
    public let home: URL
    public let bundle: URL
    public let version: String

    public init(home: URL, bundle: URL, version: String) {
        self.home = home
        self.bundle = bundle
        self.version = version
    }

    /// `~/Library/Application Support/Heirloom/Host`
    public var root: URL { home.appending(path: "Library/Application Support/Heirloom/Host", directoryHint: .isDirectory) }
    public var runtimes: URL { root.appending(path: "runtime", directoryHint: .isDirectory) }
    public var runtime: URL { runtimes.appending(path: version, directoryHint: .isDirectory) }
    public var dataDir: URL { root.appending(path: "data", directoryHint: .isDirectory) }
    public var configFile: URL { root.appending(path: "config.json") }
    public var logFile: URL { home.appending(path: "Library/Logs/Heirloom/host.log") }
    /// What the app carries: the source of every copy.
    public var bundled: URL { bundle.appending(path: "Contents/Resources/Host", directoryHint: .isDirectory) }
    /// The copy is made here first and renamed when complete.
    public var partialRuntime: URL { runtimes.appending(path: version + ".part", directoryHint: .isDirectory) }

    /// Addresses that must never go through a proxy: this Mac, and the Tailscale range.
    public static let noProxy = ["localhost", "127.0.0.1", "::1", "100.64.0.0/10", ".ts.net"]

    /// The environment the service is started with.
    public func environment(proxy: String?) -> [String: String] {
        var env: [String: String] = [
            "HEIRLOOM_CONFIG": configFile.path,
            "HEIRLOOM_RUNTIME": runtime.path,
            "PATH": [runtime.appending(path: "bin").path, "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":"),
            "HOME": home.path,
            "LANG": "en_US.UTF-8",
            "PYTHONDONTWRITEBYTECODE": "1",
            "PYTHONUNBUFFERED": "1",
            "NO_PROXY": Self.noProxy.joined(separator: ","),
            "no_proxy": Self.noProxy.joined(separator: ","),
        ]
        if let proxy, !proxy.isEmpty {
            for key in ["HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy"] { env[key] = proxy }
        }
        return env
    }

    /// Whether this version's runtime has to be copied out of the app. `existing` holds the
    /// names found in `runtimes`; a name ending in `.part` is a copy that never finished.
    public func needsCopy(existing: Set<String>) -> Bool {
        !existing.contains(version)
    }

    /// Runtimes of older versions, which can go once this version runs. Never this version, never
    /// a newer one (a newer app may be about to start it), never a name that is not a version.
    public func oldRuntimes(existing: Set<String>) -> [String] {
        existing
            .filter { Self.isVersion($0) && $0.compare(version, options: .numeric) == .orderedAscending }
            .sorted { $0.compare($1, options: .numeric) == .orderedAscending }
    }

    static func isVersion(_ name: String) -> Bool {
        guard let first = name.first, first.isNumber else { return false }
        return name.allSatisfy { $0.isNumber || $0 == "." || $0 == "-" }
    }
}
