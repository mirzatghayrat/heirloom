import Foundation

/// How sizes, counts and times are written throughout the app.
enum Format {
    /// Joins parts of one sentence: "，" in Chinese, ", " in English.
    static let comma = String(localized: "，")
    /// Joins the items of a list: "、" in Chinese, ", " in English.
    static let listComma = String(localized: "、")
    /// "274 GB", "44.8 GB", "512 MB": three significant digits at most, decimal units like the Finder.
    static func size(_ bytes: UInt64) -> String {
        let parts = sizeParts(bytes)
        return "\(parts.number) \(parts.unit)"
    }

    static func sizeParts(_ bytes: UInt64) -> (number: String, unit: String) {
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(bytes) / 1000
        var unit = 0
        while value >= 999.5, unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        if bytes < 1000 { return ("\(bytes)", "B") }
        let number: String
        if value >= 99.95 {
            number = String(format: "%.0f", value)
        } else if value >= 9.995 {
            number = String(format: "%.1f", value)
        } else {
            number = String(format: unit == 0 ? "%.0f" : "%.1f", value)
        }
        return (number, units[unit])
    }

    static func count(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic))
    }

    /// "12月18日", "2018年7月3日" or "12月14日至16日", in the app's language; with the year when it is not this one.
    static func days(_ first: PhotoDay, _ last: PhotoDay) -> String {
        if last.year == PhotoDay.unknownYear { return String(localized: "没有日期") }
        let formatter = DateIntervalFormatter()
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "zh-Hans")
        formatter.dateTemplate = first.year == PhotoDay.today.year ? "MMMd" : "yMMMd"
        return formatter.string(from: first.date, to: last.date)
    }

    /// "0:32", "1:04:09".
    static func clock(_ s: Int) -> String {
        s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func percent(_ fraction: Double) -> String {
        if fraction < 0.001 { return "<0.1%" }
        return fraction < 0.1 ? String(format: "%.1f%%", fraction * 100) : String(format: "%.0f%%", fraction * 100)
    }

    /// "刚刚扫描", "3 分钟前扫描".
    static func scanned(_ date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return String(localized: "刚刚扫描") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        // In the app's own language, so the sentence is not half one language, half another.
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "zh-Hans")
        return String(localized: "\(formatter.localizedString(for: date, relativeTo: Date()))扫描")
    }

    /// Hours a disk has run, as days or years: 1079 → "45 天".
    static func hours(_ h: Int) -> String {
        let days = h / 24
        if days < 1 { return String(localized: "\(h) 小时") }
        if days < 365 { return String(localized: "\(days) 天") }
        return String(format: String(localized: "%.1f 年"), Double(days) / 365)
    }

    /// "3 天前", in the app's language.
    static func relative(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        f.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "zh-Hans")
        return f.localizedString(for: date, relativeTo: .now)
    }
}
