import Foundation

/// The decisions behind Drop-off, kept free of I/O so they can be tested.
nonisolated enum ConflictRule {
    /// A name that is not in `taken`, Finder style: `a.jpg` → `a (2).jpg`,
    /// folder `DJI` → `DJI (2)`. Never returns a taken name.
    static func freeName(_ name: String, taken: Set<String>, isDir: Bool = false) -> String {
        guard taken.contains(name) else { return name }
        let ext = isDir ? "" : (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) (\(n))" : "\(stem) (\(n)).\(ext)"
            if !taken.contains(candidate) { return candidate }
            n += 1
        }
    }
}

nonisolated enum FileOutcome: Equatable, Sendable {
    case verified          // copied, and the copy on the disk matches the original
    case alreadyThere      // a file with the same name and the same content was already there
    case failed(String)    // reason, in plain words

    var isGood: Bool { self == .verified || self == .alreadyThere }
}

nonisolated enum Verify {
    static func outcome(localHash: String, remoteHash: String?) -> FileOutcome {
        guard let r = remoteHash else { return .failed(String(localized: "Mac mini 上读不到拷过去的文件")) }
        return r.lowercased() == localHash.lowercased() ? .verified : .failed(String(localized: "拷过去的文件和原件不一致"))
    }
}

nonisolated struct FileResult: Sendable {
    let local: URL
    let remote: String      // volume-relative path on the Mac mini
    var outcome: FileOutcome
}

nonisolated struct BatchReport: Sendable {
    var started = Date.now
    var files: [FileResult] = []

    var failures: [FileResult] { files.filter { !$0.outcome.isGood } }
    /// True only when there is at least one file and every file is on the disk, verified.
    var safeToDeleteOriginals: Bool { !files.isEmpty && failures.isEmpty }

    var text: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var lines = [String(localized: "Heirloom Drop-off 报告 \(f.string(from: started))"),
                     String(localized: "共 \(files.count) 个文件，失败 \(failures.count) 个。"),
                     safeToDeleteOriginals ? String(localized: "全部核对通过，可以删除原件。") : String(localized: "有文件没通过核对，先不要删除这些原件。"), ""]
        for r in files {
            let tag: String
            switch r.outcome {
            case .verified: tag = String(localized: "已核对")
            case .alreadyThere: tag = String(localized: "盘上已有相同文件")
            case .failed(let why): tag = String(localized: "失败：\(why)")
            }
            lines.append("[\(tag)] \(r.local.path(percentEncoded: false)) → \(r.remote)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
