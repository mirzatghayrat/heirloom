import Foundation

/// What the butler on the Mac mini did with the things copied in, what it asks, and
/// what it has learned, from `/api/v1/butler`.
struct Butler: Equatable, Sendable {
    struct Choice: Identifiable, Equatable, Sendable {
        let id: String
        let label: String
        /// What choosing it would mean, or how many like it are there already.
        var note: String?
        var count: Int?
        var kinds: [ThingKind] = []
    }

    struct Ask: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let why: String
        let choices: [Choice]
        var count = 1
        var kind: ThingKind?
    }

    struct Done: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let place: String
        var undone: Bool
        let canUndo: Bool
        var count = 1
        var kinds: [ThingKind] = []
        /// Why it went there, in a sentence.
        var why = ""
        var at: Date?
        /// Photos of this batch the Mac mini can show small.
        var previews: [String] = []
        /// Some of it could not be moved and is still in Drop-off; `count` is what did.
        var partial = false

        /// The place on the map: the first part of where it went.
        var group: String {
            let first = Butler.place(place)
            return first.isEmpty ? String(localized: "别处") : first
        }
    }

    /// What is on the disk of one kind, wherever it is kept, as counted once a day.
    struct Stock: Equatable, Sendable {
        let name: String
        var count: Int
        var bytes: UInt64
        var kinds: [ThingKind] = []
        var previews: [String] = []
    }

    enum Action: String, Sendable { case habit, duplicates, photos }

    struct Notice: Identifiable, Equatable, Sendable {
        let id: String
        let text: String
        let action: Action?
    }

    struct Habit: Identifiable, Equatable, Sendable {
        let id: String
        let text: String
    }

    var working: Bool
    /// False while the Mac mini cannot read the disk. No questions then does not mean nothing to do.
    var disk: Bool
    /// Still being copied in, so left alone for now.
    var arriving: Int
    var asks: [Ask]
    var done: [Done]
    var stock: [Stock]
    var notices: [Notice]
    var habits: [Habit]
    var settings: ButlerSettings

    init(_ json: JSON) {
        working = json["state"].string == "working"
        disk = json["disk"].bool ?? true
        arriving = json["arriving"].int ?? 0
        asks = json["asks"].array.compactMap { row in
            let choices = row["choices"].array.compactMap { choice -> Choice? in
                guard let id = choice["id"].string, let label = choice["label"].string, !label.isEmpty else { return nil }
                return Choice(id: id, label: label, note: choice["note"].string, count: choice["count"].int,
                              kinds: Self.kinds(choice["kinds"]))
            }
            // Without a name and something to choose there is no question to show.
            guard let id = row["id"].string, let name = row["name"].string, !name.isEmpty, !choices.isEmpty else { return nil }
            return Ask(id: id, name: name, why: row["why"].string ?? "", choices: choices,
                       count: row["count"].int ?? 1, kind: row["kind"].string.flatMap(ThingKind.init(rawValue:)))
        }
        done = json["done"].array.compactMap { row in
            guard let id = row["id"].string, let name = row["name"].string else { return nil }
            return Done(id: id, name: name, place: row["place"].string ?? "", undone: row["undone"].bool ?? false,
                        canUndo: row["can_undo"].bool ?? false, count: max(1, row["count"].int ?? 1),
                        kinds: Self.kinds(row["kinds"]), why: row["why"].string ?? "",
                        at: row["at"].double.map(Date.init(timeIntervalSince1970:)),
                        previews: row["previews"].array.compactMap(\.string), partial: row["partial"].bool ?? false)
        }
        var counted = Set<String>()
        stock = json["places"].array.compactMap { row in
            guard let name = row["name"].string, !name.isEmpty, let count = row["count"].int, count > 0,
                  counted.insert(name).inserted else { return nil }
            return Stock(name: name == "照片库" ? "照片" : name, count: count, bytes: UInt64(max(0, row["bytes"].int ?? 0)),
                         kinds: Self.kinds(row["kinds"]), previews: row["previews"].array.compactMap(\.string))
        }
        notices = json["notices"].array.compactMap { row in
            guard let id = row["id"].string, let text = row["text"].string, !text.isEmpty else { return nil }
            return Notice(id: id, text: text, action: row["action"].string.flatMap(Action.init(rawValue:)))
        }
        habits = json["habits"].array.compactMap { row in
            guard let id = row["id"].string, let text = row["text"].string, !text.isEmpty else { return nil }
            return Habit(id: id, text: text)
        }
        settings = ButlerSettings(json["settings"])
    }

    /// Photos are counted as the photos page counts them, so both pages say the same. The
    /// butler's service counts files, and one photo can be more than one file.
    mutating func count(photos: Int) {
        guard photos > 0, let index = stock.firstIndex(where: { $0.name == "照片" }) else { return }
        stock[index].count = photos
    }

    /// The newest photos of the library stand for all of them, unless the service chose some.
    mutating func show(library: [RecentAsset]) {
        guard !library.isEmpty, let index = stock.firstIndex(where: { $0.name == "照片" }), stock[index].previews.isEmpty else { return }
        stock[index].previews = library.map(\.butlerPreview)
        stock[index].kinds = library.map { $0.isVideo ? .video : .photo }
    }

    /// Kinds this app cannot draw are left out.
    private static func kinds(_ json: JSON) -> [ThingKind] {
        json.array.compactMap { $0.string.flatMap(ThingKind.init(rawValue:)) }
    }
}

struct ButlerSettings: Equatable, Sendable {
    enum Provider: String, CaseIterable, Identifiable, Sendable {
        /// Jev by TypeSafe comes first: it picks one of given answers and says how sure it is,
        /// which is all the butler asks of a model.
        case typesafe, anthropic, openai, deepseek, local

