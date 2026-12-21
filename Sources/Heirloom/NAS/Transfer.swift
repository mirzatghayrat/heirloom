import CryptoKit
import Foundation

/// Copies dragged-in files into Drop-off on the Mac mini and proves each copy.
///
/// Rules (the owner deletes the originals afterwards, so the disk copy may be
/// the only one): copy under a temporary name, then rename without ever
/// replacing an existing file; same name with the same content counts as
/// already there; then the Mac mini hashes the bytes on its disk and only a
/// match counts as verified. Every failure is listed, and a report is saved.
@Observable final class TransferQueue {
    private(set) var report: BatchReport?
    private(set) var isRunning = false
    private(set) var phase = ""
    private(set) var totalBytes: Int64 = 0
    private(set) var doneBytes: Int64 = 0
    private(set) var reportURL: URL?
    var panelOpen = false

    var progress: Double { totalBytes > 0 ? min(1, Double(doneBytes) / Double(totalBytes)) : 0 }

    private var waiting: [[URL]] = []
    var onFinished: (() -> Void)?

    func add(_ urls: [URL], client: HeirloomClient, mounts: Mounts) {
        guard !urls.isEmpty else { return }
        waiting.append(urls)
        panelOpen = true
        guard !isRunning else { return }
        Task { await drain(client: client, mounts: mounts) }
    }

    private func drain(client: HeirloomClient, mounts: Mounts) async {
        isRunning = true
        // Keep the Mac from dozing off mid-copy (closing the lid still sleeps it).
        let awake = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying files to the Mac mini")
        defer { isRunning = false; phase = ""; ProcessInfo.processInfo.endActivity(awake) }
        while !waiting.isEmpty {
            let urls = waiting.removeFirst()
            await run(urls, client: client, mounts: mounts)
            onFinished?()
        }
    }

    // MARK: - One batch

    private struct Job { let local: URL; let size: Int64; let dir: [String]; let name: String }

    private func run(_ urls: [URL], client: HeirloomClient, mounts: Mounts) async {
        var rep = BatchReport()
        report = rep
        reportURL = nil
        phase = String(localized: "正在连接 Mac mini 的共享…")

        let jobs = Self.plan(urls, failures: &rep.files)
        totalBytes = jobs.reduce(0) { $0 + $1.size }
        doneBytes = 0

        let root: URL
        do { root = try await mounts.localURL(for: Paths.dropOff) }
        catch {
            let why = (error as? MountError)?.message ?? "连不上 Mac mini 的共享"
            rep.files += jobs.map { FileResult(local: $0.local, remote: Paths.dropOff, outcome: .failed(why)) }
            finish(rep); return
        }

        var taken: [URL: Set<String>] = [:]
        var pending: [(index: Int, hash: String)] = []   // copied, waiting for the Mac mini's hash

        for job in jobs {
            phase = String(localized: "正在拷贝 \(job.name)")
            let remoteDirPath = ([Paths.dropOff] + job.dir).joined(separator: "/")
            var result = FileResult(local: job.local, remote: Paths.join(remoteDirPath, job.name), outcome: .failed(String(localized: "没拷")))
            do {
                let dirURL = try Self.ensureDir(root: root, components: job.dir)
                var names = taken[dirURL] ?? Set((try? FileManager.default.contentsOfDirectory(atPath: dirURL.path)) ?? [])
                let localHash = try await Self.sha256(job.local)

                var name = job.name
                if names.contains(name) {
                    let existing = dirURL.appending(path: name)
                    let sameSize = (try? existing.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) == job.size } ?? false
                    if sameSize, let h = try? await client.hashes([result.remote])[result.remote], h == localHash {
                        result.outcome = .alreadyThere
                        rep.files.append(result); report = rep
                        doneBytes += job.size
                        continue
                    }
                    name = ConflictRule.freeName(name, taken: names)
                }
                let finalURL = try await Self.copy(job.local, into: dirURL, as: name, taken: &names)
                taken[dirURL] = names
                result = FileResult(local: job.local, remote: Paths.join(remoteDirPath, finalURL.lastPathComponent), outcome: .failed(String(localized: "还没核对")))
                rep.files.append(result)
                pending.append((rep.files.count - 1, localHash))
            } catch {
                result.outcome = .failed(Self.plain(error))
                rep.files.append(result)
            }
            doneBytes += job.size
            report = rep
        }

