import Foundation
import MapLayout
import SwiftUI
import Testing
@testable import Heirloom

private func json(_ text: String) throws -> JSON { try JSON.parse(Data(text.utf8)) }

@Test func aKeyOnlyTravelsWhereNobodyInBetweenCanReadIt() {
    for safe in ["127.0.0.1", "::1", "100.64.0.1", "100.127.255.254", "fd7a:115c:a1e0::1"] {
        #expect(PrivateRoute.allows(safe), "\(safe)")
    }
    for open in ["192.168.1.5", "10.0.0.2", "100.63.255.255", "100.128.0.1", "8.8.8.8", "fd7a:115c:a1e1::1", "fe80::1",
                 "::ffff:192.168.1.5", "100.64.0", "mini.ts.net", ""] {
        #expect(!PrivateRoute.allows(open), "\(open)")
    }
}

@Test func theKeyGoesToTheNumbersBehindTheTailscaleName() async {
    let pairing = Pairing(serverURL: "mini.local", token: "t", remoteURL: "mini.tail1234.ts.net")
    let good = await PrivateRoute.address(pairing) { $0.hasSuffix(".ts.net") ? ["100.80.1.2"] : ["192.168.1.5"] } mine: { ["100.90.0.1"] }
    #expect(good?.absoluteString == "http://100.80.1.2:8091")
    let six = await PrivateRoute.address(pairing) { $0.hasSuffix(".ts.net") ? ["fd7a:115c:a1e0::9"] : [] } mine: { ["fd7a:115c:a1e0::2"] }
    #expect(six?.absoluteString == "http://[fd7a:115c:a1e0::9]:8091")
    // A network that answers the lookup with its own machine gets nothing.
    let lied = await PrivateRoute.address(pairing) { _ in ["192.168.1.66"] }
    #expect(lied == nil)
    #expect(await PrivateRoute.numbers("127.0.0.1") == ["127.0.0.1"])
}

@Test func withTailscaleOffItsNumbersAreSomebodyElses() async {
    let pairing = Pairing(serverURL: "mini.local", token: "t", remoteURL: "mini.tail1234.ts.net")
    let off = await PrivateRoute.address(pairing) { _ in ["100.80.1.2"] } mine: { ["192.168.1.9", "127.0.0.1"] }
    #expect(off == nil)
    let here = await PrivateRoute.address(Pairing(serverURL: "127.0.0.1", token: "t")) { _ in ["127.0.0.1"] } mine: { [] }
    #expect(here != nil)
}

@Test func withoutAPrivateAddressTheKeyIsNotSent() async {
    let client = HeirloomClient(pairing: Pairing(serverURL: "mini.invalid", token: "t"))
    do {
        _ = try await client.secret("/api/v1/butler/key", ["key": "k"])
        Issue.record("it was sent")
    } catch HeirloomError.server(let code, let reason) {
        #expect(code == 403 && reason == "insecure_route")
    } catch { Issue.record("\(error)") }
}

