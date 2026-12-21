import Foundation

/// One video on the disk, as the Mac mini's service lists it.
struct MediaFile: Identifiable, Hashable, Sendable {
    enum Copy: Equatable, Hashable, Sendable { case none, waiting, preparing(Double?), ready, failed }

    let id: String
    let path: String
    let bytes: Int64
    let taken: PhotoDay?
    var seconds: Double?
    var width: Int?
    var height: Int?
    /// Whether macOS plays it as it is; nil while the Mac mini has not looked yet.
    var direct: Bool?
    /// The copy the Mac mini makes of a film macOS cannot play.
    var copy: Copy = .none

    init(id: String, path: String, bytes: Int64, taken: PhotoDay? = nil, seconds: Double? = nil, width: Int? = nil, height: Int? = nil,
         direct: Bool? = true, copy: Copy = .none) {
        (self.id, self.path, self.bytes, self.taken, self.seconds) = (id, path, bytes, taken, seconds)
        (self.width, self.height, self.direct, self.copy) = (width, height, direct, copy)
    }

    /// Nil for anything without a proper id: it becomes part of an address.
    init?(_ j: JSON) {
        guard let id = j["id"].string, (8...64).contains(id.count), id.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let path = j["path"].string.map(FolderDesk.clean), !path.isEmpty else { return nil }
        func number(_ key: String) -> Double? { j[key].double.flatMap { $0.isFinite && $0 > 0 && $0 < 1e12 ? $0 : nil } }
        self.init(id: id, path: path, bytes: Int64(min(max(j["bytes"].double ?? 0, 0), 1e17)),
                  taken: j["taken"].string.flatMap { PhotoDay($0) }, seconds: number("seconds"),
                  width: number("width").map { Int($0) }, height: number("height").map { Int($0) },
                  direct: j["play"].string.map { $0 == "direct" }, copy: Self.copy(j))
    }

    static func copy(_ j: JSON) -> Copy {
        switch j["state"].string {
        case "waiting": .waiting
        case "preparing": .preparing(j["progress"].double.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil })
        case "ready": .ready
        case "failed": .failed
        default: .none
        }
    }

    var name: String { FolderDesk.name(path) }
    var folders: [String] { path.split(separator: "/").dropLast().map(String.init) }
    var picturePath: String { "/api/v1/media/\(id)/thumbnail" }
    var videoPath: String { "/api/v1/media/\(id)/video" }
    var preparePath: String { "/api/v1/media/\(id)/prepare" }
    /// Ready to be played right now. Until the Mac mini has looked inside, the ending says.
    var plays: Bool { copy == .ready || (direct ?? ["mp4", "mov", "m4v"].contains(ending)) }
    var ending: String { (name as NSString).pathExtension.lowercased() }
    var length: String? { seconds.map { Format.clock(Int($0.rounded())) } }
}

/// A film, a series, a course, or the videos of one camera in one year: what one picture on
/// the page stands for.
struct MediaSet: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case home, film, show, course, other }
    let kind: Kind
    let title: String
    let year: Int?
    var files: [MediaFile]
    var id: String { "\(kind.rawValue)/\(title)/\(year ?? 0)" }
    /// Not the first seconds of testing the camera, when there is something longer.
    var cover: MediaFile { files.first { $0.seconds ?? 0 >= 20 } ?? files.max { $0.bytes < $1.bytes } ?? files[0] }
    var name: String { year.map { "\(title) \($0)" } ?? title }
    var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    /// When the newest of the family's own was filmed.
    var latest: PhotoDay?
}

/// Sorts the videos of the disk by their names, their folders and their length. Everything
/// lands somewhere: what fits nowhere is listed as other videos.
enum MediaRules {
    private static let early = PhotoDay(0, 1, 1)