        // Ask the Mac mini to hash what landed; it may need a moment to see new files.
        phase = String(localized: "正在核对…")
        var left = pending
        for wait in [0, 3, 8, 20] {
            if left.isEmpty { break }
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            var still: [(index: Int, hash: String)] = []
            for chunk in stride(from: 0, to: left.count, by: 40).map({ Array(left[$0..<min($0 + 40, left.count)]) }) {
                let paths = chunk.map { rep.files[$0.index].remote }
                let got: [String: String?]
                do { got = try await client.hashes(paths) }
                catch {
                    for item in chunk { rep.files[item.index].outcome = .failed(Self.plain(error)) }
                    if case HeirloomError.featureMissing = error { left = []; break }
                    still += chunk; continue
                }
                for item in chunk {
                    let o = Verify.outcome(localHash: item.hash, remoteHash: got[rep.files[item.index].remote] ?? nil)
                    rep.files[item.index].outcome = o
                    if case .failed = o, (got[rep.files[item.index].remote] ?? nil) == nil { still.append(item) }
                }
                report = rep
            }
            left = still
        }
        finish(rep)
    }

    private func finish(_ rep: BatchReport) {
        report = rep
        reportURL = Self.save(rep)
    }

    // MARK: - Helpers (off the main thread where they touch the disk)

    /// Expands dropped folders into files. Symlinks and unreadable items become failures.
    private static func plan(_ urls: [URL], failures: inout [FileResult]) -> [Job] {
        var jobs: [Job] = []
        let fm = FileManager.default
        for url in urls {
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            if v?.isSymbolicLink == true {
                failures.append(FileResult(local: url, remote: Paths.dropOff, outcome: .failed(String(localized: "这是替身/符号链接，没有拷"))))
            } else if v?.isDirectory == true {
                let top = url.lastPathComponent
                let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
                for case let f as URL in fm.enumerator(at: url, includingPropertiesForKeys: keys) ?? FileManager.DirectoryEnumerator() {
                    guard let fv = try? f.resourceValues(forKeys: Set(keys)), fv.isDirectory != true else { continue }
                    if f.lastPathComponent == ".DS_Store" { continue }
                    let rel = f.path(percentEncoded: false).dropFirst(url.path(percentEncoded: false).count)
                        .split(separator: "/").map(String.init)
                    if fv.isSymbolicLink == true {
                        failures.append(FileResult(local: f, remote: Paths.dropOff, outcome: .failed(String(localized: "这是替身/符号链接，没有拷"))))
                        continue
                    }
                    jobs.append(Job(local: f, size: Int64(fv.fileSize ?? 0), dir: [top] + rel.dropLast(), name: rel.last ?? f.lastPathComponent))
                }
            } else if v != nil {
                jobs.append(Job(local: url, size: Int64(v?.fileSize ?? 0), dir: [], name: url.lastPathComponent))
            } else {
                failures.append(FileResult(local: url, remote: Paths.dropOff, outcome: .failed(String(localized: "读不到这个文件"))))
            }
        }
        return jobs
    }

    /// Creates missing folders; an existing folder is reused (merged into), never replaced.
    private static func ensureDir(root: URL, components: [String]) throws -> URL {
        var u = root
        for c in components {
            u = u.appending(path: c, directoryHint: .isDirectory)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir) {
                if !isDir.boolValue { throw TransferError(String(localized: "Drop-off 里已经有一个叫「\(c)」的文件，和文件夹同名")) }
            } else {
                try FileManager.default.createDirectory(at: u, withIntermediateDirectories: false)
            }
        }
        return u
    }

    /// Copies under a temporary hidden name, then renames to a free name.
    /// `moveItem` refuses to replace an existing file, so a race cannot overwrite.
    private static func copy(_ src: URL, into dir: URL, as name: String, taken: inout Set<String>) async throws -> URL {
        let temp = dir.appending(path: ".\(name).\(UUID().uuidString.prefix(8)).heirloom-partial")
        do { try await Task.detached { try FileManager.default.copyItem(at: src, to: temp) }.value }
        catch { try? FileManager.default.removeItem(at: temp); throw error }   // only our own half-copied file
        var target = name
        for _ in 0..<50 {
            let dst = dir.appending(path: target)
            do {
                try FileManager.default.moveItem(at: temp, to: dst)
                taken.insert(target)
                return dst
            } catch CocoaError.fileWriteFileExists {
                taken.insert(target)
                target = ConflictRule.freeName(name, taken: taken)
            }
        }
        try? FileManager.default.removeItem(at: temp)   // our own temporary file
        throw TransferError(String(localized: "找不到不重名的名字"))
    }

    nonisolated static func sha256(_ url: URL) async throws -> String {
        try await Task.detached {
            let h = try FileHandle(forReadingFrom: url)
            defer { try? h.close() }
            var hasher = SHA256()
            while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    private static func save(_ rep: BatchReport) -> URL? {
        let dir = URL.applicationSupportDirectory.appending(path: "Heirloom/Transfers", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HHmmss"
        let url = dir.appending(path: "\(f.string(from: rep.started)).txt")
        return (try? rep.text.write(to: url, atomically: true, encoding: .utf8)) != nil ? url : nil
    }

    private static func plain(_ e: Error) -> String {
        if let t = e as? TransferError { return t.message }
        if let h = e as? HeirloomError { return h.title }
        if let m = e as? MountError { return m.message }
        let ns = e as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError { return String(localized: "盘满了") }
        return ns.localizedDescription
    }
}

struct TransferError: Error { let message: String; init(_ m: String) { message = m } }
