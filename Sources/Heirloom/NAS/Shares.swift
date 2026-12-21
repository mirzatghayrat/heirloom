import Foundation
import NetFS

/// Which SMB share on the Mac mini holds a volume-relative path.
nonisolated enum ShareMap {
    /// Volume-relative prefix → share name. The longest matching prefix wins,
    /// so a narrower share is used when the wider one is not set up.
    /// More volumes a home shares (prefix → share), set per Mac:
    /// `defaults write <bundle id> extraShares -dict Media Media`.
    static var defaults: [String: String] {
        let extra = UserDefaults.standard.dictionary(forKey: "extraShares") as? [String: String] ?? [:]
        return extra.merging(fixed) { _, fixed in fixed }
    }
    /// The shares Heirloom itself needs: disk folder → share name.
    static let fixed = ["Family": "Family", "Family/搬家中转": "搬家中转", "Photos": "Photos"]
    static var fixedShareNames: Set<String> { Set(fixed.values) }
    /// Shares the owner added in 连接设置, each a top-level folder shared under its own name.
    static var extraShareNames: [String] {
        ((UserDefaults.standard.dictionary(forKey: "extraShares") as? [String: String]) ?? [:]).keys.sorted()
    }
    static func setExtraShares(_ names: [String]) {
        let clean = names.filter { !$0.isEmpty && !fixedShareNames.contains($0) }
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: clean.map { ($0, $0) }), forKey: "extraShares")
    }

    static func share(for path: String, shares: [String: String] = defaults) -> (share: String, rest: String)? {
        let match = shares.keys
            .filter { path == $0 || path.hasPrefix($0 + "/") }
            .max { $0.count < $1.count }
        guard let m = match, let share = shares[m] else { return nil }
        let rest = path == m ? "" : String(path.dropFirst(m.count + 1))
        return (share, rest)
    }

    /// Every candidate share for a path, longest prefix first, so a missing
    /// wide share can fall back to a narrower one that exists.
    static func candidates(for path: String, shares: [String: String] = defaults) -> [(share: String, rest: String)] {
        shares.keys
            .filter { path == $0 || path.hasPrefix($0 + "/") }
            .sorted { $0.count > $1.count }
            .compactMap { m in shares[m].map { ($0, path == m ? "" : String(path.dropFirst(m.count + 1))) } }
    }
}

nonisolated enum MountError: Error, Equatable {
    case noShare(String)
    case failed(String, Int32)

    var message: String {
        switch self {
        case .noShare(let p): String(localized: "Mac mini 没有共享「\(p)」所在的文件夹。请在 Mac mini 的「系统设置 → 通用 → 共享 → 文件共享」里加上它。")
        case .failed(let s, let code): code == Int32(ECANCELED) || code == -128
            ? String(localized: "没有登录 Mac mini 的共享「\(s)」。")
            : String(localized: "连不上 Mac mini 的共享「\(s)」（错误 \(code)）。")
        }
    }
}

/// Mounts the Mac mini's SMB shares with the user's own login (macOS shows
/// its usual sign-in window) and turns server paths into local file URLs.
final class Mounts {
    private let host: String
    /// On the Mac mini itself the big disk is attached here, and macOS does not let a Mac
    /// connect to its own shares: paths are read straight from the disk instead.
    let localRoot: URL?

    init(host: String) {
        self.host = host
        localRoot = Self.isThisMac(host) ? Self.attachedDisk() : nil
    }

    nonisolated static func isThisMac(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if ["localhost", "127.0.0.1", "::1"].contains(h) { return true }
        let me = (Host.current().localizedName ?? "").lowercased().replacingOccurrences(of: " ", with: "-")
        let local = (ProcessInfo.processInfo.hostName.lowercased())
        return h == local || (!me.isEmpty && h == me + ".local")
    }

