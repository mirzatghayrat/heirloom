import Foundation
import Testing
@testable import Heirloom

private func json(_ text: String) throws -> JSON { try JSON.parse(Data(text.utf8)) }

private let twoGroups = #"""
{"state":"ready","scan_id":"s1","groups":[
 {"id":"a","kind":"renamed","name":"网盘","files":10,"bytes":1000,"suggested":1,
  "sides":[{"label":"A"},{"label":"B"}]},
 {"id":"b","kind":"folders","name":"相册","files":3,"bytes":50,"suggested":0,
  "sides":[{"label":"C"},{"label":"D"}]}]}
"""#

@MainActor @Test func whatIsUnsureOrUnknownIsNeverPickedByItself() throws {
    let model = AppModel(interactive: false)
    let tidy = TidyDesk(model: model)
    tidy.show(FoundPhotos(try json(#"{"state":"ready","scan_id":"s1","groups":[{"id":"camera","photos":5,"videos":1},{"id":"unsure","photos":7},{"id":"scans","photos":9},{"id":"phone","photos":0}]}"#)))
    #expect(tidy.pickedGroups.map(\.id) == ["camera"])
    #expect(tidy.pickedCount == 6)
    // A group with nothing in it is not listed.
    #expect(tidy.found?.groups.map(\.id) == ["camera", "unsure", "scans"])
    let unsure = try #require(tidy.found?.groups.first { $0.id == "unsure" })
    tidy.flip(unsure)
    #expect(tidy.pickedCount == 13)
}

@MainActor @Test func picksDoNotCarryOverToANewSearch() throws {
    let model = AppModel(interactive: false)
    let tidy = TidyDesk(model: model)
    tidy.show(DuplicateFiles(try json(twoGroups)))
    let first = try #require(tidy.duplicates?.groups.first)
    tidy.choices.keep(0, in: first)
    tidy.confirming = true
    // The same search read again keeps what was picked.
    tidy.show(DuplicateFiles(try json(twoGroups)))
    #expect(tidy.choices.choice(first) == .keep(0))
    #expect(tidy.confirming)
    tidy.show(DuplicateFiles(try json(twoGroups.replacingOccurrences(of: "s1", with: "s2"))))
    #expect(tidy.choices.choice(first) == .keep(1))
    #expect(!tidy.confirming)
}

@Test func theSuggestedCopyStaysAndKeepingBothMovesNothing() throws {
    let groups = DuplicateFiles(try json(twoGroups)).groups
    var choices = DuplicateChoices()
    #expect(choices.picks(groups).map(\.keep) == [1, 0])
    #expect(choices.stays(1, in: groups[0]))
    #expect(!choices.stays(0, in: groups[0]))
    choices.toggleBoth(groups[0])
    #expect(choices.picks(groups).map(\.group.id) == ["b"])
    #expect(choices.stays(0, in: groups[0]) && choices.stays(1, in: groups[0]))
    choices.toggleBoth(groups[0])
    #expect(choices.choice(groups[0]) == .keep(1))
}

@Test func aGroupThatCannotNameBothPlacesIsNotOffered() throws {
    let found = DuplicateFiles(try json(#"{"state":"ready","groups":[{"id":"a","files":2,"sides":[{"label":"A"}]},{"id":"b","files":2,"sides":[{"label":"A"},{"label":""}]},{"id":"c","files":0,"sides":[{"label":"A"},{"label":"B"}]},{"files":2,"sides":[{"label":"A"},{"label":"B"}]}]}"#))
    #expect(found.groups.isEmpty)
}

@Test func anEmptyAnswerMeansNothingWasSearchedAndNothingCanBeConnected() {
    let found = FoundPhotos(.null)
    #expect(found.state == .none)
    #expect(!found.canConnect)
    #expect(!found.auto)
    #expect(DuplicateFiles(.null).state == .none)
    #expect(!TrashRun(.null).running)
}

@Test func theEndOfTheMoveSaysWhatStayedWhere() throws {
    let whole = TidyDesk.summary(TrashRun(try json(#"{"state":"done","moved":1200,"skipped":[]}"#)))
    #expect(whole.contains("1,200"))
    #expect(!whole.contains("没有动"))
    let partly = TidyDesk.summary(TrashRun(try json(#"{"state":"stopped","moved":5,"skipped":[{"path":"x"}],"error":"finder_not_allowed"}"#)))
    #expect(partly.contains("没有动") && partly.contains("剩下的没动"))
    let refused = TidyDesk.summary(TrashRun(try json(#"{"state":"stopped","moved":0,"error":"finder_not_allowed"}"#)))
    #expect(refused.contains("什么都没动"))
}

@Test func whatThePhotoLibraryShowsNeverGoesToTheTrash() throws {
    // The suggestion itself is wrong here: it would keep the copy outside the library.
    let groups = DuplicateFiles(try json(#"{"state":"ready","groups":[{"id":"one","files":4,"suggested":0,"sides":[{"label":"A"},{"label":"B","in_library":true}]},{"id":"two","files":4,"suggested":0,"sides":[{"label":"A","in_library":true},{"label":"B","in_library":true}]}]}"#)).groups
    var choices = DuplicateChoices()
    #expect(choices.picks(groups).map(\.group.id) == ["one"])
    #expect(choices.picks(groups).map(\.keep) == [1])
    choices.keep(0, in: groups[0])
    #expect(choices.choice(groups[0]) == .keep(1))
    choices.keep(0, in: groups[1])
    #expect(choices.choice(groups[1]) == .both)
    choices.toggleBoth(groups[1])
    #expect(choices.choice(groups[1]) == .both)
}

@MainActor @Test func photosOnASourceTheLibraryCannotSeeAreNotCountedAsConnectable() throws {
    let tidy = TidyDesk(model: AppModel(interactive: false))
    let found = FoundPhotos(try json(#"{"state":"ready","scan_id":"s","can_connect":true,"not_mounted":["网盘"],"groups":[{"id":"camera","photos":100,"waiting":40,"along":3},{"id":"unsure","photos":9,"waiting":9}]}"#))
    tidy.show(found)
    #expect(tidy.pickedCount == 60)
    let notes = FoundPhotosView.notes(found)
    #expect(notes.count == 2)
    #expect(notes[0].contains("网盘") && notes[0].contains("49"))
    #expect(notes[1].contains("3"))
}

@Test func puttingBackSaysSo() throws {
    let text = TidyDesk.summary(TrashRun(try json(#"{"state":"done","kind":"restore","moved":12,"skipped":[{"path":"x"}]}"#)))
    #expect(text.contains("放回") && text.contains("1 个没能放回"))
}

@MainActor @Test func anAnswerAboutAnEarlierJobIsNotTakenForTheEndOfThisOne() throws {
    let tidy = TidyDesk(model: AppModel(interactive: false))
    tidy.run = TrashRun(try json(#"{"state":"running","job":"new","total":9}"#))
    #expect(tidy.report(TrashRun(try json(#"{"state":"done","job":"old","moved":4}"#))) == nil)
    #expect(tidy.run?.running == true)
    let end = tidy.report(TrashRun(try json(#"{"state":"done","job":"new","moved":9}"#)))
    #expect(end?.contains("9") == true)
    #expect(tidy.report(TrashRun(try json(#"{"state":"done","job":"new","moved":9}"#))) == nil)
}

@MainActor @Test func choicesDoNotChangeWhileTheQuestionIsOpen() throws {
    let tidy = TidyDesk(model: AppModel(interactive: false))
    tidy.show(DuplicateFiles(try json(twoGroups)))
    let group = try #require(tidy.duplicates?.groups.first)
    tidy.confirming = true
    tidy.keep(0, in: group)
    tidy.toggleBoth(group)
    #expect(tidy.choices.choice(group) == .keep(1))
    tidy.confirming = false
    tidy.keep(0, in: group)
    #expect(tidy.choices.choice(group) == .keep(0))
}
