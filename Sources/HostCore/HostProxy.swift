import Foundation

/// Small readings the helper takes from the system and the app.
public enum HostProxy {
    /// The HTTP(S) proxy macOS is set to use, as a URL the service's tools understand, or nil.
    /// `settings` is what `CFNetworkCopySystemProxySettings` returns. HTTPS is preferred: the
    /// service only talks to HTTPS servers through a proxy (model downloads, the AI service).
    public static func url(from settings: [String: Any]) -> String? {
        for scheme in ["HTTPS", "HTTP"] {
            guard (settings["\(scheme)Enable"] as? NSNumber)?.boolValue == true,
                  let host = settings["\(scheme)Proxy"] as? String, !host.isEmpty,
                  let port = (settings["\(scheme)Port"] as? NSNumber)?.intValue, port > 0
            else { continue }
            return "http://\(host):\(port)"
        }
        return nil
    }

    /// "short-build" from an Info.plist: the name of this version's runtime folder.
    public static func version(info: [String: Any]) -> String {
        let short = info["CFBundleShortVersionString"] as? String ?? "0"
        let build = info["CFBundleVersion"] as? String ?? "0"
        return "\(short)-\(build)"
    }
}
