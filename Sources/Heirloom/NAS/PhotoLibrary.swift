import Foundation

/// A day as the camera wrote it down, without a time zone: a photo taken in the evening
/// abroad stays on that evening.
struct PhotoDay: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    init(_ year: Int, _ month: Int, _ day: Int) { (self.year, self.month, self.day) = (year, month, day) }

    /// From "2026-12-18…"; nil for anything else.
    init?(_ text: String) {
        let parts = text.prefix(10).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        self.init(year, month, day)
    }

    static func < (a: PhotoDay, b: PhotoDay) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    /// Noon of that day here, for writing it the way the user's language does.
    var date: Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    /// Clocks that were never set start here; such a photo has no day of its own.
    static let unknownYear = 1970

    static var today: PhotoDay {
        let now = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        return PhotoDay(now.year ?? 2000, now.month ?? 1, now.day ?? 1)
    }
}

/// One photo or video in Immich, as the Mac mini's service lists it.
struct LibraryPhoto: Identifiable, Hashable, Sendable {
    let id: String
    let isVideo: Bool
    let day: PhotoDay
    /// "16:05"; empty when unknown.
    let time: String
    /// Width divided by height.
    let ratio: Double
    let seconds: Int?
    let place: String?

    init(id: String, isVideo: Bool = false, day: PhotoDay, time: String = "", ratio: Double = 1.5, seconds: Int? = nil, place: String? = nil) {
        (self.id, self.isVideo, self.day, self.time) = (id, isVideo, day, time)
        (self.ratio, self.seconds, self.place) = (ratio, seconds, place)
    }

    /// Nil for anything without a proper id or day: the id becomes part of an address.
    init?(_ j: JSON) {
        guard let uuid = j["id"].string.flatMap(UUID.init(uuidString:)),
              let taken = j["taken_at"].string, let day = PhotoDay(taken) else { return nil }
        let ratio = j["ratio"].double ?? 0, clock = taken.dropFirst(11).prefix(5)
        self.init(id: uuid.uuidString.lowercased(), isVideo: j["type"].string == "VIDEO", day: day,
                  time: clock.count == 5 ? String(clock) : "",
                  ratio: ratio.isFinite && ratio > 0 ? ratio : 1.5,
                  seconds: j["duration_ms"].double.flatMap { $0.isFinite && $0 > 0 && $0 < 1e9 ? Int(($0 / 1000).rounded()) : nil },
                  place: j["place"].string.flatMap { $0.isEmpty ? nil : $0 })
    }

    static func list(_ j: JSON) -> [LibraryPhoto] {
        var seen = Set<String>()
        return j["items"].array.compactMap(LibraryPhoto.init).filter { seen.insert($0.id).inserted }
    }

    enum Size: String { case small = "thumbnail", large = "preview" }
    func picturePath(_ size: Size) -> String { "/api/v1/photos/assets/\(id)/thumbnail?size=\(size.rawValue)" }
    var videoPath: String { "/api/v1/photos/assets/\(id)/video" }

    /// "0:32", "1:04:09".
    var length: String? { seconds.map(Format.clock) }
}

/// How many photos a month holds; the whole library is listed this way first.
struct PhotoMonth: Hashable, Sendable {
    /// "2026-12", as the service names it.
    let key: String
    let year: Int
    let count: Int

    init?(_ j: JSON) {
        guard let key = j["month"].string, key.count == 7, let day = PhotoDay(key + "-01"), let count = j["count"].int, count > 0 else { return nil }
        (self.key, self.year, self.count) = (key, day.year, count)
    }
}

/// The photos of this day in one earlier year.
struct PhotoYearAgo: Hashable, Sendable {
    let year: Int
    let count: Int
    let photos: [LibraryPhoto]

    init?(_ j: JSON) {
        photos = LibraryPhoto.list(j)
        guard let year = j["year"].int, !photos.isEmpty else { return nil }
        self.year = year
        count = max(j["count"].int ?? 0, photos.count)
    }

    init(year: Int, count: Int, photos: [LibraryPhoto]) { (self.year, self.count, self.photos) = (year, count, photos) }
}

/// Photos laid in rows of one height, each as wide as its shape asks for, every full row
/// reaching both edges.
enum PhotoWall {
    static let gap = 6.0
    static let target = 150.0

    struct Cell: Hashable, Identifiable {
        let photo: LibraryPhoto
        let width: Double
        var id: String { photo.id }
    }

    struct Row: Hashable {
        let height: Double
        let cells: [Cell]
    }

    enum Line: Hashable, Identifiable {
        /// Days that follow one another with only a few photos each share a heading.
        case days(first: PhotoDay, last: PhotoDay, photos: Int, videos: Int)
        case row(Row)

        var id: String {
            switch self {
            case .days(let first, _, _, _): "d\(first.year)-\(first.month)-\(first.day)"
            case .row(let row): row.cells[0].id
            }
        }
    }

    /// Very long and very tall pictures are cropped a little rather than taking over a row.
    static func shape(_ photo: LibraryPhoto) -> Double { min(max(photo.ratio, 0.5), 3) }

    static func rows(_ photos: [LibraryPhoto], width: Double) -> [Row] {
        guard width > 0 else { return [] }
        var rows: [Row] = [], line: [LibraryPhoto] = [], shapes = 0.0
        func height(_ count: Int, _ shapes: Double) -> Double { (width - gap * Double(count - 1)) / shapes }
        func close(_ full: Bool) {
            guard !line.isEmpty else { return }
            // The last row keeps the usual height instead of blowing up two photos.
            let high = full ? height(line.count, shapes) : min(target, height(line.count, shapes))
            rows.append(Row(height: high, cells: line.map { Cell(photo: $0, width: high * shape($0)) }))
            line = []; shapes = 0
        }
        for photo in photos {
            let more = shapes + shape(photo)
            if !line.isEmpty, height(line.count + 1, more) < target {
                // It would shrink the row: leave it for the next one if that is nearer the usual height.
                let with = height(line.count + 1, more), without = height(line.count, shapes)
                if target / with > without / target { close(true) }
            }
            line.append(photo); shapes += shape(photo)
            if height(line.count, shapes) <= target { close(true) }
        }
        close(false)
        return rows
    }

    /// The photos of one month, newest first, under their days.
    static func lines(_ photos: [LibraryPhoto], width: Double) -> [Line] {
        var groups: [[LibraryPhoto]] = []
        for day in photos.reduce(into: [[LibraryPhoto]](), { days, photo in
            if days.last?.first?.day == photo.day { days[days.count - 1].append(photo) } else { days.append([photo]) }
        }) {
            if let last = groups.last, !fills(last, width), !fills(day, width) { groups[groups.count - 1] += day } else { groups.append(day) }
        }
        return groups.flatMap { group -> [Line] in
            let videos = group.count(where: \.isVideo)
            return [.days(first: group[group.count - 1].day, last: group[0].day, photos: group.count - videos, videos: videos)]
                + rows(group, width: width).map(Line.row)
        }
    }

    private static func fills(_ photos: [LibraryPhoto], _ width: Double) -> Bool {
        photos.reduce(0) { $0 + shape($1) * target + gap } - gap >= width
    }
}
