import AVFoundation
import Foundation
import ScanCore
import Testing
@testable import Heirloom

private func video(_ path: String, _ bytes: Int64 = 2_000_000_000, id: String? = nil, taken: PhotoDay? = nil, seconds: Double? = nil, direct: Bool? = nil) -> MediaFile {
    MediaFile(id: id ?? String(format: "%016x", abs(path.hashValue)), path: "Family/" + path, bytes: bytes, taken: taken, seconds: seconds, direct: direct)
}

@MainActor private func until(_ what: String, _ seconds: Double = 8, _ done: () -> Bool) async throws {
    let end = Date().addingTimeInterval(seconds)
    while !done() {
        guard Date() < end else { Issue.record("never: \(what)"); return }
        try await Task.sleep(for: .milliseconds(10))
    }
}

@Test func filmNamesLoseTheirAdvertisements() {
    func film(_ name: String) -> String { let f = MediaRules.filmTitle(name); return "\(f.title)|\(f.year ?? 0)" }
    #expect(film("阳光电影www.example.com.灯塔来信.2019.BD.1080P.中英双字") == "灯塔来信|2019")
    #expect(film("阳光电影dy.example.com.渡口3.2023.BD.1080P.中英双字") == "渡口3|2023")
    #expect(film("[电影天堂www.example.net]远山2016HD高清中字") == "远山|2016")
    #expect(film("[某站www.Example.Cc]第七个夏天BD中英双字1024高清") == "第七个夏天|0")
    #expect(film("《长风》(The.Long.Wind)英语中字高清完全版") == "长风|0")
    // A film named after a year keeps its name.
    #expect(film("2049.2017.BD.1080p") == "2049|2017")
    #expect(film("草原上的钟") == "草原上的钟|0")
}

@Test func episodesAreToldFromNamesThatOnlyLookLikeThem() {
    #expect(MediaRules.episode("Harbour.Lights.S01E05.1080p") == 1005)
    #expect(MediaRules.episode("灯塔 第12集") == 1012)
    #expect(MediaRules.episode("cans01e05") == nil && MediaRules.episode("DJI_20250108111316_0039_D") == nil)
}

@Test func daysComeFromNamesAndFolders() {
    #expect(MediaRules.dated("DJI_20241115094647_0012_D") == PhotoDay(2024, 11, 15))
    #expect(MediaRules.dated("2018-09-20 海边") == PhotoDay(2018, 9, 20))
    #expect(MediaRules.dated("100CANON_202402") == PhotoDay(2024, 2, 1))
    #expect(MediaRules.dated("MVI_1349") == nil && MediaRules.dated("123456789012") == nil)
    // A clock that was never set gives way to the name.
    #expect(MediaRules.day(video("a/VID20190602224415.mp4", taken: PhotoDay(1970, 1, 1))) == PhotoDay(2019, 6, 2))
}

@Test func everyVideoLandsInOneShelf() {
    let sets = MediaRules.sort([
        video("相机/DJI_001/DJI_20250811101500_0001_D.MP4", seconds: 40), video("相机/DJI_001/DJI_20250812101500_0002_D.MP4", seconds: 60),
        video("相机/海边婚礼_20241002/01.mp4", seconds: 1800),
        video("下载/迅雷下载/灯塔来信.2019.BD.1080p.mkv"), video("下载/迅雷下载/短片花絮.1080p.mp4", seconds: 90),
        video("下载/Harbour.Lights.S01E10.mkv", 1), video("下载/harbour.lights.S01E02.mkv", 2),
        video("学习/摄影入门  24课/2.wmv", 3), video("学习/摄影入门  24课/10.wmv", 4),
        video("旧电脑归档/Movies/某项目/review/1.mp4", 5), video("旧电脑归档/Desktop/2.mov", 6),
        video("相机/DJI_001/._DJI_20250811101500_0001_D.MP4", 4096),
    ])
    let shelves = Dictionary(grouping: sets, by: \.kind).mapValues { $0.map(\.name) }
    #expect(shelves[.home] == ["DJI 2025", "海边婚礼"])
    #expect(shelves[.film] == ["灯塔来信 2019"])
    #expect(shelves[.show] == ["Harbour Lights"] && shelves[.course] == ["摄影入门"])
    #expect(Set(shelves[.other] ?? []) == ["旧电脑归档", "迅雷下载"])
    // In the order of watching, not of the alphabet; and Finder's shadow files are no videos.
    #expect(sets.first { $0.kind == .show }?.files.map(\.bytes) == [2, 1])
    #expect(sets.first { $0.kind == .course }?.files.map(\.bytes) == [3, 4])
    #expect(sets.reduce(0) { $0 + $1.files.count } == 11)
}

