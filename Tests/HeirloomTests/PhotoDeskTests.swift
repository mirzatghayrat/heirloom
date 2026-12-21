import AppKit
import AVFoundation
import Foundation
import SwiftUI
import Testing
@testable import Heirloom

/// A library of made-up months, and what was asked of it.
private final class Library: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    var asked: [String] { lock.withLock { log } }
    var broken = false
    let months: [(key: String, count: Int)]

    init(_ months: [(String, Int)]) { self.months = months }

    func answer(_ path: String) -> (Int, String) {
        lock.withLock { log.append(path) }
        if broken { return (500, "{}") }
        let words = path.split(separator: "?").map(String.init), query = words.count > 1 ? words[1] : ""
        switch words[0] {
        case "/api/v1/photos/timeline":
            return (200, #"{"months":[\#(months.map { #"{"month":"\#($0.key)","count":\#($0.count)}"# }.joined(separator: ","))]}"#)
        case "/api/v1/photos/timeline/month":
            let key = String(query.dropFirst(6))
            return (200, items(key, months.first { $0.key == key }?.count ?? 0))
        case "/api/v1/photos/onthisday":
            return (200, #"{"years":[{"year":2019,"count":2,\#(items("2019-12", 2).dropFirst()),{"year":2022,"count":1,\#(items("2022-12", 1).dropFirst())]}"#)
        case "/api/v1/photos/search":
            return query.hasSuffix("page=1") ? (200, String(items("2021-05", 90).dropLast()) + #","next":2}"#) : (200, String(items("2021-04", 5).dropLast()) + #","next":null}"#)
        default: return (404, "{}")
        }
    }

    private func items(_ month: String, _ count: Int) -> String {
        let number = Int(month.replacingOccurrences(of: "-", with: "")) ?? 0
        let all = (0..<count).map { index -> String in
            let id = String(format: "%08d-0000-4000-8000-%012d", number, index)
            let day = String(format: "%02d", 28 - index * 28 / max(count, 1))
            return #"{"id":"\#(id)","type":"IMAGE","taken_at":"\#(month)-\#(day)T10:00:00","ratio":1.5}"#
        }
        return #"{"items":["# + all.joined(separator: ",") + "]}"
    }
}

@MainActor private func until(_ what: String, _ seconds: Double = 8, _ done: () -> Bool) async throws {
    let end = Date().addingTimeInterval(seconds)
    while !done() {
        guard Date() < end else { Issue.record("never: \(what)"); return }
        try await Task.sleep(for: .milliseconds(10))
    }
}

@MainActor private func desk(_ mini: FakeMacMini) async throws -> (AppModel, PhotoDesk) {
    let model = AppModel(interactive: true, pairing: Pairing(serverURL: try await mini.start(), token: "t"))
    model.photos.fit(1200)
    return (model, model.photos)
}

@MainActor @Test func thePageStartsAnywhereInTimeAndGrowsDownwards() async throws {
    let library = Library([("2026-12", 160), ("2026-11", 40), ("2020-06", 30), ("2018-08", 200), ("2018-01", 10)])
    let mini = try FakeMacMini { library.answer($1) }
    defer { mini.stop() }
    let (model, desk) = try await desk(mini)
    _ = model
    desk.appear()
    try await until("first photos") { !desk.lines.isEmpty && !desk.loading }
    try await until("cards") { desk.cards.count == 3 }
    #expect(desk.total == 440 && desk.years.map(\.year) == [2026, 2020, 2018])
    // 历年今天 runs from the newest year back.
    #expect(desk.cards[0].kind == .today(years: 2) && desk.cards[0].photos.map(\.day.year) == [2022, 2019, 2019])
    let before = desk.lines
    desk.more()
    try await until("more photos") { !desk.loading }
    #expect(Array(desk.lines.prefix(before.count)) == before && desk.lines.count > before.count)

    let start = desk.start
    desk.go(to: 2018)
    try await until("2018") { !desk.loading && !desk.lines.isEmpty }
    #expect(desk.start > start && desk.year == 2018)
    guard case .days(_, let newest, _, _) = desk.lines[0] else { Issue.record("no heading"); return }
    #expect(newest.year == 2018 && newest.month == 8)
    #expect(desk.escape() && desk.year == nil)
    try await until("newest again") { !desk.loading && !desk.lines.isEmpty }
    #expect(!desk.escape())
}

@MainActor @Test func searchingListsWhatWasFoundPageByPage() async throws {
    let library = Library([("2026-12", 160)])
    let mini = try FakeMacMini { library.answer($1) }
    defer { mini.stop() }
    let (model, desk) = try await desk(mini)
    _ = model
    desk.appear()
    try await until("first photos") { !desk.lines.isEmpty && !desk.loading }
    let before = desk.lines
    // The covers of the cards are fetched meanwhile; only the lists count here.
    func lists() -> Int { library.asked.count { !$0.contains("/thumbnail") } }
    try await until("cards") { desk.cards.count == 1 }
    let asked = lists()
    desk.top = before[3].id
    desk.words = "  海边&猫 "
    desk.search()
    try await until("found") { !desk.loading && !desk.lines.isEmpty }
    #expect(library.asked.contains("/api/v1/photos/search?q=%E6%B5%B7%E8%BE%B9%26%E7%8C%AB&page=1"), "\(library.asked)")
    // In the order of likeness, so without days.
    #expect(!desk.lines.contains { if case .days = $0 { true } else { false } } && desk.hasMore)
    desk.more()
    try await until("second page") { !desk.loading }
    #expect(!desk.hasMore)
    #expect(desk.escape() && desk.searched == nil && desk.words.isEmpty)
    // The timeline is there at once, where it was left, and nothing was asked for again.
    #expect(!desk.loading && desk.lines.map(\.id) == before.map(\.id) && desk.top == before[3].id)
    #expect(lists() == asked + 2)
}

@MainActor @Test func pagingThroughPhotosRunsOnPastWhatWasLoaded() async throws {
    let library = Library([("2026-12", 160), ("2026-11", 160)])
    let mini = try FakeMacMini { library.answer($1) }
    defer { mini.stop() }
    let (model, desk) = try await desk(mini)
    _ = model
    desk.appear()
    try await until("first photos") { !desk.lines.isEmpty && !desk.loading }
    guard case .row(let row)? = desk.lines.last(where: { if case .row = $0 { true } else { false } }) else { return }
    desk.show(row.cells.last!.photo, from: .zero)
    #expect(desk.open?.at == 159)
    #expect(desk.key(124))
    try await until("the next month") { !desk.loading }
    #expect(desk.key(124) && desk.open?.at == 160 && desk.open?.photo.day.month == 11)
    #expect(desk.key(123) && desk.open?.at == 159)
    #expect(desk.escape() && desk.open?.closing == true)
    // While it closes, keys change nothing.
    _ = desk.key(124)
    #expect(desk.open?.at == 159)
}

@MainActor @Test func whatFailedIsSaidAndCanBeTriedAgain() async throws {
    let library = Library([("2026-12", 20)])
    library.broken = true
    let mini = try FakeMacMini { library.answer($1) }
    defer { mini.stop() }
    let (model, desk) = try await desk(mini)
    _ = model
    desk.appear()
    try await until("a problem") { desk.problem != nil }
    #expect(desk.lines.isEmpty && !desk.loading)
    library.broken = false
    desk.retry()
    try await until("photos") { !desk.lines.isEmpty }
    #expect(desk.problem == nil)
}

@MainActor @Test func immichsPageStaysUntilTheMacMiniCanListPhotos() {
    let model = AppModel(interactive: false)
    #expect(!model.photos.ready)
    model.photos.learn(version: "0.6.0")
    #expect(!model.photos.ready)
}

@Test func otherYearsComeUpOnOtherDays() {
    let years = [2026, 2025, 2022, 2019, 2018]
    let today = PhotoDesk.picks(from: years, on: PhotoDay(2026, 12, 20), wanted: 2)
    #expect(today.count == 2 && Set(today).count == 2 && !today.contains(2026))
    #expect(Set((1...28).flatMap { PhotoDesk.picks(from: years, on: PhotoDay(2026, 12, $0), wanted: 2) }) == [2025, 2022, 2019, 2018])
    // Photos without a date are no year to look back on.
    #expect((1...28).allSatisfy { !PhotoDesk.picks(from: years + [1970], on: PhotoDay(2026, 12, $0), wanted: 2).contains(1970) })
    let none = PhotoDay(1970, 1, 1)
    #expect(Format.days(none, none) == String(localized: "没有日期") && !Format.days(none, none).contains("1970"))
    #expect(PhotoDesk.picks(from: [2026], on: PhotoDay(2026, 12, 20), wanted: 2).isEmpty)
    #expect(HeirloomClient.total("bytes 0-1/5000") == 5000 && HeirloomClient.total("bytes 0-1/*") == nil && HeirloomClient.total(nil) == nil)
}

/// A second of grey, as a camera would have saved it.
private func film() async throws -> Data {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: file) }
    let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
    let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<30 {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &buffer)
        frames.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
    return try Data(contentsOf: file)
}

