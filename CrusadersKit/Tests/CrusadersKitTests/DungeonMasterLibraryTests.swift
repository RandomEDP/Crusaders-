import XCTest
@testable import CrusadersKit

private let sam = CampaignMember(id: "player-sam", name: "Sam",
                                 character: CampaignCharacter(id: UUID(), name: "Thorin", summary: "Level 1 Hill Dwarf Fighter"))

final class DungeonMasterLibraryTests: XCTestCase {
    // MARK: Sessions

    func testSessionsListEverySessionSoFarAndTheNextNewestFirst() {
        XCTAssertEqual(DungeonMasterLibrary.sessionNumbers(currentSession: 1), [2, 1])
        XCTAssertEqual(DungeonMasterLibrary.sessionNumbers(currentSession: 3), [4, 3, 2, 1])
        XCTAssertEqual(DungeonMasterLibrary.sessionNumbers(currentSession: 0), [2, 1])
    }

    func testEachSessionHoldsItsOwnNotesPages() throws {
        var library = DungeonMasterLibrary()
        let start = Date(timeIntervalSince1970: 1000)
        let prep = try library.saveSessionPage(title: "Prep", text: "Goblins in the cave", session: 1, now: start)
        let recap = try library.saveSessionPage(title: "What happened", text: "They fled", session: 1,
                                                now: start.addingTimeInterval(60))
        try library.saveSessionPage(title: "", text: "Ambush on the road", session: 2)

        XCTAssertEqual(library.pages(inSession: 1).map(\.id), [prep.id, recap.id], "oldest first, like a notebook")
        XCTAssertEqual(library.pages(inSession: 2).map(\.heading), ["Ambush on the road"], "untitled pages use their first line")
        XCTAssertTrue(library.pages(inSession: 3).isEmpty)
    }

    func testPagesCanBeChangedButNotLeftEmpty() throws {
        var library = DungeonMasterLibrary()
        XCTAssertThrowsError(try library.saveSessionPage(title: "  ", text: "\n", session: 1)) {
            XCTAssertEqual($0 as? DungeonMasterLibraryError, .emptyPage)
        }
        let page = try library.saveSessionPage(title: "Prep", text: "Goblins", session: 1, now: Date(timeIntervalSince1970: 0))
        let later = Date(timeIntervalSince1970: 500)
        let changed = try library.saveSessionPage(id: page.id, title: " Prep ", text: "Goblins and a troll", session: 1, now: later)
        XCTAssertEqual(changed.id, page.id)
        XCTAssertEqual(changed.title, "Prep")
        XCTAssertEqual(changed.text, "Goblins and a troll")
        XCTAssertEqual(changed.createdAt, page.createdAt)
        XCTAssertEqual(changed.updatedAt, later)
        XCTAssertEqual(library.sessionPages.count, 1)
        XCTAssertThrowsError(try library.saveSessionPage(id: UUID(), title: "x", text: "y", session: 1)) {
            XCTAssertEqual($0 as? DungeonMasterLibraryError, .pageNotFound)
        }
        library.deleteSessionPage(page.id)
        XCTAssertTrue(library.isEmpty)
    }

    func testSessionsCanBeNamed() {
        var library = DungeonMasterLibrary()
        library.nameSession(3, "  The Goblin Caves ")
        XCTAssertEqual(library.sessionName(3), "The Goblin Caves")
        XCTAssertEqual(library.sessionName(2), "")
        library.nameSession(3, " ")
        XCTAssertTrue(library.sessionNames.isEmpty)
    }

    // MARK: Narrative

    func testPlotThreadsNeedANameAndMoveThroughTheStory() throws {
        var library = DungeonMasterLibrary()
        XCTAssertThrowsError(try library.saveThread(PlotThread(title: " "))) {
            XCTAssertEqual($0 as? DungeonMasterLibraryError, .emptyTitle)
        }
        let secret = PlotThread(title: " The duke's twin ", notes: "Reveal at the feast", plannedSession: 3)
        try library.saveThread(secret)
        try library.saveThread(PlotThread(title: "Dragon wakes"))
        XCTAssertEqual(library.narrative.threads.map(\.title), ["The duke's twin", "Dragon wakes"])
        XCTAssertEqual(library.narrative.threads(.planned).count, 2)

        try library.setStatus(.inPlay, ofThread: secret.id)
        XCTAssertEqual(library.narrative.threads(.inPlay).map(\.id), [secret.id])

        var edited = try XCTUnwrap(library.narrative.threads.first)
        edited.plannedSession = 0
        try library.saveThread(edited)
        XCTAssertEqual(library.narrative.threads.count, 2, "saving a thread again changes it")
        XCTAssertEqual(library.narrative.threads.first?.plannedSession, 1, "sessions start at 1")

        XCTAssertThrowsError(try library.setStatus(.resolved, ofThread: UUID())) {
            XCTAssertEqual($0 as? DungeonMasterLibraryError, .threadNotFound)
        }
        library.deleteThread(secret.id)
        XCTAssertEqual(library.narrative.threads.map(\.title), ["Dragon wakes"])
    }

