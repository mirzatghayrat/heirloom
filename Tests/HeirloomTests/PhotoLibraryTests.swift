import Foundation
import Testing
@testable import Heirloom

private func photos(_ day: PhotoDay, _ count: Int, ratio: Double = 1.5, videos: Int = 0) -> [LibraryPhoto] {
    (0..<count).map { LibraryPhoto(id: UUID().uuidString.lowercased(), isVideo: $0 < videos, day: day, ratio: ratio) }
}

@Test func aPhotoIsReadAsTheCameraWroteItDown() throws {
    let item = try JSON.parse(Data(#"{"id":"0F8FAD5B-D9CB-469F-A165-70867728950E","type":"VIDEO","taken_at":"2018-07-03T23:50:10","ratio":1.78,"duration_ms":63500,"place":"Altay"}"#.utf8))
    let photo = try #require(LibraryPhoto(item))
    #expect(photo.day == PhotoDay(2018, 7, 3) && photo.time == "23:50" && photo.length == "1:04" && photo.isVideo)
    #expect(photo.videoPath == "/api/v1/photos/assets/0f8fad5b-d9cb-469f-a165-70867728950e/video")
    // Something that is no id never becomes part of an address.
    #expect(LibraryPhoto(try JSON.parse(Data(#"{"id":"../../etc","taken_at":"2018-07-03T23:50:10"}"#.utf8))) == nil)
    #expect(LibraryPhoto(try JSON.parse(Data(#"{"id":"0F8FAD5B-D9CB-469F-A165-70867728950E","taken_at":null}"#.utf8))) == nil)
    let odd = try #require(LibraryPhoto(try JSON.parse(Data(#"{"id":"0F8FAD5B-D9CB-469F-A165-70867728950E","taken_at":"2018-07-03","ratio":0}"#.utf8))))
    #expect(odd.ratio == 1.5 && odd.time.isEmpty && odd.length == nil)
}

@Test func everyFullRowReachesBothEdgesAndNothingIsLost() {
    for width in [420.0, 900, 1384, 2400] {
        let shapes = [1.5, 0.67, 1.78, 1, 5, 0.2, 1.33]
        let all = (0..<97).map { LibraryPhoto(id: "\($0)", day: PhotoDay(2020, 1, 1), ratio: shapes[$0 % shapes.count]) }
        let rows = PhotoWall.rows(all, width: width)
        #expect(rows.flatMap(\.cells).map(\.id) == all.map(\.id))
        for (index, row) in rows.enumerated() {
            let wide = row.cells.reduce(0) { $0 + $1.width } + PhotoWall.gap * Double(row.cells.count - 1)
            #expect(wide <= width + 0.01)
            if index < rows.count - 1 { #expect(abs(wide - width) < 0.01) }
            #expect(row.height > 75 && row.height < 260, "\(row.height) at \(width)")
        }
    }
    #expect(PhotoWall.rows(photos(PhotoDay(2020, 1, 1), 1), width: 900).first?.height == PhotoWall.target)
    #expect(PhotoWall.rows([], width: 900).isEmpty)
}

@Test func quietDaysShareAHeadingAndBusyOnesKeepTheirOwn() {
    let month = photos(PhotoDay(2026, 12, 18), 24, videos: 2) + photos(PhotoDay(2026, 12, 16), 1)
        + photos(PhotoDay(2026, 12, 14), 2) + photos(PhotoDay(2026, 12, 9), 30)
    let headings = PhotoWall.lines(month, width: 1300).compactMap { line -> [Int]? in
        if case .days(let first, let last, let photos, let videos) = line { [first.day, last.day, photos, videos] } else { nil }
    }
    #expect(headings == [[18, 18, 22, 2], [14, 16, 3, 0], [9, 9, 30, 0]])
    let ids = PhotoWall.lines(month, width: 1300).map(\.id)
    #expect(Set(ids).count == ids.count)
}
