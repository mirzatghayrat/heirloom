import Foundation

/// Everything that can go wrong talking to the Heirloom service, each with a
/// plain-language message for the screen.
enum HeirloomError: Error, Equatable, Sendable {
    case notPaired
    case offline            // network down, Mac mini off, wrong address
    case unauthorized       // 401: pairing code wrong
    case notReady           // 503 status_not_ready
    case immichKeyMissing   // 503 immich_key_missing
    case immichUnreachable  // 502
    case server(Int, String)
    case refused(String, String) // the butler did not do it: its code, and why in a sentence for the user
    case featureMissing(String) // the Mac mini service is older than this app

    var title: String {
        switch self {
        case .notPaired: String(localized: "还没配对")
        case .offline: String(localized: "连不上家里的 Mac mini")
        case .unauthorized: String(localized: "配对码不对")
        case .notReady: String(localized: "数据还没生成")
        case .immichKeyMissing: String(localized: "照片库还没接上")
        case .immichUnreachable: String(localized: "照片库暂时连不上")
        case .server: String(localized: "Mac mini 那边出了点问题")
        case .refused(_, let text): text
        case .featureMissing: String(localized: "Mac mini 上的服务还没更新")
        }
    }

    var detail: String {
        switch self {
        case .notPaired: String(localized: "粘贴 Mac mini 上的配对码就能开始。")
        case .offline: String(localized: "可能是 Mac mini 关机了，或者这台 Mac 不在家里的网络。不在家时，先打开这台 Mac 上的 Tailscale。Heirloom 会自动重试。")
        case .unauthorized: String(localized: "Mac mini 不认这个配对码。请重新粘贴一次。")
        case .notReady: String(localized: "Mac mini 每 30 分钟数一遍硬盘，第一遍还没数完。稍等一会儿。")
        case .immichKeyMissing: String(localized: "Mac mini 上还没配 Immich 的只读钥匙，所以照片这一页暂时看不了。")
        case .immichUnreachable: String(localized: "Immich 照片服务没有回应，可能正在重启。")
        case .server(let code, let msg): String(localized: "错误 \(code)：\(msg)")
        case .refused: ""
        case .featureMissing(let f): String(localized: "这个功能（\(f)）要等 Mac mini 上的服务更新后才能用。")
        }
    }
}

/// Client for the Heirloom service.
struct HeirloomClient: Sendable {
    let pairing: Pairing
    /// Uses the pairing's own address whatever answered last.
    var fixed = false