    func testASessionShowsTheUnresolvedThreadsPlannedForIt() throws {
        var library = DungeonMasterLibrary()
        let feast = PlotThread(title: "The feast", plannedSession: 2)
        let done = PlotThread(title: "Old quest", status: .resolved, plannedSession: 2)
        try library.saveThread(feast)
        try library.saveThread(done)
        try library.saveThread(PlotThread(title: "Later", plannedSession: 5))
        XCTAssertEqual(library.narrative.threads(plannedFor: 2).map(\.title), ["The feast"])
    }

    func testTheOutlineIsTrimmed() {
        var library = DungeonMasterLibrary()
        library.setOutline("  A lich wants the crown.\n")
        XCTAssertEqual(library.narrative.outline, "A lich wants the crown.")
        XCTAssertFalse(library.isEmpty)
    }

    // MARK: Players

    func testNotesAboutAPlayerAreTaggedWithTheSessionAndKeepTheirNames() throws {
        var library = DungeonMasterLibrary()
        let first = try library.savePlayerNote(title: "Backstory", text: "Looking for his brother", about: sam, session: 1)
        let second = try library.savePlayerNote(title: "", text: "Hates goblins", about: sam, session: 3)
        XCTAssertEqual(first.session, 1)
        XCTAssertEqual(library.notes(about: sam.id).map(\.id), [second.id, first.id], "newest session first")
        XCTAssertEqual(library.notebook(for: sam.id)?.playerName, "Sam")
        XCTAssertEqual(library.notebook(for: sam.id)?.characterName, "Thorin")
        XCTAssertTrue(library.notes(about: "someone-else").isEmpty)

        let edited = try library.savePlayerNote(id: first.id, title: "Backstory", text: "Found his brother",
                                                about: sam, session: 4)
        XCTAssertEqual(edited.session, 1, "editing keeps the session it was written in")
    }

    func testNotesOnPlayersWhoLeftAreKept() throws {
        var library = DungeonMasterLibrary()
        try library.savePlayerNote(title: "Owes the guild", text: "", about: sam, session: 1)
        XCTAssertTrue(library.formerPlayers(current: [sam]).isEmpty)
        let former = library.formerPlayers(current: [])
        XCTAssertEqual(former.map(\.id), [sam.id])
        XCTAssertEqual(former.first?.notebook.characterName, "Thorin")

        let note = try XCTUnwrap(library.notes(about: sam.id).first)
        library.deletePlayerNote(note.id, about: sam.id)
        XCTAssertNil(library.notebook(for: sam.id), "an emptied notebook goes")
        XCTAssertTrue(library.isEmpty)
    }

    // MARK: Maps

    func testTheDMsMapsUseTheSameRulesWithoutTheCharactersPictureCap() throws {
        var library = DungeonMasterLibrary()
        let map = try library.changeMaps { try $0.addMap(title: " The Realm ") }
        XCTAssertEqual(library.maps.map(\.title), ["The Realm"])
        try library.changeMaps { try $0.savePlace(MapPlace(name: "Highcrown", kind: .kingdom, x: 2, y: 0.5), onMap: map.id) }
        XCTAssertEqual(library.maps.first?.places.first?.x, 1, "pins stay on the picture")

        // Three full-size pictures: more than a character may keep, but each DM map has its own record.
        let big = Data(repeating: 1, count: MapPictureLimits.maxBytes)
        let second = try library.changeMaps { try $0.addMap(title: "Map 2") }
        let third = try library.changeMaps { try $0.addMap(title: "Map 3") }
        for target in [map, second, third] {
            try library.changeMaps { try $0.setPicture(big, ofMap: target.id) }
        }
        XCTAssertEqual(library.mapBook.pictureBytes, 3 * MapPictureLimits.maxBytes)
        XCTAssertGreaterThan(library.mapBook.pictureBytes, MapPictureLimits.totalBytes)

        XCTAssertThrowsError(try library.changeMaps {
            try $0.setPicture(Data(repeating: 1, count: MapPictureLimits.maxBytes + 1), ofMap: map.id)
        }) { XCTAssertEqual($0 as? CampaignLibraryError, .pictureTooLarge) }
    }