    static func sort(_ files: [MediaFile]) -> [MediaSet] {
        var sets: [String: MediaSet] = [:]
        var order: [String] = []
        for file in single(files) where !file.name.hasPrefix(".") {
            let (kind, title, year) = place(file)
            let new = MediaSet(kind: kind, title: title, year: year, files: [file])
            if sets[new.id] == nil { sets[new.id] = new; order.append(new.id) } else { sets[new.id]?.files.append(file) }
        }
        return order.compactMap { sets[$0] }.map { set in
            var set = set
            let days = set.kind == .home ? Dictionary(set.files.map { ($0.id, day($0) ?? early) }, uniquingKeysWith: { a, _ in a }) : [:]
            set.latest = days.values.max().flatMap { $0 == early ? nil : $0 }
            set.files.sort { a, b in
                if let one = days[a.id], let two = days[b.id], one != two { return one < two }
                if set.kind == .show, let one = episode(a.name), let two = episode(b.name), one != two { return one < two }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            return set
        }.sorted { a, b in
            if a.kind == .home, b.kind == .home, a.latest != b.latest { return a.latest ?? early > b.latest ?? early }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    /// The same video kept in several folders, or downloaded again as "name(1)", once. The
    /// copies are told by their name and exact size.
    static func single(_ files: [MediaFile]) -> [MediaFile] {
        var best: [String: MediaFile] = [:]
        func rank(_ file: MediaFile) -> (Int, Int, String) { (file.name == plain(file.name) ? 0 : 1, file.path.count, file.path) }
        for file in files {
            let key = "\(plain(file.name).lowercased())\n\(file.bytes)"
            if let known = best[key], rank(known) <= rank(file) { continue }
            best[key] = file
        }
        let kept = Set(best.values.map(\.id))
        return files.filter { kept.contains($0.id) }
    }

    /// "a film(1).mkv" is "a film.mkv" saved a second time.
    static func plain(_ name: String) -> String { secondCopy.removed(from: name) }
    private static let secondCopy = Pattern(#"\s?\(\d{1,2}\)(?=\.[A-Za-z0-9]+$)"#)

    static func place(_ file: MediaFile) -> (kind: MediaSet.Kind, title: String, year: Int?) {
        let stem = (plain(file.name) as NSString).deletingPathExtension
        // An old computer put away whole is one thing, not a hundred project folders.
        if let computer = file.folders.first(where: { $0.hasSuffix("归档") }) { return (.other, tidy(computer), nil) }
        if let course = file.folders.last(where: course.matches) { return (.course, courseTitle(course), nil) }
        if isProject(file) { return (.other, folderTitle(file), nil) }
        if episode(stem) != nil { return (.show, showTitle(file, stem), nil) }
        if let camera = camera(stem) ?? (file.folders.dropFirst(2).contains(where: family.matches) ? "" : nil), !isFilm(file, stem, marksOnly: true) {
            if let event = file.folders.last(where: event.matches) {
                return (.home, tidy(Pattern(#"_?\d{6,8}$"#).removed(from: event)), nil)
            }
            return (.home, camera.isEmpty ? String(localized: "手机和相机") : camera, day(file)?.year)
        }
        if isFilm(file, stem, marksOnly: false) { let film = filmTitle(stem); return (.film, film.title, film.year) }
        return (.other, folderTitle(file), nil)
    }

    // MARK: What it is

    /// Season and episode: "S01E05", "第3集".
    static func episode(_ name: String) -> Int? {
        if let found = western.first(in: name) { return (Int(found[1]) ?? 0) * 1000 + (Int(found[2]) ?? 0) }
        if let found = chinese.first(in: name) { return 1000 + (Int(found[1]) ?? 0) }
        return nil
    }
    private static let western = Pattern(#"(?i)(?<![a-z])s(\d{1,2})\s?\.?e(\d{1,3})(?!\d)"#)
    private static let chinese = Pattern(#"第\s?(\d{1,3})\s?集"#)

    private static let course = Pattern(#"课|教程|讲座|(?i)(?<![a-z])(course|lesson|tutorial)s?(?![a-z])"#)
    private static let event = Pattern(#"婚礼|生日|毕业|旅行|(?i)wedding|birthday|vlog|(?<![a-z])trip(?![a-z])|['’‘]s(?![a-z])"#)
    private static let family = Pattern(#"婚礼|照片|相册|图片|家庭|(?i)^(\d{3}CANON.*|.*DCIM.*|DJI.*|camera|iphone.*|saved pictures|.*(?<![a-z])photos?)$"#)

    /// Which camera or phone gives its files such names; nil when none does, empty for one
    /// that cannot be told.
    static func camera(_ stem: String) -> String? {
        for (pattern, name) in cameras where pattern.matches(stem) { return name }
        return nil
    }
    private static let cameras: [(Pattern, String)] = [
        (Pattern(#"^DJI_"#), "DJI"), (Pattern(#"^MVI_\d{3}"#), String(localized: "佳能相机")),
        (Pattern(#"^(GOPR|GX|GH|GP)\d{4}"#), "GoPro"), (Pattern(#"^(IMG_E?\d{3}|\d{8}T\d{6}_iPhone)"#), "iPhone"),
        (Pattern(#"^(SAM_\d{3}|\d{8}_\d{6})"#), String(localized: "三星手机和相机")),
        (Pattern(#"(?i)^(\d{8}T\d{6}_|VID_?\d{6}|video-\d{4}|DSC|MOV_?\d|P\d{6}|C\d{4}$|[A-Z]{4}\d{4}$|FullSizeRender|trim\.|wx_camera|mmexport)"#), ""),
    ]

    /// What people make on a computer rather than film or watch: app projects, screen recordings.
    private static func isProject(_ file: MediaFile) -> Bool {
        file.folders.contains { $0.hasSuffix(".imovielibrary") || projects.matches($0) } || recording.matches(file.name)
    }
    private static let projects = Pattern(#"(?i)^(CapCut|JianyingPro|User Data|Projects|Captures|Cache|review|Screen Recordings?)$"#)
    private static let recording = Pattern(#"(?i)^(Screen Recording|屏幕录制|录屏)"#)

    private static let marks = Pattern(#"(?i)(?<![a-z0-9])(2160p|1080[pi]|720p|480p|4k|bd|bdrip|bluray|blu-ray|web-?dl|webrip|hdtv|hdrip|dvdrip|x26[45]|h\.?26[45]|hevc|remux|hd)(?![a-z])|中英|[中双]字|双语字幕|高清|国语|粤语|电影天堂|阳光电影|迅雷下载"#)
    private static let shelves = Pattern(#"迅雷下载|电影|影视|(?i)^(movies|films)$"#)

    static func isFilm(_ file: MediaFile, _ stem: String, marksOnly: Bool) -> Bool {
        // Shorter than that is a clip, whatever its name says.
        if let seconds = file.seconds { guard seconds >= 40 * 60 else { return false } } else { guard file.bytes >= 300_000_000 else { return false } }
        if marks.matches(stem) { return true }
        if marksOnly { return false }
        return ["mkv", "rmvb", "rm"].contains((file.name as NSString).pathExtension.lowercased()) || file.folders.contains(where: shelves.matches)
    }

    // MARK: What to call it

    /// "阳光电影example.com.片名.2023.BD.1080P.中英双字" is 片名, 2023.
    static func filmTitle(_ stem: String) -> (title: String, year: Int?) {
        var text = site.removed(from: advert.removed(from: stem))
        let year = year.last(in: text).flatMap { Int($0[1]) }
        if let named = quoted.first(in: text) { return (tidy(named[1]), year) }
        if let cut = marks.range(in: text), cut.lowerBound > text.startIndex { text = String(text[..<cut.lowerBound]) }
        if let year, let at = text.range(of: String(year), options: .backwards), at.lowerBound > text.startIndex { text = String(text[..<at.lowerBound]) }
        let title = tidy(text)
        return (title.isEmpty ? stem : title, year)
    }
    private static let advert = Pattern(#"(?i)[\[【][^\]】]*(www|\.com|\.cc|\.net|\.org|公众号|下载|电影)[^\]】]*[\]】]"#)
    private static let site = Pattern(#"(?i)^.*?(?:[a-z0-9-]+\.)+(?:com|net|org|cc|cn|tv|me)[.\s_-]+"#)
    private static let year = Pattern(#"(?<!\d)(19[3-9]\d|20[0-4]\d)(?![\dpPiI])"#)
    private static let quoted = Pattern(#"《([^》]+)》"#)

    private static func showTitle(_ file: MediaFile, _ stem: String) -> String {
        // "绝命毒师 (2008)/Season 1/…": the folder above the season has the name.
        if file.folders.last.map(season.matches) == true, let above = file.folders.last(where: { !season.matches($0) && !general.matches($0) }) { return bare(above) }
        let before = (western.range(in: stem) ?? chinese.range(in: stem)).map { String(stem[..<$0.lowerBound]) } ?? stem
        let title = bare(site.removed(from: advert.removed(from: before)))
        // "some.series." and "Some.Series." are one.
        return title.isEmpty ? bare(file.folders.last ?? stem) : title == title.lowercased() ? title.capitalized : title
    }
    private static let season = Pattern(#"(?i)^(season\s?\d+|s\d{1,2}|第.{1,3}季)$"#)
    private static let general = Pattern(#"(?i)^(迅雷下载|downloads?|movies|films|电视剧|剧集|影音)$"#)

    private static func bare(_ name: String) -> String { tidy(Pattern(#"[（(]\s?(19|20)\d\d\s?[)）]"#).removed(from: name)) }
    private static func courseTitle(_ folder: String) -> String { tidy(Pattern(#"\s*\d+\s?课.*$"#).removed(from: folder)) }

    private static func folderTitle(_ file: MediaFile) -> String {
        if let library = file.folders.first(where: { $0.hasSuffix(".imovielibrary") }) { return tidy((library as NSString).deletingPathExtension) }
        return file.folders.last.map { tidy($0) } ?? String(localized: "其他")
    }

    /// Dots and underscores as spaces, nothing left hanging at the ends.
    static func tidy(_ text: String) -> String {
        let spaced = text.replacingOccurrences(of: #"[._\s]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s*[\[\]【】]\s*"#, with: " ", options: .regularExpression)
        let cut = spaced.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "-–—[]【】()（）,，")))
        return cut.isEmpty ? text : cut
    }

    /// What one video is called inside its set.
    static func label(_ file: MediaFile, in kind: MediaSet.Kind) -> String {
        let stem = (plain(file.name) as NSString).deletingPathExtension
        switch kind {
        case .show:
            guard let code = episode(stem) else { return tidy(stem) }
            return String(localized: "第 \(code / 1000) 季 第 \(code % 1000) 集")
        case .home:
            // A name somebody gave says more than a day; a camera's number says less.
            if camera(stem) != nil, let day = day(file) { return Format.days(day, day) }
            return tidy(stem)
        case .film: return filmTitle(stem).title
        case .course, .other: return tidy(advert.removed(from: stem))
        }
    }

    // MARK: When

    /// The day in the file itself, else the one in its name or in its folder's.
    static func day(_ file: MediaFile) -> PhotoDay? {
        if let day = file.taken, sensible(day) { return day }
        if let day = dated(file.name) { return day }
        for folder in file.folders.reversed() { if let day = dated(folder) { return day } }
        return nil
    }

    /// "DJI_20241115094647", "2018-09-20", "100CANON_202402".
    static func dated(_ text: String) -> PhotoDay? {
        guard let found = moment.first(in: text) ?? date.first(in: text), let year = Int(found[1]), let month = Int(found[2]) else { return nil }
        let day = PhotoDay(year, month, Int(found[3]) ?? 1)
        return sensible(day) ? day : nil
    }
    private static let moment = Pattern(#"(?<!\d)(20[0-4]\d)(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])\d{6}(?!\d)"#)
    private static let date = Pattern(#"(?<!\d)(19[89]\d|20[0-4]\d)[-_.]?(0[1-9]|1[0-2])(?:[-_.]?(0[1-9]|[12]\d|3[01]))?(?!\d)"#)

    /// Clocks that were never set say 1970 or 1904, and nothing was filmed next year.
    private static func sensible(_ day: PhotoDay) -> Bool { day.year >= 1990 && day.year <= PhotoDay.today.year + 1 }
}

/// A regular expression, made once. Swift's own cannot look at what comes before a match.
struct Pattern: @unchecked Sendable {
    private let rule: NSRegularExpression
    init(_ text: String) { rule = try! NSRegularExpression(pattern: text) }

    private func all(_ text: String) -> NSRange { NSRange(text.startIndex..., in: text) }
    func matches(_ text: String) -> Bool { rule.firstMatch(in: text, range: all(text)) != nil }
    func range(in text: String) -> Range<String.Index>? { rule.firstMatch(in: text, range: all(text)).flatMap { Range($0.range, in: text) } }
    /// The match and its groups; a group that took no part is empty.
    func first(in text: String) -> [String]? { rule.firstMatch(in: text, range: all(text)).map { groups($0, text) } }
    func last(in text: String) -> [String]? { rule.matches(in: text, range: all(text)).last.map { groups($0, text) } }
    func removed(from text: String) -> String { rule.stringByReplacingMatches(in: text, range: all(text), withTemplate: "") }
    private func groups(_ match: NSTextCheckingResult, _ text: String) -> [String] {
        (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
}
