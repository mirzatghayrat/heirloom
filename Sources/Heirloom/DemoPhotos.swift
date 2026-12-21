import Foundation

/// A made-up photo library, for pictures of the app that show nobody's real photos.
enum DemoPhotos {
    private static func day(_ back: Int) -> PhotoDay {
        let date = Calendar(identifier: .gregorian).date(byAdding: .day, value: -back, to: PhotoDay.today.date) ?? Date()
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return PhotoDay(parts.year ?? 2026, parts.month ?? 1, parts.day ?? 1)
    }

    private static func make(_ number: Int, _ day: PhotoDay) -> LibraryPhoto {
        let video = number % 7 == 4
        return LibraryPhoto(id: String(format: "00000000-0000-4000-8000-%012d", number), isVideo: video, day: day,
                            time: String(format: "%02d:%02d", 17 - number % 9, number * 13 % 60),
                            ratio: [1.5, 1.33, 1.78, 0.75, 1.5, 1.33][number % 6], seconds: video ? 12 + number * 17 % 200 : nil,
                            place: number % 3 == 0 ? "Altay" : nil)
    }

    static let all: [LibraryPhoto] = {
        var number = 0
        return [(2, 24), (4, 9), (7, 2), (9, 1), (12, 3), (20, 31), (33, 14)].flatMap { back, count in
            (0..<count).map { _ in number += 1; return make(number, day(back)) }
        }
    }()

    static let months: [PhotoMonth] = {
        let this = PhotoDay.today.year
        return (0..<9).compactMap { back in
            PhotoMonth(.object(["month": .string("\(this - back)-06"), "count": .number(Double([1_284, 3_410, 2_907, 1_122, 845, 2_236, 1_980, 2_114, 640][back]))]))
        }
    }()

    static let yearsAgo: [PhotoYearAgo] = (1...6).map { back in
        let today = PhotoDay.today, year = today.year - back
        return PhotoYearAgo(year: year, count: 4 + back * 3, photos: (0..<4).map { make(500 + back * 10 + $0, PhotoDay(year, today.month, today.day)) })
    }

    static var years: [PhotoCard] {
        [(1, 3_410), (7, 2_114)].map { back, count in
            PhotoCard(kind: .year(PhotoDay.today.year - back, count: count), cover: make(700 + back, day(400 * back)))
        }
    }

    static func look(_ photo: LibraryPhoto) -> Int { (Int(photo.id.suffix(12)) ?? 0) * 5 % 8 }
}