    func testAMapBookWithAnAllowanceRefusesPicturesOverIt() throws {
        var book = WorldMapBook(pictureAllowance: 250_000)
        let one = try book.addMap(title: "One")
        let two = try book.addMap(title: "Two")
        try book.setPicture(Data(repeating: 1, count: 150_000), ofMap: one.id)
        XCTAssertThrowsError(try book.setPicture(Data(repeating: 1, count: 150_000), ofMap: two.id)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .mapPicturesFull)
        }
        try book.setPicture(Data(repeating: 1, count: 200_000), ofMap: one.id)
        XCTAssertEqual(book.pictureBytes, 200_000, "replacing a picture only counts the new one")
    }

    // MARK: Size and saving

    func testWritingTooBigForItsRecordIsRefused() throws {
        var library = DungeonMasterLibrary()
        try library.checkSize()
        let huge = String(repeating: "dragon ", count: DungeonMasterLibrary.maxTextBytes / 7 + 10)
        try library.saveSessionPage(title: "Epic", text: huge, session: 1)
        XCTAssertThrowsError(try library.checkSize()) { XCTAssertEqual($0 as? DungeonMasterLibraryError, .full) }

        // Map pictures don't count: they're saved in their own records.
        var withMap = DungeonMasterLibrary()
        let map = try withMap.changeMaps { try $0.addMap(title: "Realm") }
        try withMap.changeMaps { try $0.setPicture(Data(repeating: 1, count: MapPictureLimits.maxBytes), ofMap: map.id) }
        XCTAssertLessThan(withMap.writingBytes, 1000)
    }

    func testALibraryRoundTripsAndSkipsWhatItCantRead() throws {
        var library = DungeonMasterLibrary()
        try library.saveSessionPage(title: "Prep", text: "Goblins", session: 2)
        library.nameSession(2, "Caves")
        library.setOutline("A lich")
        try library.saveThread(PlotThread(title: "Twin", plannedSession: 2))
        try library.savePlayerNote(title: "Hook", text: "Brother", about: sam, session: 1)
        let data = try JSONEncoder().encode(library)
        XCTAssertEqual(try JSONDecoder().decode(DungeonMasterLibrary.self, from: data), library)

        let partly = Data(#"{"sessionPages": "not a list", "narrative": {"outline": "Kept"}}"#.utf8)
        let decoded = try JSONDecoder().decode(DungeonMasterLibrary.self, from: partly)
        XCTAssertTrue(decoded.sessionPages.isEmpty)
        XCTAssertEqual(decoded.narrative.outline, "Kept")
    }

    func testALibraryIsSavedAsOneWritingRecordAndOneRecordPerMap() throws {
        var library = DungeonMasterLibrary()
        try library.saveSessionPage(title: "Prep", text: "Goblins", session: 1)
        let realm = try library.changeMaps { try $0.addMap(title: "Realm") }
        let city = try library.changeMaps { try $0.addMap(title: "City") }

        let records = DungeonMasterLibraryRecord.records(for: library, code: "123456")
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(records.map(\.recordID), [DungeonMasterLibraryRecord.writingID(code: "123456"), realm.id, city.id])
        if case .writing(let writing) = records[0].content {
            XCTAssertTrue(writing.maps.isEmpty, "pictures stay out of the writing record")
        } else {
            XCTFail("the first record is the writing")
        }

        let other = DungeonMasterLibraryRecord.records(for: DungeonMasterLibrary(sessionNames: [1: "Start"]), code: "999999")
        let decoded = try (records + other).map { try XCTUnwrap(DungeonMasterLibraryRecord.decode(try $0.encoded())) }
        let libraries = DungeonMasterLibraryRecord.libraries(from: decoded)
        XCTAssertEqual(libraries["123456"], library)
        XCTAssertEqual(libraries["999999"]?.sessionName(1), "Start")

        // A map record that arrives before its writing record still lands in the right library.
        let mapsFirst = DungeonMasterLibraryRecord.libraries(from: [records[1], records[0]])
        XCTAssertEqual(mapsFirst["123456"]?.maps.map(\.id), [realm.id])
        XCTAssertEqual(mapsFirst["123456"]?.sessionPages.count, 1)
    }

    func testRecordsAndCharactersAreNeverMistakenForEachOther() throws {
        let record = DungeonMasterLibraryRecord(campaignCode: "123456", content: .writing(DungeonMasterLibrary()))
        XCTAssertThrowsError(try CharacterCoding.decode(try record.encoded()),
                             "older apps read these rows as characters and must skip them")
        let character = PlayerCharacter(name: "Aria", race: "Elf", characterClass: "Wizard")
        XCTAssertNil(DungeonMasterLibraryRecord.decode(try CharacterCoding.encode(character)))
        XCTAssertNil(DungeonMasterLibraryRecord.decode(Data("not json".utf8)))
    }

    func testTheWritingRecordIdIsTheSameEverywhereForACampaign() {
        let id = DungeonMasterLibraryRecord.writingID(code: "123456")
        XCTAssertEqual(id, DungeonMasterLibraryRecord.writingID(code: "123456"))
        XCTAssertNotEqual(id, DungeonMasterLibraryRecord.writingID(code: "123457"))
        XCTAssertNotEqual(id, DungeonMasterLibraryRecord.writingID(code: "654321"))
    }

    @MainActor
    func testTheInMemoryStoreDropsEmptiedLibraries() throws {
        let store = InMemoryDungeonMasterLibraryStore()
        var library = DungeonMasterLibrary()
        library.setOutline("A lich")
        try store.saveDungeonMasterLibrary(library, code: "123456")
        XCTAssertEqual(try store.loadDungeonMasterLibraries()["123456"], library)
        try store.saveDungeonMasterLibrary(DungeonMasterLibrary(), code: "123456")
        XCTAssertTrue(try store.loadDungeonMasterLibraries().isEmpty)
    }
}