@Test func theSameVideoIsListedOnce() {
    let files = [video("甲/乙/远山(1).mkv", 5), video("甲/远山.mkv", 5), video("甲/远山.mkv.bak/远山.mkv", 5), video("丙/远山.mkv", 6)]
    #expect(MediaRules.single(files).map(\.path) == ["Family/甲/远山.mkv", "Family/丙/远山.mkv"])
    // "Part (2)" of something is another film when its size is another.
    #expect(MediaRules.single([video("a (1).mkv", 5), video("a (2).mkv", 7)]).count == 2)
}

@MainActor @Test func whatWasBegunIsOfferedAgain() {
    #expect(MediaDesk.unfinished([300, 6000, 1]) && !MediaDesk.unfinished([30, 6000, 1]))
    #expect(!MediaDesk.unfinished([5900, 6000, 1]) && !MediaDesk.unfinished([100, 200, 1]))
    let model = AppModel(interactive: false, pairing: nil), desk = model.media
    desk.showDemo()
    #expect(desk.begun.map(\.file.name) == ["North of the Snowline.2021.BD.1080p.mkv", "Harbour.Lights.S01E03.1080p.mkv", "5 Light.mp4"])
    let film = desk.begun[0].file
    desk.watch(film.id, at: 6590, of: 6600)
    #expect(desk.begun.count == 2)
    desk.words = "lighth"
    #expect(desk.begun.isEmpty && desk.sets(.film).map(\.title) == ["Letters from the Lighthouse"])
    #expect(desk.escape() && desk.words.isEmpty && !desk.escape())
}

/// A second of film, made here.
private func clip() async throws -> Data {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
    let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<10 {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        pixels.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
    }
    input.markAsFinished()
    await writer.finishWriting()
    return try Data(contentsOf: url)
}