@Test func aLimitIsAPositiveAmountOrNone() {
    #expect(ButlerSettings.amount("5") == 5)
    #expect(ButlerSettings.amount(" 7,5 ") == 7.5)
    for text in ["", "0", "-3", "abc", "inf", "nan"] { #expect(ButlerSettings.amount(text) == nil, "\(text)") }
    #expect(ButlerSettings(.null).limit == nil)
}

@Test func nothingIsSwitchedOnByAnEmptyAnswer() {
    let settings = ButlerSettings(.null)
    #expect(!settings.auto && !settings.ai && !settings.sendText && !settings.arslan && !settings.keySet)
}

@Test func aQuestionWithoutChoicesIsNotShown() throws {
    let butler = Butler(try json(#"{"asks":[{"id":"1","name":"a","choices":[]},{"id":"2","name":"b","choices":[{"id":"x","label":"文档"}]},{"id":"3","choices":[{"id":"x","label":"文档"}]}],"notices":[{"id":"1","text":"t","action":"format_disk"}]}"#))
    #expect(butler.asks.map(\.id) == ["2"])
    // An action this app does not know gets no button.
    #expect(butler.notices.first?.action == nil)
    let speech = ButlerStage(butler, scene: .rest).speech
    #expect(speech.title.contains("1 样") && speech.detail == "t")
    #expect(speech.actions == [.nextAsk(0), .dismiss(butler.notices[0])])
}

@MainActor @Test func noticesAboutCopiesOpenThatTab() throws {
    let model = AppModel(interactive: false)
    let butler = Butler(try json(#"{"notices":[{"id":"1","text":"t","action":"duplicates"}]}"#))
    model.butler.show(butler)
    model.butler.accept(try #require(butler.notices.first))
    #expect(model.tidy.tab == .duplicates)
}

@MainActor @Test func whatItFoundNeedsAPlaceToOpen() throws {
    let model = AppModel(interactive: false)
    model.butler.hear(try json(#"{"reply":"找到了","files":[{"name":"a.pdf","path":"Family/文档/a.pdf"},{"name":"b.pdf"}]}"#))
    #expect(model.butler.found.map(\.name) == ["a.pdf"])
    #expect(model.butler.reply == "找到了")
}

// MARK: The page

@MainActor private func stages() -> [ButlerStage] {
    let butler = DemoDisk.butler
    let found = (1...14).map { ButlerDesk.Found(name: "发票 \($0).pdf", path: "/文档/发票 \($0).pdf") }
    let crowded = DemoDisk.crowded, first = DemoDisk.firstDay
    var many = butler, both = butler
    both.stock = first.stock
    many.asks[0] = Butler.Ask(id: "1", name: "a.pdf", why: "", choices: ["甲", "乙", "丙", "丁"].map { Butler.Choice(id: $0, label: $0) })
    return [ButlerStage(butler, scene: .rest), ButlerStage(butler, scene: .ask("1")), ButlerStage(butler, scene: .ask("2")),
            ButlerStage(many, scene: .ask("1")), ButlerStage(butler, scene: .told(butler.asks[0], butler.asks[0].choices[1])),
            ButlerStage(butler, scene: .heard, found: found), ButlerStage(Butler(.null), scene: .rest), ButlerStage(crowded, scene: .rest),
            ButlerStage(first, scene: .rest), ButlerStage(both, scene: .rest)]
        + first.places.map { ButlerStage(first, scene: .place($0.name, done: "")) }
        + both.places.map { ButlerStage(both, scene: .place($0.name, done: $0.done[0].id)) }
        + crowded.places.map { ButlerStage(crowded, scene: .place($0.name, done: $0.done[0].id)) }
        + butler.places.map { ButlerStage(butler, scene: .place($0.name, done: $0.done[0].id)) }
}

/// The smallest window, the usual one, a large screen and an upright one.
private let rooms = [CGSize(width: 996, height: 518), CGSize(width: 1236, height: 658), CGSize(width: 2516, height: 1298), CGSize(width: 996, height: 1258)]

@MainActor @Test func nothingOnTheMapOverlapsOrLeavesTheWindow() {
    for room in rooms {
        for stage in stages() {
            let map = ButlerMap(stage, size: room), frame = CGRect(origin: .zero, size: room).insetBy(dx: -1, dy: -1)
            let around = ButlerMotion.path(ButlerMap.pebble(map.butler), corner: 400)
            #expect(frame.contains(around.boundingRect), "\(stage.shape) \(room)")
            let cells = map.outlines.mapValues { ButlerMotion.path($0, corner: 34) }
            for (id, path) in cells {
                #expect(path.intersection(around).boundingRect.width < 1, "\(id) \(stage.shape) \(room)")
                #expect(frame.contains(path.boundingRect), "\(id) \(stage.shape) \(room)")
                for (other, second) in cells where other > id {
                    #expect(path.intersection(second).boundingRect.width < 1, "\(id) \(other) \(room)")
                }
            }
            for cell in stage.cells {
                let outline = map.outlines[cell.id]!
                #expect(map.labels[cell.id] != nil)
                #expect(cell.piles.allSatisfy(\.gone) || cell.piles.contains { map.spots[$0.id]?.isEmpty == false }, "\(cell.id) \(stage.shape) \(room)")
                for pile in cell.piles where !pile.gone {
                    let spots = map.spots[pile.id] ?? []
                    #expect(spots.count <= pile.count, "\(pile.id) \(stage.shape) \(room)")
                    for spot in spots { #expect(Geometry.contains(outline, spot.point), "\(pile.id) \(stage.shape) \(room)") }
                }
            }
            #expect(map.ring.count == stage.ring.count)
            for point in map.ring { #expect(frame.insetBy(dx: 20, dy: 20).contains(point) && !around.contains(point)) }
        }
    }
}

@MainActor @Test func everyMovementEndsWhereItBelongs() {
    let motion = ButlerMotion(), room = rooms[1]
    for stage in stages() + stages().reversed() {
        let map = ButlerMap(stage, size: room)
        motion.show(stage, map, speechHeight: 140, animated: true)
        // Interrupted halfway, twice, and asked for the same again.
        for _ in 0..<20 { _ = motion.step(1.0 / 120) }
        motion.show(stage, map, speechHeight: 150, animated: true)
        var steps = 0
        while motion.step(1.0 / 120), steps < 1200 { steps += 1 }
        #expect(steps < 600, "still moving after five seconds: \(stage.shape)")
        #expect(motion.misplaced(for: stage, map) == [], "\(stage.shape)")
    }
}

@MainActor @Test func answeringGoesThroughTheQuestionsOnce() {
    let model = AppModel(interactive: false), desk = model.butler
    desk.show(DemoDisk.butler)
    desk.act(.nextAsk(2))
    #expect(desk.scene == .ask("1"))
    desk.act(.skip)
    desk.next()
    // Put off means not asked again on this visit, but still there.
    #expect(desk.scene == .ask("2"))
    desk.press("choice:b")
    #expect(desk.butler?.asks.map(\.id) == ["1"])
    desk.next()
    #expect(desk.scene == .rest)
    #expect(desk.stage?.speech.actions == [.nextAsk(1)])
    desk.act(.nextAsk(1))
    #expect(desk.scene == .ask("1"))
}

@MainActor @Test func puttingBackChangesTheNumbersAtOnce() throws {
    let model = AppModel(interactive: false), desk = model.butler
    desk.show(DemoDisk.butler)
    desk.press("place:影音")
    let first = try #require(desk.butler?.places.first { $0.name == "影音" }?.done.first)
    desk.act(.undo(first))
    #expect(desk.stage?.cells.first?.detail == "24 样")
    #expect(desk.stage?.cells.first?.piles.first?.gone == true)
    desk.rest()
    #expect(desk.stage?.speech.title.contains("257") == true)
}

@MainActor @Test func keysAndEscWalkThePage() {
    let model = AppModel(interactive: false), desk = model.butler
    desk.show(DemoDisk.butler)
    desk.act(.nextAsk(2))
    #expect(!desk.key(36), "Return alone must not answer")
    #expect(desk.key(123))
    #expect(desk.clock.choice == "choice:a")
    #expect(desk.key(124) && desk.clock.choice == "choice:b")
    #expect(desk.key(36))
    if case .told(_, let choice) = desk.scene { #expect(choice?.id == "b") } else { Issue.record("not answered") }
    desk.rest()
    desk.words = "找"
    #expect(!desk.key(124), "typing keeps its keys")
    #expect(desk.escape() && desk.words.isEmpty)
    #expect(!desk.escape())
}

@Test func anOldAnswerWithoutTheNewFieldsStillShows() throws {
    let butler = Butler(try json(#"{"done":[{"id":"1","name":"a","place":"影音 / 电影"},{"id":"2","name":"b","place":""}],"asks":[{"id":"1","name":"x","choices":[{"id":"a","label":"文档 / 合同"}]}]}"#))
    let stage = ButlerStage(butler, scene: .rest)
    #expect(stage.cells.map(\.title).first == "影音")
    #expect(stage.cells.count == 2)
    let ask = ButlerStage(butler, scene: .ask("1"))
    #expect(ask.cells.map(\.title) == ["合同"] && ask.cells.map(\.detail) == ["文档"])
}

@Test func aTitleBreaksWhereItReadsBest() {
    let one = ButlerWords.title("都放好了", width: 300, size: 26)
    #expect(one.lines == 1)
    let two = ButlerWords.title("昨天来的 260 样，都放好了", width: 240, size: 26)
    #expect(two.text == "昨天来的 260 样，\n都放好了")
}

@MainActor @Test func whatYouAnsweredLandsAsTheNewestOne() throws {
    let butler = DemoDisk.butler, ask = butler.asks[0], choice = try #require(ask.choices.first { !$0.kinds.isEmpty && $0.count != nil })
    let before = ButlerStage(butler, scene: .ask(ask.id)), after = ButlerStage(butler, scene: .told(ask, choice))
    let cell = try #require(after.cells.first), old = try #require(before.cells.first { $0.id == cell.id })
    #expect(cell.piles[0].count == old.piles[0].count + 1)
    #expect(cell.detail.contains("\(choice.count! + 1)"))
    let motion = ButlerMotion(), room = rooms[1]
    for stage in [before, after] {
        let map = ButlerMap(stage, size: room)
        motion.show(stage, map, speechHeight: 140, animated: true)
        while motion.step(1.0 / 120) {}
        #expect(motion.misplaced(for: stage, map) == [])
    }
}

// MARK: Pointing, looking for things and large numbers

@MainActor @Test func thePointerAsksTheShapes() {
    for room in rooms {
        for stage in stages() {
            let map = ButlerMap(stage, size: room)
            #expect(map.hit(map.butler.center, in: stage) == .butler)
            for (file, point) in zip(stage.ring, map.ring) { #expect(map.hit(point, in: stage) == .thing("found:" + file.path)) }
            if stage.shape == .close {
                for (id, area) in map.batches { #expect(map.hit(CGPoint(x: area.midX, y: area.midY), in: stage) == .thing(id)) }
            } else {
                for cell in stage.cells { #expect(map.hit(map.labels[cell.id]!, in: stage) == .thing(cell.id), "\(cell.id) \(room)") }
            }
        }
    }
    // Every page has room beside its shapes to press for going back.
    for stage in stages() {
        let map = ButlerMap(stage, size: rooms[1])
        let free = stride(from: 4.0, to: rooms[1].width, by: 12).contains { map.hit(CGPoint(x: $0, y: 4), in: stage) == .nothing }
        #expect(free, "\(stage.shape)")
    }
}

@MainActor @Test func lookingForSomethingNeverJolts() {
    let motion = ButlerMotion(), room = rooms[1], butler = DemoDisk.butler
    let found = (1...14).map { ButlerDesk.Found(name: "\($0).pdf", path: "/\($0).pdf") }
    func show(_ stage: ButlerStage) { motion.show(stage, ButlerMap(stage, size: room), speechHeight: 140, animated: true) }
    show(ButlerStage(butler, scene: .rest))
    // It has been sitting there for ten minutes.
    for _ in 0..<6000 { _ = motion.step(0.1) }
    var before = motion.butlerNow().outline, worst = 0.0, turns = 0, last = 0.0
    for stage in [ButlerStage(butler, scene: .thinking("a")), ButlerStage(butler, scene: .heard, found: found), ButlerStage(butler, scene: .rest)] {
        show(stage)
        for _ in 0..<240 {
            _ = motion.step(1.0 / 120)
            let now = motion.butlerNow().outline
            worst = max(worst, zip(now, before).map { hypot($0.x - $1.x, $0.y - $1.y) }.max()!)
            // A tremble would change its direction many times a second.
            let speed = now[0].x - before[0].x
            if speed * last < 0 { turns += 1 }
            if speed != 0 { last = speed }
            before = now
        }
    }
    #expect(worst < 2.5, "points moved in a 120th of a second")
    #expect(turns < 12)
}

@MainActor @Test func thousandsStayAFewPicturesAndATrueNumber() {
    let crowded = DemoDisk.crowded
    for room in rooms {
        let stage = ButlerStage(crowded, scene: .rest), map = ButlerMap(stage, size: room)
        for (cell, place) in zip(stage.cells, crowded.places) {
            let drawn = cell.piles.reduce(0) { $0 + (map.spots[$1.id]?.count ?? 0) }
            let total = place.done.reduce(0) { $0 + $1.count }
            #expect(drawn <= 100)
            #expect(drawn + (map.more[cell.id]?.count ?? 0) == total, "\(cell.title) \(room)")
            for spot in cell.piles.flatMap({ map.spots[$0.id] ?? [] }) { #expect(spot.scale >= 0.7, "too small to tell: \(cell.title) \(room)") }
            if let more = map.more[cell.id] {
                #expect(Geometry.contains(map.outlines[cell.id]!, more.spot.point))
                // Wide enough for the number, and not over a picture.
                let width = more.slot.width * more.spot.scale
                #expect(width >= Double(Format.count(more.count).count + 1) * 6, "\(cell.title) \(room)")
                for spot in cell.piles.flatMap({ map.spots[$0.id] ?? [] }) where abs(spot.point.y - more.spot.point.y) < 2 { #expect(abs(spot.point.x - more.spot.point.x) > width / 2) }
            }
        }
    }
    #expect(ButlerMap.portion([10, 30, 1], 41) == [10, 30, 1])
    #expect(ButlerMap.portion([10, 30, 1], 20).reduce(0, +) == 20)
    #expect(ButlerMap.portion([0, 0], 0) == [0, 0])
}

@MainActor @Test func theFirstDayShowsWhatIsOnTheDisk() throws {
    let first = DemoDisk.firstDay, stage = ButlerStage(first, scene: .rest)
    #expect(stage.cells.map(\.title) == ["照片", "影音", "文档", "归档"])
    #expect(zip(stage.cells, first.places).allSatisfy { $0.detail.contains(Format.count($1.stock!.count)) })
    #expect(stage.speech.detail.contains(Format.count(first.stock.reduce(0) { $0 + $1.count })))
    #expect(stage.speech.detail.hasPrefix("照片、影音、文档、归档"))
    for room in rooms {
        let map = ButlerMap(stage, size: room)
        for (cell, place) in zip(stage.cells, first.places) {
            #expect((map.spots["stock:" + place.name]?.count ?? 0) + (map.more[cell.id]?.count ?? 0) == place.stock?.count)
        }
    }
    // A place opens though the butler put nothing there, offers nothing to undo, and closes again.
    let model = AppModel(interactive: false), desk = model.butler
    desk.show(first)
    desk.press("place:影音")
    #expect(desk.scene == .place("影音", done: "") && desk.stage?.speech.actions == [.back])
    desk.show(first)
    #expect(desk.scene == .place("影音", done: ""))
    // The first batch that lands there while it is open is shown.
    var later = first
    later.done = [Butler.Done(id: "7", name: "a.mkv", place: "影音 / 电影", undone: false, canUndo: true)]
    desk.show(later)
    #expect(desk.scene == .place("影音", done: "7") && desk.stage?.speech.actions.first == .undo(later.done[0]))
    // Counted again without it: nothing left to look at.
    desk.show(first)
    #expect(desk.scene == .place("影音", done: ""))
    desk.show(Butler(.null))
    #expect(desk.scene == .rest)
}

@Test func whatWasPutAwayIsNotCountedTwice() throws {
    let butler = Butler(try json(#"{"places":[{"name":"影音","count":100,"bytes":5},{"name":"影音","count":7},{"name":"文档","count":0},{"name":"照片库","count":2}],"done":[{"id":"1","name":"a","place":"影音 / 电影","count":30},{"id":"2","name":"b","place":"归档 / 项目","count":4}]}"#))
    #expect(butler.places.map(\.name) == ["照片", "影音", "归档"])
    let stage = ButlerStage(butler, scene: .rest)
    let films = try #require(stage.cells.first { $0.title == "影音" })
    #expect(films.piles.reduce(0) { $0 + $1.of } == 100 && films.detail.contains("100"))
    #expect(stage.cells.last?.detail.contains("4") == true)
}

@Test func theNewestPhotosStandForTheLibrary() throws {
    let one = "0a1b2c3d-0000-4000-8000-000000000001", two = "0a1b2c3d-0000-4000-8000-000000000002"
    let library = [RecentAsset(try json(#"{"id":"\#(one)","type":"IMAGE"}"#)), RecentAsset(try json(#"{"id":"\#(two)","type":"VIDEO"}"#))]
    var butler = DemoDisk.firstDay
    butler.show(library: library)
    let pile = try #require(ButlerStage(butler, scene: .rest).cells.first?.piles.first)
    #expect(pile.previews.map(RecentAsset.smallPath) == [one, two].map { "/api/v1/photos/assets/\($0)/thumbnail?size=thumbnail" })
    #expect([pile.kind(0), pile.kind(1)] == [.photo, .video])
    #expect(butler.stock.filter { $0.name != "照片" } == DemoDisk.firstDay.stock.filter { $0.name != "照片" })
    // Pictures the service chose are kept.
    let photos = try #require(butler.stock.firstIndex { $0.name == "照片" })
    butler.stock[photos].previews = ["Family/a.jpg"]
    let chosen = butler
    butler.show(library: library)
    #expect(butler == chosen)
    // Only a real id becomes an address.
    for bad in ["Family/a.jpg", "immich:", "immich:../../status", "immich:\(one)/../x"] { #expect(RecentAsset.smallPath(bad) == nil, "\(bad)") }
}

@Test func theNumberOfQuestionsIsSaidOnce() throws {
    var butler = DemoDisk.firstDay
    butler.asks = Array(DemoDisk.butler.asks.prefix(1))
    let alone = ButlerStage(butler, scene: .rest).speech
    #expect(alone.title.contains("1 样") && alone.actions == [.nextAsk(0)] && !alone.actions[0].title.contains("1"))
    butler.done = [Butler.Done(id: "7", name: "a.mkv", place: "影音 / 电影", undone: false, canUndo: true)]
    let after = ButlerStage(butler, scene: .rest).speech
    #expect(after.actions == [.nextAsk(1)] && after.actions[0].title.contains("1"))
}

@Test func answersThatArePlacesLookLikeThem() throws {
    let butler = Butler(try json(#"{"asks":[{"id":"1","name":"x","choices":[{"id":"a","label":"照片库","count":9},{"id":"b","label":"影音","count":4},{"id":"c","label":"文档 / 2026"},{"id":"d","label":"归档"}]},{"id":"2","name":"y","choices":[{"id":"a","label":"文档 / 合同"},{"id":"b","label":"文档 / 证件"}]}]}"#))
    let four = ButlerStage(butler, scene: .ask("1")).cells
    #expect(four.map(\.tone) == ["照片", "影音", "文档", "归档"].map(ButlerStage.tone))
    #expect(four.map { $0.piles[0].kind(0) } == [.photo, .episode, .document, .installer])
    // Two answers in the same place must still be told apart.
    let two = ButlerStage(butler, scene: .ask("2")).cells
    #expect(two[0].tone != two[1].tone)
}

@MainActor @Test func whatItFoundLooksLikeWhatItIs() throws {
    let model = AppModel(interactive: false), desk = model.butler
    desk.show(DemoDisk.butler)
    desk.hear(try json(#"{"files":[{"name":"a.rmvb","path":"F/a.rmvb"},{"name":"v1.2","path":"F/v1.2","kind":"folder"},{"name":"b.pdf","path":"F/b.pdf","kind":"card"},{"name":"c.jpg","path":"F/c.jpg","kind":"other"}]}"#))
    #expect(desk.found.map(\.drawn) == [.video, .folder, .card, .photo])
}

@MainActor @Test func aFolderSaysHowManyAreInIt() throws {
    let desk = AppModel(interactive: false).butler
    desk.show(DemoDisk.butler)
    desk.hear(try json(#"{"reply":"找到 614 个","total":614,"files":[{"name":"课程","path":"F/课程","kind":"folder","inside":607},{"name":"a.pdf","path":"F/a.pdf"}]}"#))
    #expect(desk.found[0].label.contains("课程") && desk.found[0].label.contains("607"))
    #expect(desk.found[1].label == "a.pdf" && desk.stage?.speech.title == "找到 614 个")
}

@MainActor @Test func aRefusalSaysWhy() {
    let plain = HeirloomError.server(409, "x").title
    let codes = ["not_ready", "name_taken", "same_there", "changed", "gone", "finder_not_allowed"]
    let said = codes.map { ButlerDesk.refusal(HeirloomError.server(409, $0)) }
    #expect(Set(said).count == codes.count && !said.contains(plain))
    #expect(ButlerDesk.refusal(HeirloomError.server(500, "x")) == plain)
    #expect(ButlerDesk.refusal(HeirloomError.offline) == HeirloomError.offline.title)
}

@Test func aDiskThatCannotBeReadIsNotNothingToDo() throws {
    var butler = DemoDisk.firstDay
    let unread = Butler(try json(#"{"disk":false}"#))
    #expect(butler.disk && !unread.disk)
    let calm = ButlerStage(butler, scene: .rest).speech
    butler.disk = false
    let gone = ButlerStage(butler, scene: .rest).speech
    #expect(gone.title != calm.title && gone.detail != calm.detail && gone.actions.isEmpty)
}

@Test func aBatchHalfMovedIsNotAllPutAway() throws {
    let row = #"{"id":"1","name":"a","place":"文档","count":89,"planned":161,"partial":true,"why":"72 个没挪"}"#
    let ask = #"{"id":"2","name":"b","choices":[{"id":"x","label":"文档"}]}"#
    let butler = Butler(try json(#"{"done":[\#(row)],"asks":[\#(ask)],"notices":[{"id":"n","text":"72 个没挪"}]}"#))
    let speech = ButlerStage(butler, scene: .rest).speech
    #expect(speech.title.contains("89") && !speech.title.contains("都") && speech.detail == "72 个没挪")
    #expect(speech.actions == [.nextAsk(1), .dismiss(butler.notices[0])])
}

@Test func theMacMiniSaysItselfWhyNot() {
    func failed(_ status: Int, _ body: String, _ path: String = "/api/v1/butler/answer") -> HeirloomError {
        HeirloomClient.failure(status, Data(body.utf8), path)
    }
    #expect(failed(503, #"{"error":"disk_unavailable","text":"读不到"}"#) == .refused("disk_unavailable", "读不到"))
    #expect(HeirloomError.refused("busy", "稍等").title == "稍等")
    #expect(failed(400, #"{"error":"bad_id"}"#) == .server(400, "bad_id"))
    #expect(failed(503, #"{"error":"finder_error"}"#) == .server(503, "finder_error"))
    #expect(failed(401, #"{"error":"x","text":"y"}"#) == .unauthorized)
    #expect(failed(503, #"{"error":"status_not_ready","text":"y"}"#, "/api/v1/status") == .notReady)
}

@Test func whileItMovesItAsksForNothingMore() throws {
    let idle = Butler(try json(#"{"state":"idle"}"#)), moving = Butler(try json(#"{"state":"working"}"#))
    #expect(!ButlerStage(idle, scene: .rest).speech.detail.isEmpty)
    let speech = ButlerStage(moving, scene: .rest).speech
    #expect(speech.detail.isEmpty && speech.actions.isEmpty && speech.title != ButlerStage(idle, scene: .rest).speech.title)
}

/// The page used to keep the long wait it had begun before the answer, and said "正在放…" for up
/// to half a minute after a move of one second.
@MainActor @Test func aMoveIsFollowedUntilItIsDone() async throws {
    var answered = false, looks = 0
    let mini = try FakeMacMini { method, path in
        if path.hasSuffix("/health") { return (200, #"{"version":"0.6.0"}"#) }
        if method == "POST" { answered = true; return (202, "{}") }
        guard path.hasSuffix("/butler") else { return (404, "{}") }
        guard answered else {
            return (200, #"{"state":"idle","asks":[{"id":"1","name":"a","choices":[{"id":"x","label":"归档"}]}]}"#)
        }
        looks += 1
        return (200, looks == 1 ? #"{"state":"working"}"# : #"{"state":"idle","done":[{"id":"j","name":"a","place":"归档","can_undo":true}]}"#)
    }
    let model = AppModel(interactive: false, pairing: Pairing(serverURL: try await mini.start(), token: "t"))
    let desk = model.butler
    defer { desk.stopWatching(); mini.stop() }
    func until(_ seconds: Double, _ true_: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !true_(), Date() < end { try? await Task.sleep(for: .milliseconds(50)) }
        return true_()
    }
    desk.watch()
    #expect(await until(10) { desk.butler?.asks.count == 1 })
    let ask = try #require(desk.butler?.asks.first)
    desk.answer(ask, ask.choices[0])
    #expect(await until(10) { desk.butler?.working == true })
    #expect(await until(10) { desk.butler?.working == false && desk.butler?.done.count == 1 })
}

@Test func jevIsTheModelUnlessAnotherWasChosen() throws {
    #expect(ButlerSettings(.null).provider == .typesafe)
    #expect(ButlerSettings(try json(#"{"provider":"somebody_new"}"#)).provider == .typesafe)
    #expect(ButlerSettings(try json(#"{"provider":"deepseek"}"#)).provider == .deepseek)
    #expect(ButlerSettings.Provider.allCases.first == .typesafe && ButlerSettings.Provider.typesafe.needsKey)
}

@Test func onlyWhatTheMacMiniCanDoIsOffered() throws {
    let plain = ButlerSettings(try json(#"{"ai":true,"send_text":false}"#))
    #expect(plain.providers == [.typesafe] && !plain.readsText && !plain.answersArslan)
    let more = ButlerSettings(try json(#"{"can":["typesafe","local","send_text","arslan","fly"],"limit_reached":true}"#))
    #expect(more.providers == [.typesafe, .local] && more.readsText && more.answersArslan && more.limitReached)
    #expect(Set(["payment_needed", "key_forbidden", "unreachable", "limit", "key_rejected"].map { ButlerSettings.trouble($0) }).count == 5)
}

@MainActor @Test func askingToUndoShowsTheBatchAndUndoesNothing() throws {
    let model = AppModel(interactive: false)
    let desk = model.butler
    desk.show(DemoDisk.butler)
    desk.hear(try json(#"{"intent":"undo","undo_id":"4","reply":"最近的是发票","found":[]}"#))
    #expect(desk.scene == .place("文档", done: "4"))
    #expect(desk.butler?.done.contains { $0.undone } == false)
    // One that cannot be put back is only answered.
    desk.hear(try json(#"{"intent":"undo","undo_id":"1","reply":"这批放不回去","found":[]}"#))
    #expect(desk.scene == .heard && desk.reply == "这批放不回去")
}

@MainActor @Test func thePhotosAreOneStepFromTheButler() throws {
    let model = AppModel(interactive: false)
    model.present(DemoDisk.tree(scannedAt: Date()), mode: nil, theme: .named("abyss"), focus: 0, mapSize: CGSize(width: 900, height: 700))
    model.photos.showDemo()
    let desk = model.butler
    desk.show(DemoDisk.firstDay)
    desk.press("place:照片")
    #expect(desk.stage?.speech.actions == [.photos, .back])
    model.showsDropOffPage = true
    desk.act(.photos)
    #expect(!model.showsDropOffPage && model.showsPhotos && !model.showsImmich)
}
