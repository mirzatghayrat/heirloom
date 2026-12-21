import Foundation

enum Fmt {
    /// Decimal units, like disk makers and Finder use ("22 TB").
    static func bytes(_ b: Double?) -> String {
        guard let b, b.isFinite else { return "—" }
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var v = max(0, b), i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        let s: String
        if i == 0 || v >= 100 { s = String(format: "%.0f", v) }
        else if v >= 10 { s = String(format: "%.1f", v) }
        else { s = String(format: "%.2f", v) }
        return "\(trim(s)) \(units[i])"
    }

    static func rate(_ bps: Double?) -> String {
        guard let bps else { return "—" }
        return bytes(bps) + "/s"
    }

    static func count(_ n: Int?) -> String {
        guard let n else { return "—" }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    static func percent(_ p: Double?) -> String {
        guard let p else { return "—" }
        let v = p * 100
        return v < 1 && v > 0 ? String(format: "%.1f%%", v) : String(format: "%.0f%%", v)
    }

    static func clock(_ d: Date?) -> String {
        guard let d else { return "—" }
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "M月d日 HH:mm"
        return f.string(from: d)
    }

    /// "刚刚", "3 小时前", "2 天前".
    static func ago(_ d: Date?, now: Date = .now) -> String {
        guard let d else { return "—" }
        let s = now.timeIntervalSince(d)
        if s < 120 { return String(localized: "刚刚") }
        if s < 3600 { return String(localized: "\(Int(s / 60)) 分钟前") }
        if s < 86400 { return String(localized: "\(Int(s / 3600)) 小时前") }
        return String(localized: "\(Int(s / 86400)) 天前")
    }

    private static func trim(_ s: String) -> String {
        guard s.contains(".") else { return s }
        var t = s
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t
    }
}
