import Foundation
import Security

/// Where the app finds the Heirloom service, and the pairing code it sends.
/// Both live only in the user's Keychain, never in code or the repository.
struct Pairing: Codable, Equatable, Sendable {
    var serverURL: String
    var token: String
    /// The Mac mini's address from outside the home (its Tailscale name), learned from the
    /// Mac mini itself. Used when the home address does not answer.
    var remoteURL: String?

    static let demo = Pairing(serverURL: "demo", token: "")
    var isDemo: Bool { serverURL == "demo" }

    /// The address in use: the home one, or the outside one after the home one stopped answering.
    var baseURL: URL? { Route.usesRemote && remoteBaseURL != nil ? remoteBaseURL : homeBaseURL }
    var homeBaseURL: URL? { Self.url(serverURL) }
    /// The outside address (Tailscale), learned from the Mac mini while at home.
    var remoteBaseURL: URL? { remoteURL.flatMap(Self.url) }

    /// An address as a URL, adding http:// and the default port if left out.
    static func url(_ address: String) -> URL? {
        var s = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.contains("://") { s = "http://" + s }
        guard var c = URLComponents(string: s) else { return nil }
        if c.port == nil { c.port = 8091 }
        c.path = ""
        return c.url
    }
}

/// Which of the two addresses answered last. Shared by every request, so after one switch the
/// rest go straight to the address that works.
nonisolated enum Route {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var remote = false
    static var usesRemote: Bool {
        get { lock.lock(); defer { lock.unlock() }; return remote }
        set { lock.lock(); remote = newValue; lock.unlock() }
    }
}

enum Keychain {
    private static let service = "Heirloom"
    private static let account = "pairing"

    /// Off the main thread: while macOS asks the user, this does not return.
    static func read() async -> Pairing? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: load()) }
        }
    }

    static func load() -> Pairing? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Pairing.self, from: data)
    }

    @discardableResult
    static func save(_ p: Pairing) -> Bool {
        guard let data = try? JSONEncoder().encode(p) else { return false }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemUpdate(base as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(base.merging(attrs) { $1 } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
}
