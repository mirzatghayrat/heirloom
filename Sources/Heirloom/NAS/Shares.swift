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
        case .noShare(let p): "Mac mini 没有共享「\(p)」所在的文件夹。请在 Mac mini 的「系统设置 → 通用 → 共享 → 文件共享」里加上它。"
        case .failed(let s, let code): code == Int32(ECANCELED) || code == -128
            ? "没有登录 Mac mini 的共享「\(s)」。"
            : "连不上 Mac mini 的共享「\(s)」（错误 \(code)）。"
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
        let keys: [URLResourceKey] = [.volumeIsLocalKey]
        for v in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [] {
            guard (try? v.resourceValues(forKeys: Set(keys)).volumeIsLocal) == true else { continue }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: v.appending(path: Paths.staging).path, isDirectory: &isDir), isDir.boolValue {
                return v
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

    nonisolated static func existingMount(host: String, share: String) -> URL? {
        let keys: [URLResourceKey] = [.volumeURLForRemountingKey]
        for v in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [] {
            guard let r = try? v.resourceValues(forKeys: Set(keys)).volumeURLForRemounting,
                  r.scheme == "smb", r.host?.lowercased() == host.lowercased() else { continue }
            let s = r.path.removingPercentEncoding.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
            if s == share { return v }
        }
        return nil
    }
}
