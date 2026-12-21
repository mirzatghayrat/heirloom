import Foundation
import ScanCore
import Testing
@testable import Heirloom

private func sample(_ text: String) throws -> JSON { try JSON.parse(Data(text.utf8)) }

/// 资料 › 搬家中转 › 甲, 乙; 照片 › 丙.
private let kinds = #"""
{"scanned_at":"2026-12-19T19:32:00Z","kinds":["video","photo","audio","document","backup","other"],"nodes":[
 [-1,"",[]],[0,"Family",[[5,2000000,3]]],[1,"搬家中转",[]],[2,"甲",[[0,90000000,2],[3,4000000,9]]],[2,"乙",[[0,50000000,1],[1,7000000,4]]],
 [3,"里",[[0,20000000,1]]],[0,"Photos",[]],[6,"丙",[[1,30000000,5],[0,6000000,1]]]]}
"""#

@Test func everyKindIsATreeOfTheFoldersThatHoldIt() throws {
    let tree = try KindTree.read(sample(kinds), pruneBelow: 1_000_000)
    let catalog = MapCatalog(tree: tree, volume: nil, byKind: true)
    let top = catalog.items(in: FileTree.root)
    // Largest first, each with its own sum, and one with nothing in it stays away; nothing is lost.
    #expect(top.map(\.title) == ["视频", "照片", "文档", "其他"])
    #expect(top.map(\.size) == [166_000_000, 37_000_000, 4_000_000, 2_000_000])
    #expect(tree.nodes[FileTree.root].size == 209_000_000)

    // 视频 opens with the folders people know, not with 资料 and 搬家中转 one inside the other.
    let video = top[0].id
    let inside = catalog.items(in: video)
    #expect(inside.map(\.title) == ["甲", "乙", "照片"])
    #expect(inside.map { catalog.serverPath(of: $0.id) } == ["Family/搬家中转/甲", "Family/搬家中转/乙", "Photos"])
    #expect(catalog.serverPath(of: video).isEmpty)
    #expect(catalog.kind(of: inside[0].id) == .video)
    // And leads back the same way.
    #expect(catalog.crumbs(to: inside[0].id).dropFirst().map(\.name) == ["视频", "甲"])
    #expect(catalog.parent(of: inside[0].id) == video)
    #expect(catalog.parent(of: video) == FileTree.root)
    // Only one folder holds documents: it is gone through until there is something to see.
    #expect(catalog.items(in: top[2].id).map(\.title) == ["甲"])
    #expect(tree.index(ofPath: catalog.treePath(forServerPath: "Family/搬家中转/甲/里", near: video)) != nil)
}

@Test func brokenKindsAreRefused() throws {
    for bad in [#"{"kinds":["video"],"nodes":[]}"#, #"{"kinds":["video"],"nodes":[[-1,"",[]],[4,"a",[[0,5,1]]]]}"#, "{}"] {
        #expect(throws: HeirloomError.self) { try KindTree.read(sample(bad), pruneBelow: 0) }
    }
}

@Test func filesAreSortedByTheirNames() {
    func kind(_ name: String, _ bytes: Int64 = 5_000) -> StuffKind { StuffKind.of(name, bytes: bytes) }
    #expect([kind("A.MP4"), kind("b.CR3"), kind("c.m4a"), kind("d.pdf"), kind("e"), kind("f.zip")] == [.video, .photo, .audio, .document, .other, .other])
    #expect(kind("index.ts") == .other && kind("film.ts", 900_000_000) == .video)
    let photo = BrowseItem(name: "x.webp", isDir: false, bytes: 10, modified: nil, itemsCount: nil)
    #expect(StuffKind.other.holds(photo, in: "Photos/immich/thumbs") && !StuffKind.other.holds(photo, in: "Family/甲"))
    #expect(!StuffKind.video.holds(photo, in: "Family/甲") && StuffKind.photo.holds(photo, in: "Family/甲"))
}

@MainActor @Test func theMapChangesBetweenFoldersAndKinds() async throws {
    final class Answers: @unchecked Sendable { var status = 200 }
    let answers = Answers()
    let mini = try FakeMacMini { _, path in
        path.hasPrefix("/api/v1/tree/kinds") ? (answers.status, answers.status == 200 ? kinds : #"{"error":"x"}"#) : (404, "{}")
    }
    let model = AppModel(interactive: false, pairing: Pairing(serverURL: try await mini.start(), token: "t"))
    defer { mini.stop() }
    model.buildsInline = true
    model.setMapSize(CGSize(width: 900, height: 700))
    model.show(FileTree(live: [.init(parent: -1, name: "", bytes: 0, files: 0), .init(parent: 0, name: "资料", bytes: 80_000_000, files: 2),
                               .init(parent: 1, name: "甲", bytes: 90_000_000, files: 1)], rootPath: "/", pruneBelow: 1_000_000))
    // Nothing to choose before the Mac mini told, nor while it has not counted.
    #expect(!model.canShowKinds)
    answers.status = 409
    await model.loadKinds()
    #expect(!model.canShowKinds)
    answers.status = 200
    await model.loadKinds()
    #expect(model.canShowKinds && !model.byKind)

    model.show(byKind: true)
    model.motion.settle()
    #expect(model.byKind && !model.showsPhotos)
    let top = model.catalog!.items(in: FileTree.root)
    // 照片 here is a kind, not the photo library.
    model.go(to: top[1].id)
    model.motion.settle()
    #expect(!model.showsPhotos && !model.isPlace(top[1]))
    model.goUp()
    model.motion.settle()
    #expect(model.focus == FileTree.root)

    // A folder the rest of the app points to is on the map by folder.
    model.go(toServerPath: "Family/甲")
    #expect(!model.byKind)
    model.motion.settle()
    // A Mac mini that went back to an older version takes the switch away.
    model.show(byKind: true)
    answers.status = 404
    await model.loadKinds()
    #expect(!model.canShowKinds && !model.byKind)
}