@MainActor @Test func aFilmThisMacCannotPlayIsConvertedAndThenPlayed() async throws {
    let film = try await clip()
    let lock = NSLock()
    nonisolated(unsafe) var asked = 0
    let mini = try FakeMacMini(file: { $0.hasSuffix("/video") ? ("video/mp4", film) : nil }) { method, path in
        switch (method, path) {
        case ("GET", "/api/v1/media"):
            return (200, #"{"ready":true,"can_prepare":true,"items":[{"id":"00000000000000aa","path":"Family/电影/远山.2011.mkv","bytes":900000000,"play":"convert","state":null,"seconds":6000}]}"#)
        case ("POST", "/api/v1/media/00000000000000aa/prepare"):
            let turn = lock.withLock { asked += 1; return asked }
            return (200, turn == 1 ? #"{"state":"preparing","progress":0.5}"# : #"{"state":"ready"}"#)
        default: return (404, "{}")
        }
    }
    defer { mini.stop() }
    let model = AppModel(interactive: true, pairing: Pairing(serverURL: try await mini.start(), token: "t")), desk = model.media
    desk.reload()
    try await until("the list") { !desk.sets.isEmpty }
    #expect(desk.converts && desk.sets[0].name == "远山 2011" && !desk.sets[0].files[0].plays)
    desk.press(desk.sets[0])
    try await until("half done") { desk.playing?.file.copy == .preparing(0.5) }
    #expect(desk.playing?.player == nil && desk.playing?.trouble == nil)
    try await until("playing", 15) { desk.playing?.player != nil }
    #expect(desk.sets[0].files[0].copy == .ready)
    #expect(desk.escape() && desk.playing == nil)
}

@MainActor @Test func aFilmThatCannotBeConvertedSaysWhy() async throws {
    let mini = try FakeMacMini { method, path in
        path == "/api/v1/media" ? (200, #"{"can_prepare":false,"items":[{"id":"00000000000000ab","path":"Family/电影/长风.2008.rmvb","bytes":900000000,"play":"convert"}]}"#) : (409, #"{"error":"not_prepared"}"#)
    }
    defer { mini.stop() }
    let model = AppModel(interactive: true, pairing: Pairing(serverURL: try await mini.start(), token: "t")), desk = model.media
    desk.reload()
    try await until("the list") { !desk.sets.isEmpty }
    desk.press(desk.sets[0])
    try await until("the reason") { desk.playing?.trouble != nil }
    #expect(desk.playing?.trouble?.contains("RMVB") == true)
    desk.close()
}

@Test func theReportOnlySaysWhatItWasTold() throws {
    let json = try JSONDecoder().decode(JSON.self, from: Data(#"""
    {"services":[{"id":"photos","name":"Immich","state":"ok","version":"2.4.1"},{"id":"x","name":"某服务","state":"down"},{"name":""},{"name":"新的","state":"odd"}],
     "backups":{"time_machine":{"shared":false,"macs":[]},"phone_photos":{"last_upload":"2026-12-20 21:03"},"second_copy":{"exists":false,"last":null},"immich_database":{"last":null}},
     "old_backups":[{"name":"旧备份","bytes":412000000000},{"bytes":-5}]}
    """#.utf8))
    let report = HomeReport(json)
    #expect(report.services.map(\.state) == [.ok, .down, .unknown])
    #expect(report.lastPhoto != nil && report.lastPhotoLibrary == nil && !report.secondCopy && report.computers.isEmpty)
    #expect(report.old == [.init(name: "旧备份", bytes: 412_000_000_000)])
    let empty = HomeReport(.null)
    #expect(empty.services.isEmpty && empty.lastPhoto == nil && !empty.secondCopy)
}

@MainActor @Test func theFourPagesLeadBackToTheMapAsItWas() throws {
    let model = AppModel(interactive: false, pairing: nil)
    model.volumeOverride = DemoDisk.volume
    let tree = DemoDisk.tree(scannedAt: Date())
    model.present(tree, mode: nil, theme: model.theme, focus: FileTree.root, mapSize: CGSize(width: 900, height: 800))
    #expect(model.page == .disk && !model.fullPage)
    let folder = try #require(tree.children(of: FileTree.root).first)
    model.go(to: folder)
    model.photos.showDemo()
    model.media.showDemo()
    model.turn(to: .media)
    #expect(model.page == .media && model.fullPage && model.focus == folder)
    model.media.openDemo("DJI 2025")
    #expect(model.media.open?.files.count == 14)
    model.turn(to: .home)
    #expect(model.page == .home)
    // Back to the folder one was in; pressed again, to the whole disk.
    model.turn(to: .disk)
    #expect(model.page == .disk && model.focus == folder)
    model.turn(to: .disk)
    #expect(model.focus == FileTree.root)
    model.turn(to: .photos)
    #expect(model.page == .photos)
    model.turn(to: .disk)
    #expect(model.page == .disk && model.focus == FileTree.root && !model.byKind)
    // From the map by kind, and back to it.
    model.presentKinds(DemoDisk.kinds(scannedAt: Date()), names: [])
    #expect(model.byKind)
    model.turn(to: .photos)
    #expect(model.page == .photos && !model.byKind)
    model.photosAsFolders = true
    #expect(model.page == .disk)
    model.turn(to: .photos)
    #expect(model.page == .photos)
    model.turn(to: .disk)
    #expect(model.page == .disk && model.focus == FileTree.root && model.byKind)
}

/// Answers as service 0.9.0 gives them, with the paths made up.
@Test func theMacMinisOwnAnswersAreRead() throws {
    let film = try #require(MediaFile(try JSON.parse(Data(#"""
    {"id":"10eee3c824d3810c","path":"Family/相机/DJI_20241108125219_0004_D.MP4","bytes":6722604821,"modified":"2024-11-08T13:22:18","taken":"2024-11-08T12:52:19","seconds":1799.1,"width":1920,"height":1080,"play":"direct","state":null,"progress":null}
    """#.utf8))))
    #expect(film.taken == PhotoDay(2024, 11, 8) && film.bytes == 6_722_604_821 && film.plays && film.copy == .none && film.length == "29:59")
    #expect(film.videoPath == "/api/v1/media/10eee3c824d3810c/video")
    let report = HomeReport(try JSON.parse(Data(#"""
    {"services":[{"id":"disk_reader","name":"硬盘读取","state":"ok","detail":null,"since":"2026-12-20T09:26:33Z","version":null}],
     "backups":{"time_machine":{"shared":false,"macs":[]},"phone_photos":{"last_upload":"2026-12-20T13:05:01Z"},"second_copy":{"exists":false,"last":null},"immich_database":{"last":"2026-12-20T18:00:06Z"}},
     "old_backups":[{"name":"旧备份","bytes":31069043552,"modified":"2024-02-18T17:58:54"}]}
    """#.utf8)))
    #expect(report.lastPhoto == Date(timeIntervalSince1970: 1_797_771_901) && report.lastPhotoLibrary != nil)
    #expect(report.services[0].state == .ok && report.services[0].version == nil && report.old[0].bytes == 31_069_043_552)
}
