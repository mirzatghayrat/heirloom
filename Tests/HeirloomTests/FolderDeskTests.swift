import Foundation
import Testing
@testable import Heirloom

@MainActor private func until(_ what: String, _ done: () -> Bool) async throws {
    let end = Date().addingTimeInterval(8)
    while !done() {
        guard Date() < end else { Issue.record("never: \(what)"); return }
        try await Task.sleep(for: .milliseconds(10))
    }
}

/// A disk with two folders: one of folders and files, and one of photos.
private func disk(_ path: String) -> (Int, String) {
    switch path.removingPercentEncoding ?? path {
    case let p where p.contains("path=Family/旧盘/旅行&"):
        return (200, #"{"path":"Family/旧盘/旅行","items":[{"name":"b10.jpg","kind":"file","bytes":30},{"name":"b2.jpg","kind":"file","bytes":10},{"name":"内页","kind":"dir","bytes":5},{"name":".DS_Store","kind":"file","bytes":99}]}"#)
    case let p where p.contains("path=Family/旧盘&"):
        return (200, #"{"path":"Family/旧盘","items":[{"name":"账单.pdf","kind":"file","bytes":9},{"name":"旅行","kind":"dir","bytes":45}]}"#)
    case let p where p.contains("path=Family/旧盘/旅行/内页&"):
        return (200, #"{"path":"Family/旧盘/旅行/内页","items":[]}"#)
    default: return (404, #"{"error":"not_found"}"#)
    }
}

@MainActor @Test func aFolderOpensInTheAppAndLeadsBack() async throws {
    let mini = try FakeMacMini { disk($1) }
    defer { mini.stop() }
    let model = AppModel(interactive: true, pairing: Pairing(serverURL: try await mini.start(), token: "t"))
    let desk = model.folders
    model.showsDropOffPage = true
    desk.open("/Family/旧盘/旅行")
    #expect(model.showsFolder && model.fullPage)
    try await until("the folder") { desk.level?.items != nil }
    // Folders first, then names in the order people count; what the Finder hides stays hidden.
    #expect(desk.level?.items?.map(\.name) == ["内页", "b2.jpg", "b10.jpg"])
    desk.press(try #require(desk.level?.items?.first))
    #expect(desk.trail.count == 2 && desk.level?.name == "内页")
    try await until("the empty folder") { desk.level?.items?.isEmpty == true }
    #expect(desk.escape() && desk.level?.name == "旅行" && desk.level?.picked == "内页")
    // Up by the path: the folder just left is marked, and one step back leaves the page.
    desk.up(to: "Family/旧盘")
    try await until("the folder above") { desk.level?.items != nil }
    #expect(desk.trail.count == 1 && desk.level?.picked == "旅行" && desk.level?.items?.map(\.name) == ["旅行", "账单.pdf"])
    #expect(desk.escape() && !model.showsFolder && model.showsDropOffPage)
    #expect(!desk.escape())
}

@MainActor @Test func aFolderThatIsGoneSaysSo() async throws {
    let mini = try FakeMacMini { disk($1) }
    defer { mini.stop() }
    let model = AppModel(interactive: true, pairing: Pairing(serverURL: try await mini.start(), token: "t"))
    model.folders.open("Family/没有")
    try await until("the reason") { model.folders.level?.error != nil }
    #expect(model.folders.level?.items == nil)
}

@MainActor @Test func theKeyboardGoesThroughAFolderAndItsFiles() {
    let model = AppModel(interactive: false), desk = model.folders
    desk.open("Family/相机")
    desk.columns = 5
    let names = desk.level?.items?.map(\.name) ?? []
    #expect(names.count == 12)
    #expect(desk.key(124) && desk.level?.picked == names[0])
    #expect(desk.key(125) && desk.level?.picked == names[5])
    #expect(desk.key(126) && desk.key(123) && desk.level?.picked == names[0])
    for _ in 0..<4 { _ = desk.key(124) }
    // Down from the fifth: the sixth row's end is shorter than the column.
    #expect(desk.key(125) && desk.level?.picked == names[9])
    #expect(desk.key(125) && desk.level?.picked == names[11])
    #expect(desk.key(36) && desk.look?.name == names[11] && desk.look?.paths.count == 12)
    #expect(desk.key(124) && desk.look?.at == 11)
    #expect(desk.key(123) && desk.look?.name == names[10])
    // Up and down belong to what is being read.
    #expect(!desk.key(125))
    // Esc leaves the file, at the place in the folder it was left at.
    #expect(desk.escape() && desk.look == nil && desk.level?.picked == names[10])
}

@MainActor @Test func whatTheButlerFoundOpensRightThereAndTheAnswerStays() {
    let model = AppModel(interactive: false), desk = model.butler
    desk.show(DemoDisk.butler)
    model.showsDropOffPage = true
    desk.hear(sampleAnswer)
    #expect(model.pageName == "搜索结果")
    desk.press("found:Family/旧盘/旅行")
    #expect(model.folders.level?.path == "Family/旧盘/旅行" && model.showsFolder)
    model.folders.back()
    #expect(!model.showsFolder && desk.scene == .heard && desk.found.count == 3)
    // Among the files only; a folder is nothing to page through.
    desk.press("found:Family/b.pdf")
    #expect(model.folders.look?.paths == ["Family/a.pdf", "Family/b.pdf"] && model.folders.look?.at == 1)
    model.folders.closeLook()
    desk.press("found:Family/旧盘/旅行")
    model.closeDropOffPage()
    #expect(!model.showsFolder && !model.showsDropOffPage)
}

private let sampleAnswer = JSON.object([
    "reply": .string("找到 3 个"),
    "files": .array([
        .object(["name": .string("旅行"), "path": .string("Family/旧盘/旅行"), "kind": .string("folder")]),
        .object(["name": .string("a.pdf"), "path": .string("Family/a.pdf"), "kind": .string("document")]),
        .object(["name": .string("b.pdf"), "path": .string("Family/b.pdf"), "kind": .string("document")]),
    ]),
])

@Test func whatACameraWritesBesideItsFilmsIsTuckedAway() {
    func file(_ name: String) -> BrowseItem { BrowseItem(name: name, isDir: false, bytes: 10, modified: nil, itemsCount: nil) }
    let all = ["DJI_2.MP4", "DJI_2.LRF", "DJI_1.MP4", "DJI_1.lrf", "IMG.HEIC", "IMG.AAE", "P.JPG.xmp", "P.JPG", "alone.LRF", "film.srt", "film.mkv"].map(file)
    var level = FolderDesk.Level(path: "a")
    level.fill(all)
    #expect(level.sides.map(\.name) == ["DJI_1.lrf", "DJI_2.LRF", "IMG.AAE", "P.JPG.xmp"])
    #expect(level.items?.map(\.name) == ["alone.LRF", "DJI_1.MP4", "DJI_2.MP4", "film.mkv", "film.srt", "IMG.HEIC", "P.JPG"])
    // Out of sight, not out of the sum.
    #expect(level.bytes == 110)
}