    /// The Mac mini is always reached directly. A proxy set on this Mac (a VPN tool, say)
    /// usually skips home addresses but not Tailscale's, and answers 502 for them.
    static func direct() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        // An empty dictionary means "no proxy"; switching the keys off one by one does not.
        c.connectionProxyDictionary = [:]
        return c
    }

    private static let session: URLSession = {
        let c = direct()
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 30
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    /// For requests the Mac mini needs a while to answer (hashing big files).
    private static let slowSession: URLSession = {
        let c = direct()
        c.timeoutIntervalForRequest = 150
        c.timeoutIntervalForResource = 150
        return URLSession(configuration: c)
    }()

    func url(_ path: String) throws -> URL {
        guard let base = fixed ? pairing.homeBaseURL : pairing.baseURL,
              let u = URL(string: path, relativeTo: base) else { throw HeirloomError.notPaired }
        return u.absoluteURL
    }

    func data(_ path: String, auth: Bool = true, slow: Bool = false, body: Data? = nil) async throws -> Data {
        if pairing.isDemo { return try Self.demoData(path) }
        // Set, not toggled: requests failing at the same moment must agree on the result.
        let wasRemote = Route.usesRemote
        do {
            return try await send(path, auth: auth, slow: slow, body: body)
        } catch HeirloomError.offline where pairing.remoteBaseURL != nil {
            // The address in use does not answer: try the other one (home ↔ Tailscale) once,
            // and keep using it if it works.
            Route.usesRemote = !wasRemote
            do {
                return try await send(path, auth: auth, slow: slow, body: body)
            } catch HeirloomError.offline {
                Route.usesRemote = wasRemote
                throw HeirloomError.offline
            }
        }
    }

    private func send(_ path: String, auth: Bool, slow: Bool, body: Data?) async throws -> Data {
        var req = URLRequest(url: try url(path))
        req.httpMethod = body == nil ? "GET" : "POST"
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if auth { req.setValue("Bearer \(pairing.token)", forHTTPHeaderField: "Authorization") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await (slow ? Self.slowSession : Self.session).data(for: req)
        } catch {
            throw HeirloomError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw HeirloomError.offline }
        if (200..<300).contains(http.statusCode) { return data }
        throw Self.failure(http.statusCode, data, path)
    }

    /// A piece of a file that is too big to fetch whole, and how big the whole is.
    func part(_ path: String, _ bytes: ClosedRange<Int64>) async throws -> (data: Data, total: Int64, type: String?) {
        var req = URLRequest(url: try url(path))
        req.setValue("Bearer \(pairing.token)", forHTTPHeaderField: "Authorization")
        req.setValue("bytes=\(bytes.lowerBound)-\(bytes.upperBound)", forHTTPHeaderField: "Range")
        guard let (data, response) = try? await Self.slowSession.data(for: req), let http = response as? HTTPURLResponse else { throw HeirloomError.offline }
        guard http.statusCode == 206, let total = Self.total(http.value(forHTTPHeaderField: "Content-Range")) else {
            throw (200..<300).contains(http.statusCode) ? HeirloomError.server(http.statusCode, "no_range") : Self.failure(http.statusCode, data, path)
        }
        return (data, total, http.value(forHTTPHeaderField: "Content-Type")?.split(separator: ";").first.map(String.init))
    }

    /// The last number of "bytes 0-1/5000".
    static func total(_ range: String?) -> Int64? {
        range?.split(separator: "/").last.flatMap { Int64($0) }.flatMap { $0 > 0 ? $0 : nil }
    }

    static func failure(_ status: Int, _ data: Data, _ path: String) -> HeirloomError {
        let body = try? JSON.parse(data), code = body?["error"].string ?? "", butler = path.hasPrefix("/api/v1/butler")
        if status != 401, butler, let text = body?["text"].string, !text.isEmpty { return .refused(code, text) }
        return switch (status, code) {
        case (401, _): .unauthorized
        case (503, "immich_key_missing"): .immichKeyMissing
        // Elsewhere it means that nothing was counted yet; the butler has other reasons.
        case (503, _) where !butler: .notReady
        case (502, _): .immichUnreachable
        default: .server(status, code.isEmpty ? String(localized: "未知") : code)
        }
    }

    /// Demo mode reads bundled sample data with made-up names, so the app can
    /// be tried and screenshotted without a server. Start with `-HeirloomDemo YES`.
    private static func demoData(_ path: String) throws -> Data {
        let p = path.split(separator: "?").first.map(String.init) ?? path
        if p.hasSuffix("/thumbnail") { throw HeirloomError.server(404, "demo_no_images") }
        let name = "demo-" + p.replacingOccurrences(of: "/api/v1/", with: "").replacingOccurrences(of: "/", with: "-")
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let d = try? Data(contentsOf: url) else { throw HeirloomError.server(404, "not_found") }
        return d
    }

    /// Sends a JSON body and reads the JSON reply.
    func post(_ path: String, _ body: [String: Any], slow: Bool = true) async throws -> JSON {
        let d = try await data(path, slow: slow, body: try JSONSerialization.data(withJSONObject: body))
        do { return try JSON.parse(d) } catch { throw HeirloomError.server(200, "bad_json") }
    }

    /// Sends something secret, or asks for it: only over an address that nobody in between can
    /// read, and never over another one when that does not answer.
    func secret(_ path: String, _ body: [String: Any]?) async throws -> JSON {
        guard let address = await PrivateRoute.address(pairing) else { throw HeirloomError.server(403, "insecure_route") }
        let only = HeirloomClient(pairing: Pairing(serverURL: address.absoluteString, token: pairing.token), fixed: true)
        let sent = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        // Finds out quickly when nobody answers there, before anything secret leaves.
        _ = try await only.send("/api/v1/health", auth: false, slow: false, body: nil)
        do { return try JSON.parse(try await only.send(path, auth: true, slow: true, body: sent)) }
        catch let error as HeirloomError { throw error }
        catch { throw HeirloomError.server(200, "bad_json") }
    }

    func json(_ path: String, auth: Bool = true, slow: Bool = false) async throws -> JSON {
        let d = try await data(path, auth: auth, slow: slow)
        do { return try JSON.parse(d) } catch { throw HeirloomError.server(200, "bad_json") }
    }
}