        var id: String { rawValue }
        var title: String {
            switch self {
            case .typesafe: "Jev"
            case .anthropic: "Claude"
            case .openai: "OpenAI"
            case .deepseek: "DeepSeek"
            case .local: String(localized: "本机模型")
            }
        }
        var needsKey: Bool { self != .local }
    }

    var auto: Bool
    var ai: Bool
    var provider: Provider
    var keySet: Bool
    var keyError: String?
    var sendText: Bool
    /// The most to spend in a month, in US dollars; nil means no limit.
    var limit: Double?
    var spent: Double
    var arslan: Bool
    /// The month's money or the day's questions are used up; the rules go on alone.
    var limitReached: Bool
    /// What the Mac mini has learned so far, so that no switch is shown that does nothing.
    var providers: [Provider]
    var readsText: Bool
    var answersArslan: Bool

    init(_ json: JSON) {
        let can = Set(json["can"].array.compactMap(\.string))
        providers = Provider.allCases.filter { $0 == .typesafe || can.contains($0.rawValue) }
        readsText = can.contains("send_text")
        answersArslan = can.contains("arslan")
        limitReached = json["limit_reached"].bool ?? false
        auto = json["auto"].bool ?? false
        ai = json["ai"].bool ?? false
        provider = json["provider"].string.flatMap(Provider.init(rawValue:)) ?? .typesafe
        keySet = json["key_set"].bool ?? false
        keyError = json["key_error"].string
        sendText = json["send_text"].bool ?? false
        limit = json["limit"].double
        spent = json["spent"].double ?? 0
        arslan = json["arslan"].bool ?? false
    }

    /// What can be wrong with a key itself, as the Mac mini names it.
    static let keyTroubles: Set<String> = ["key_rejected", "payment_needed", "key_forbidden", "unreachable", "limit"]

    /// Why a key does not work, in words that say what to do about it.
    static func trouble(_ code: String?) -> String {
        switch code {
        case "payment_needed": String(localized: "钥匙是对的，但账号里没有余额了。去 TypeSafe 充一点就能用。")
        case "key_forbidden": String(localized: "这把钥匙没有权限用 Jev。在 TypeSafe 里新建一把再试。")
        case "unreachable": String(localized: "Mac mini 现在连不上 TypeSafe，钥匙没存。过一会儿再试。")
        case "limit": String(localized: "限额已经用完了，没法试。先调高每月花费，或者明天再试。")
        default: String(localized: "这把钥匙没通过。检查一下有没有复制全，或者换一把。")
        }
    }

    /// What was typed as a monthly limit: a positive amount, or nothing.
    static func amount(_ text: String) -> Double? {
        let plain = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(plain), value.isFinite, value > 0 else { return nil }
        return (value * 100).rounded() / 100
    }
}

/// Which addresses a secret may be sent to. The service speaks plain http, so a key goes only
/// where nothing in between can read it: this very Mac, or Tailscale, which encrypts by itself.
/// A name is looked up first and the numbers are used, so a wrong answer to the lookup at some
/// network cannot lead the key elsewhere.
nonisolated enum PrivateRoute {
    /// Whether these numbers are this Mac or inside Tailscale's own range.
    static func allows(_ address: String) -> Bool {
        var v4 = in_addr(), v6 = in6_addr()
        if inet_pton(AF_INET, address, &v4) == 1 {
            let n = UInt32(bigEndian: v4.s_addr)
            return n >> 24 == 127 || n >> 22 == (100 << 2 | 1)
        }
        if inet_pton(AF_INET6, address, &v6) == 1 {
            let b = withUnsafeBytes(of: &v6) { Array($0) }
            return b == Array(repeating: 0, count: 15) + [1] || Array(b.prefix(6)) == [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0]
        }
        return false
    }

    /// The address to send a secret to, of the two a pairing knows; nil when neither is private.
    static func address(_ pairing: Pairing, lookup: @Sendable (String) async -> [String] = numbers,
                        mine: () -> [String] = ownNumbers) async -> URL? {
        // While Tailscale is off, its numbers belong to whoever the network gives them to.
        let connected = mine().contains(where: inTailscale)
        for url in [pairing.homeBaseURL, pairing.remoteBaseURL].compactMap({ $0 }) {
            guard let host = url.host(percentEncoded: false),
                  let number = await lookup(host).first(where: { allows($0) && (connected || !inTailscale($0)) }),
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { continue }
            parts.host = number.contains(":") ? "[\(number)]" : number
            if let pinned = parts.url { return pinned }
        }
        return nil
    }

    private static func inTailscale(_ number: String) -> Bool { allows(number) && !["127.", "::1"].contains { number.hasPrefix($0) } }

    /// The numbers this Mac itself has.
    static func ownNumbers() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var found: [String] = []
        var next = list
        while let entry = next {
            next = entry.pointee.ifa_next
            // Tailscale's own interface, not one a provider gave such a number to.
            guard let address = entry.pointee.ifa_addr, [AF_INET, AF_INET6].contains(Int32(address.pointee.sa_family)),
                  String(cString: entry.pointee.ifa_name).hasPrefix("utun") else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                found.append(String(cString: text))
            }
        }
        return found
    }

    /// The numbers behind a name.
    static func numbers(_ host: String) async -> [String] {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
                hints.ai_socktype = SOCK_STREAM
                guard getaddrinfo(host, nil, &hints, &list) == 0 else { return done.resume(returning: []) }
                defer { freeaddrinfo(list) }
                var found: [String] = []
                var next = list
                while let entry = next {
                    var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &text, socklen_t(text.count),
                                   nil, 0, NI_NUMERICHOST) == 0 { found.append(String(cString: text)) }
                    next = entry.pointee.ai_next
                }
                done.resume(returning: found)
            }
        }
    }
}