    /// The attached disk that holds the family's folders: the one with Family/搬家中转 at its top.
    nonisolated static func attachedDisk() -> URL? {
        for v in Volume.all() where v.local {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: v.point.appending(path: Paths.staging).path, isDirectory: &isDir), isDir.boolValue {
                return v.point
            }
        }
        return nil
    }

    /// A local URL for a volume-relative server path, mounting its share if needed.
    func localURL(for path: String) async throws -> URL {
        if let localRoot { return path.isEmpty ? localRoot : localRoot.appending(path: path) }
        let options = ShareMap.candidates(for: path)
        guard !options.isEmpty else { throw MountError.noShare(path) }
        var lastError: MountError = .noShare(path)
        for o in options {
            do {
                let root = try await mountPoint(share: o.share)
                return o.rest.isEmpty ? root : root.appending(path: o.rest)
            } catch let e as MountError { lastError = e }
        }
        throw lastError
    }

    /// Connects a share. With `quietly`, macOS shows no sign-in window: it only works when the
    /// login was saved in the keychain the first time.
    func mountPoint(share: String, quietly: Bool = false) async throws -> URL {
        if let localRoot, let path = ShareMap.defaults.first(where: { $0.value == share })?.key {
            return localRoot.appending(path: path)
        }
        if let m = Self.existingMount(host: host, share: share) { return m }
        let url = URL(string: "smb://\(host)/\(share.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? share)")!
        let host = host
        return try await Task.detached {
            let open = NSMutableDictionary()
            open[kNAUIOptionKey] = quietly ? kNAUIOptionNoUI : kNAUIOptionAllowUI
            var points: Unmanaged<CFArray>?
            let rc = NetFSMountURLSync(url as CFURL, nil, nil, nil, open, nil, &points)
            if rc == 0, let arr = points?.takeRetainedValue() as? [String], let first = arr.first {
                return URL(filePath: first)
            }
            if rc == EEXIST, let m = Mounts.existingMount(host: host, share: share) { return m }
            throw MountError.failed(share, rc)
        }.value
    }

    /// A share of this Mac mini that is connected and answering. Read from the list of mounts
    /// macOS keeps, without touching any of them: a share that stopped answering (after sleep, or
    /// a second copy macOS made of the same share) used to freeze the whole window here.
    nonisolated static func existingMount(host: String, share: String) -> URL? {
        let want = Volume.bare(host)
        return Volume.all()
            .filter { $0.share == share && Volume.bare($0.host ?? "") == want && !Volume.isStuck($0.point) }
            .sorted { $0.point.path.count < $1.point.path.count }
            .first?.point
    }
}

/// One mounted volume as the kernel lists it, read without waiting on the volume itself.
nonisolated struct Volume: Equatable {
    let point: URL
    let local: Bool
    /// For a share: the server and the share name, as it was connected.
    let host: String?
    let share: String?

    static func all() -> [Volume] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        let room = Int(count) + 4
        let list = UnsafeMutablePointer<statfs>.allocate(capacity: room)
        defer { list.deallocate() }
        let got = getfsstat(list, Int32(room * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        guard got > 0 else { return [] }
        return UnsafeBufferPointer(start: list, count: Int(min(got, Int32(room)))).map { fs in
            var fs = fs
            let type = withUnsafeBytes(of: &fs.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let on = withUnsafeBytes(of: &fs.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let from = withUnsafeBytes(of: &fs.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let remote = type == "smbfs" ? share(from) : nil
            return Volume(point: URL(filePath: on, directoryHint: .isDirectory), local: fs.f_flags & UInt32(MNT_LOCAL) != 0,
                          host: remote?.host, share: remote?.share)
        }
    }

    /// "//user@host/share" → host and share, the share name decoded.
    static func share(_ from: String) -> (host: String, share: String)? {
        guard from.hasPrefix("//") else { return nil }
        let rest = from.dropFirst(2)
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let authority = rest[..<slash]
        let host = authority.split(separator: "@").last.map(String.init) ?? ""
        let name = String(rest[rest.index(after: slash)...]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !host.isEmpty, !name.isEmpty else { return nil }
        return (host, name.removingPercentEncoding ?? name)
    }

    static func bare(_ host: String) -> String { host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) }

    // MARK: Shares that stopped answering

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stuck: Set<String> = []

    static func isStuck(_ point: URL) -> Bool { lock.withLock { stuck.contains(point.path) } }

    /// Whether a file on a share answers within `seconds`. One that does not is left alone from
    /// then on; the thread that asked stays with it until macOS gives up on the share.
    static func answers(_ url: URL, within seconds: Double = 2) async -> Bool {
        let point = all().filter { !$0.local && url.path.hasPrefix($0.point.path) }.max { $0.point.path.count < $1.point.path.count }?.point
        let gate = Gate()
        let answered: Bool = await withCheckedContinuation { done in
            Thread.detachNewThread {
                let ok = FileManager.default.isReadableFile(atPath: url.path)
                if gate.first() { done.resume(returning: ok) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                if gate.first() {
                    if let point { _ = lock.withLock { stuck.insert(point.path) } }
                    done.resume(returning: false)
                }
            }
        }
        return answered
    }

    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func first() -> Bool { lock.withLock { defer { done = true }; return !done } }
    }
}