@MainActor @Test func aVideoPlaysFromThePiecesTheMacMiniSends() async throws {
    let data = try await film()
    let mini = try FakeMacMini(file: { $0.hasSuffix("/video") ? ("video/mp4", data) : nil }) { _, _ in (404, "{}") }
    defer { mini.stop() }
    let client = HeirloomClient(pairing: Pairing(serverURL: try await mini.start(), token: "t"))
    let piece = try await client.part("/x/video", 0...1)
    #expect(piece.data.count == 2 && piece.total == Int64(data.count) && piece.type == "video/mp4")
    let player = PhotoPlayer()
    let playing = try #require(player.play(LibraryPhoto(id: "0f8fad5b-d9cb-469f-a165-70867728950e", isVideo: true, day: .today), client))
    playing.isMuted = true
    try await until("the video", 15) { playing.currentItem?.status == .readyToPlay && playing.currentTime().seconds > 0.2 }
    #expect(playing.currentItem?.error == nil)
    player.stop()
}

/// The real page in a window nobody sees: rows appear as it is scrolled, and the next months come by themselves.
@MainActor @Test func scrollingToTheEndBringsTheNextMonths() async throws {
    let library = Library([("2026-12", 160), ("2026-11", 160), ("2026-10", 160), ("2026-09", 160)])
    let mini = try FakeMacMini { library.answer($1) }
    defer { mini.stop() }
    let (model, desk) = try await desk(mini)
    let host = NSHostingView(rootView: PhotosPage(model: model, desk: desk).frame(width: 1200, height: 800))
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    func scroller(_ view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(scroller).first }
    try await until("the list") { host.layoutSubtreeIfNeeded(); return !desk.loading && scroller(host) != nil }
    func months() -> Int { Set(library.asked.filter { $0.contains("/month?") }).filter { $0.contains("2026") }.count }
    try await Task.sleep(for: .milliseconds(300))
    // Not everything at once.
    #expect(months() < 4, "\(library.asked)")
    for _ in 0..<60 where months() < 4 {
        if let view = scroller(host) {
            view.contentView.scroll(to: CGPoint(x: 0, y: view.contentView.bounds.minY + 700))
            view.reflectScrolledClipView(view.contentView)
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
    }
    #expect(months() == 4, "\(library.asked.filter { $0.contains("/month?") })")
}

@Test func aPlainWallIsNoCover() throws {
    func picture(_ paint: (CGContext) -> Void) throws -> CGImage {
        let page = try #require(CGContext(data: nil, width: 480, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        paint(page)
        return try #require(page.makeImage())
    }
    let wall = try picture { page in
        // From light to dark across the whole picture, as a wall with a lamp beside it.
        for x in 0..<480 { page.setFillColor(gray: 0.3 + 0.4 * Double(x) / 480, alpha: 1); page.fill(CGRect(x: x, y: 0, width: 1, height: 320)) }
    }
    let room = try picture { page in
        for x in 0..<12 { for y in 0..<8 { page.setFillColor(gray: (x * 7 + y * 5) % 3 == 0 ? 0.8 : 0.25, alpha: 1)
            page.fill(CGRect(x: x * 40, y: y * 40, width: 40, height: 40)) } }
    }
    #expect(PictureStore.detail(wall) < PictureStore.clear && PictureStore.detail(room) > PictureStore.clear)
    let day = PhotoDay(2020, 6, 1)
    let video = LibraryPhoto(id: "v", isVideo: true, day: day), tall = LibraryPhoto(id: "t", day: day, ratio: 0.7), wide = LibraryPhoto(id: "w", day: day)
    #expect(PhotoDesk.covers([video, tall, wide]) == [wide, video, tall])
}

@Test func thePicturesLookedAtLastStay() throws {
    let page = try #require(CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 40,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let image = try #require(page.makeImage())
    var kept = KeptPictures(limit: 4000)
    for n in 0..<10 { kept["\(n)"] = image }
    #expect(kept.size == 4000 && kept["0"] != nil)
    kept["new"] = image
    #expect(kept.size == 3200 && kept["0"] != nil && kept["new"] != nil && kept["1"] == nil && kept["3"] == nil && kept["4"] != nil)
    kept["new"] = image
    #expect(kept.size == 3200)
}

@MainActor @Test func thePageComesBackToWhereItWas() async throws {
    let library = Library([("2026-12", 160)])
    let mini = try FakeMacMini { library.answer($1) }
    defer { mini.stop() }
    let (model, desk) = try await desk(mini)
    _ = model
    desk.appear()
    try await until("first photos") { !desk.lines.isEmpty && !desk.loading }
    desk.see([desk.lines[4].id, desk.lines[3].id])
    #expect(desk.top == desk.lines[3].id)
    // Leaving the page sees nothing any more, which is not a place.
    desk.see([])
    #expect(desk.top == desk.lines[3].id)
    desk.see([desk.lines[1].id, desk.lines[0].id])
    #expect(desk.top == nil)
}

@Test func bothPagesCountThePhotosAlike() {
    var butler = Butler(.object(["places": .array([.object(["name": .string("照片库"), "count": .number(120)]), .object(["name": .string("文档"), "count": .number(5)])])]))
    butler.count(photos: 0)
    #expect(butler.stock.map(\.count) == [120, 5])
    butler.count(photos: 100)
    #expect(butler.stock.map(\.count) == [100, 5])
}
