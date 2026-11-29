import XCTest
@testable import CrusadersKit

private func words(_ count: Int) -> String {
    Array(repeating: "word", count: count).joined(separator: " ")
}

private let limits = LibraryWordLimits(natureBonus: 3, wisdom: 12, intelligence: 15)

final class LibraryWordLimitTests: XCTestCase {
    func testWordsAreCountedBetweenSpacesAndNewLines() {
        XCTAssertEqual(WordCount.count(""), 0)
        XCTAssertEqual(WordCount.count("   \n "), 0)
        XCTAssertEqual(WordCount.count("The  goblin\nking's   lair"), 4)
    }

    func testCreaturesGet50WordsPerNaturePointWithAMinimumOf50() {
        XCTAssertEqual(limits.creatureWords, 150)
        XCTAssertEqual(LibraryWordLimits(natureBonus: 0, wisdom: 10, intelligence: 10).creatureWords, 50)
        XCTAssertEqual(LibraryWordLimits(natureBonus: -2, wisdom: 10, intelligence: 10).creatureWords, 50)
        XCTAssertTrue(LibraryWordLimits(natureBonus: -2, wisdom: 10, intelligence: 10)
            .explanation(for: .creatures).contains("minimum of 50"))
        XCTAssertEqual(limits.explanation(for: .creatures), "Up to 150 words each (50 × Nature +3).")
    }

    func testNotesGet100WordsPerSessionForTheHigherOfWisdomAndIntelligence() {
        XCTAssertEqual(limits.notesWordsPerSession, 1500)
        XCTAssertEqual(limits.notesAbility, .int)
        let wise = LibraryWordLimits(natureBonus: 0, wisdom: 17, intelligence: 9)
        XCTAssertEqual(wise.notesWordsPerSession, 1700)
        XCTAssertEqual(wise.notesAbility, .wis)
        XCTAssertEqual(wise.explanation(for: .notes), "1700 words each session (100 × Wisdom 17).")
    }

    func testLimitsComeFromTheCharacterSheet() {
        // No class: proficiency +2. Intelligence 14 (+2) and proficient in Nature: +4.
        let character = PlayerCharacter(name: "Aria", race: "", characterClass: "",
                                        baseAbilityScores: AbilityScores(str: 10, dex: 10, con: 10, int: 14, wis: 16, cha: 10),
                                        skillProficiencies: [.nature])
        let fromSheet = LibraryWordLimits(sheet: CharacterSheet(character: character))
        XCTAssertEqual(fromSheet.natureBonus, 4)
        XCTAssertEqual(fromSheet.creatureWords, 200)
        XCTAssertEqual(fromSheet.notesWordsPerSession, 1600)
    }

    func testImportedSheetsUseTheirPrintedNumbers() {
        var imported = ImportedSheet()
        imported.skills = [.init(skill: .nature, bonus: 6, proficiency: .expertise)]
        imported.abilities = [.init(ability: .int, score: 18, modifier: 4), .init(ability: .wis, score: 8, modifier: -1)]
        let character = PlayerCharacter(name: "Vex", race: "", characterClass: "", importedSheet: imported)
        let fromSheet = LibraryWordLimits(sheet: CharacterSheet(character: character))
        XCTAssertEqual(fromSheet.creatureWords, 300)
        XCTAssertEqual(fromSheet.notesWordsPerSession, 1800)
    }
}

final class CampaignLibraryEntryTests: XCTestCase {
    func testCreaturesNeedANameAndStayUnderTheirLimit() throws {
        var library = CampaignLibrary()
        XCTAssertThrowsError(try library.save(title: "  ", text: "Big", in: .creatures, limits: limits, session: 1)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .emptyTitle)
        }
        XCTAssertThrowsError(try library.save(title: "Owlbear", text: words(151), in: .creatures, limits: limits, session: 1)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .tooManyWords(limit: 150))
        }
        let owlbear = try library.save(title: " Owlbear ", text: words(150), in: .creatures, limits: limits, session: 1)
        XCTAssertEqual(owlbear.title, "Owlbear")
        XCTAssertEqual(library.creatures.count, 1)

        // Editing keeps the same entry.
        try library.save(id: owlbear.id, title: "Owlbear", text: "Hugs hard.", in: .creatures, limits: limits, session: 2)
        XCTAssertEqual(library.creatures.map(\.text), ["Hugs hard."])
        XCTAssertEqual(library.creatures.first?.session, 1)

        library.deleteEntry(id: owlbear.id, from: .creatures)
        XCTAssertTrue(library.creatures.isEmpty)
        XCTAssertThrowsError(try library.save(id: owlbear.id, title: "Owlbear", text: "", in: .creatures, limits: limits, session: 2)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .entryNotFound)
        }
    }

    func testCharactersHaveAFixedLimit() throws {
        var library = CampaignLibrary()
        XCTAssertThrowsError(try library.save(title: "Old Bram", text: words(1001), in: .characters, limits: limits, session: 1))
        try library.save(title: "Old Bram", text: "Innkeeper at the Gilded Goose.", in: .characters, limits: limits, session: 1)
        XCTAssertEqual(library.characters.map(\.title), ["Old Bram"])
    }

    func testNotesShareOneAllowanceEachSession() throws {
        var library = CampaignLibrary()
        XCTAssertThrowsError(try library.save(title: "", text: " ", in: .notes, limits: limits, session: 1)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .emptyText)
        }
        let first = try library.save(title: "", text: words(1000), in: .notes, limits: limits, session: 1)
        XCTAssertEqual(library.notesWordsLeft(inSession: 1, limits: limits), 500)
        XCTAssertThrowsError(try library.save(title: "More", text: words(501), in: .notes, limits: limits, session: 1)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .sessionWordsUsedUp(left: 500))
        }
        try library.save(title: "More", text: words(500), in: .notes, limits: limits, session: 1)
        XCTAssertEqual(library.notesWordsLeft(inSession: 1, limits: limits), 0)

        // Rewriting this session's note can use its own words again, but no more.
        try library.save(id: first.id, title: "", text: words(900), in: .notes, limits: limits, session: 1)
        XCTAssertEqual(library.notesWordsLeft(inSession: 1, limits: limits), 100)
        XCTAssertThrowsError(try library.save(id: first.id, title: "", text: words(1001), in: .notes, limits: limits, session: 1))

        // A new session starts a fresh allowance.
        XCTAssertEqual(library.notesWordsLeft(inSession: 2, limits: limits), 1500)
        let next = try library.save(title: "Day two", text: words(1500), in: .notes, limits: limits, session: 2)
        XCTAssertEqual(next.session, 2)
        XCTAssertEqual(library.notesWordsLeft(inSession: 1, limits: limits), 100)
    }

    func testEarlierNotesCanBeCorrectedButNotLengthened() throws {
        var library = CampaignLibrary()
        let old = try library.save(title: "", text: "The duke has a twin brother", in: .notes, limits: limits, session: 1)
        try library.save(id: old.id, title: "Duke", text: "The duke has a twin sister", in: .notes, limits: limits, session: 3)
        XCTAssertEqual(library.notes.first?.session, 1, "a corrected note stays in its own session")
        XCTAssertEqual(library.notesWords(inSession: 3), 0)
        XCTAssertThrowsError(try library.save(id: old.id, title: "", text: "The duke has a secret twin sister",
                                              in: .notes, limits: limits, session: 3)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .earlierNoteCannotGrow(words: 6))
        }
    }
}

final class WorldMapTests: XCTestCase {
    func testMapsHoldKingdomsAndSettlements() throws {
        var library = CampaignLibrary()
        XCTAssertThrowsError(try library.addMap(title: " "))
        let north = try library.addMap(title: "The North")
        let south = try library.addMap(title: "The Southern Isles")
        XCTAssertEqual(library.maps.map(\.title), ["The North", "The Southern Isles"])

        let kingdom = MapPlace(name: " Varrow ", kind: .kingdom, note: "Ruled by Queen Ilse", x: 0.3, y: 0.4)
        try library.savePlace(kingdom, onMap: north.id)
        try library.savePlace(MapPlace(name: "Fenwick", kind: .settlement), onMap: north.id)
        XCTAssertThrowsError(try library.savePlace(MapPlace(name: "", kind: .settlement), onMap: north.id)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .emptyPlaceName)
        }
        XCTAssertThrowsError(try library.savePlace(kingdom, onMap: UUID())) {
            XCTAssertEqual($0 as? CampaignLibraryError, .mapNotFound)
        }

        let map = try XCTUnwrap(library.map(id: north.id))
        XCTAssertEqual(map.places(.kingdom).map(\.name), ["Varrow"])
        XCTAssertEqual(map.places(.settlement).map(\.name), ["Fenwick"])
        XCTAssertTrue(map.places(.kingdom)[0].isPinned)
        XCTAssertFalse(map.places(.settlement)[0].isPinned)
        XCTAssertTrue(library.map(id: south.id)?.places.isEmpty ?? false)

        // Moving a pin changes the same place; pins stay on the map.
        var moved = map.places(.kingdom)[0]
        moved.x = 1.7
        moved.y = -0.2
        try library.savePlace(moved, onMap: north.id)
        let place = try XCTUnwrap(library.map(id: north.id)?.places.first)
        XCTAssertEqual(place.x, 1)
        XCTAssertEqual(place.y, 0)
        XCTAssertEqual(library.map(id: north.id)?.places.count, 2)

        try library.deletePlace(place.id, fromMap: north.id)
        try library.renameMap(north.id, to: "The Frozen North")
        XCTAssertEqual(library.map(id: north.id)?.title, "The Frozen North")
        XCTAssertEqual(library.map(id: north.id)?.places.map(\.name), ["Fenwick"])
        library.deleteMap(south.id)
        XCTAssertEqual(library.maps.count, 1)
    }

    func testMapPicturesStaySmallEnoughForTheCharactersRecord() throws {
        var library = CampaignLibrary()
        let a = try library.addMap(title: "A")
        let b = try library.addMap(title: "B")
        let c = try library.addMap(title: "C")
        XCTAssertThrowsError(try library.setPicture(Data(count: MapPictureLimits.maxBytes + 1), ofMap: a.id)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .pictureTooLarge)
        }
        try library.setPicture(Data(count: 200_000), ofMap: a.id)
        try library.setPicture(Data(count: 200_000), ofMap: b.id)
        XCTAssertThrowsError(try library.setPicture(Data(count: 100_000), ofMap: c.id)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .mapPicturesFull)
        }
        try library.setPicture(Data(count: 50_000), ofMap: c.id)
        // Replacing a picture only counts the new one.
        try library.setPicture(Data(count: 150_000), ofMap: a.id)
        XCTAssertEqual(library.mapPictureBytes, 400_000)
        // Pictures in the character's other campaigns count too.
        XCTAssertThrowsError(try library.setPicture(Data(count: 100_000), ofMap: c.id, otherCharacterBytes: 10_000))
        try library.setPicture(nil, ofMap: b.id)
        XCTAssertEqual(library.mapPictureBytes, 200_000)
    }
}

final class CharacterCampaignLibraryTests: XCTestCase {
    func testEachCampaignHasItsOwnLibrarySavedWithTheCharacter() throws {
        var character = PlayerCharacter(name: "Aria", race: "", characterClass: "")
        XCTAssertTrue(character.campaignLibrary("111111").isEmpty)
        try character.updateCampaignLibrary("111111") { library in
            _ = try library.addMap(title: "Sunken Citadel")
            try library.save(title: "Owlbear", text: "Angry.", in: .creatures, limits: limits, session: 1)
        }
        XCTAssertEqual(character.campaignLibrary("111111").maps.map(\.title), ["Sunken Citadel"])
        XCTAssertTrue(character.campaignLibrary("222222").isEmpty)

        let decoded = try CharacterCoding.decode(CharacterCoding.encode(character))
        XCTAssertEqual(decoded.campaignLibrary("111111"), character.campaignLibrary("111111"))

        // An emptied library is dropped.
        let mapID = try XCTUnwrap(character.campaignLibrary("111111").maps.first?.id)
        character.updateCampaignLibrary("111111") { library in
            library.deleteMap(mapID)
            library.creatures = []
        }
        XCTAssertNil(character.campaignLibraries["111111"])
    }

    func testCharactersSavedBeforeLibrariesStillLoad() throws {
        let old = #"{"id":"8D5E7C1A-1B2C-4D3E-9F00-112233445566","name":"Old","race":"Elf","characterClass":"Wizard"}"#
        let character = try CharacterCoding.decode(Data(old.utf8))
        XCTAssertTrue(character.campaignLibraries.isEmpty)
    }

    func testMapPictureBytesAddUpAcrossOtherCampaigns() throws {
        var character = PlayerCharacter(name: "Aria", race: "", characterClass: "")
        try character.updateCampaignLibrary("111111") { library in
            let map = try library.addMap(title: "A")
            try library.setPicture(Data(count: 1000), ofMap: map.id)
        }
        XCTAssertEqual(character.mapPictureBytes(excluding: "222222"), 1000)
        XCTAssertEqual(character.mapPictureBytes(excluding: "111111"), 0)
    }
}

@MainActor
final class CampaignSessionTests: XCTestCase {
    private let code = "717171"

    private func table() async throws -> (dm: CampaignManager, player: CampaignManager) {
        let directory = InMemoryCampaignDirectory()
        let dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                                 makeCode: { "717171" }, newMemberID: { "dm" })
        let player = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        try await dm.create(name: "Tomb", yourName: "Dana")
        try await player.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        await dm.refresh()
        return (dm, player)
    }

    func testOnlyTheDMStartsNewSessions() async throws {
        let (dm, player) = try await table()
        XCTAssertEqual(dm.campaign(code: code)?.currentSession, 1)

        do {
            try await player.startNewSession(inCampaign: code)
            XCTFail("a player can't start a session")
        } catch {
            XCTAssertEqual(error as? CombatError, .onlyDungeonMaster)
        }

        try await dm.startNewSession(inCampaign: code)
        try await dm.startNewSession(inCampaign: code)
        XCTAssertEqual(dm.campaign(code: code)?.currentSession, 3)
        await player.refresh()
        XCTAssertEqual(player.campaign(code: code)?.sessionStarts.map(\.title), ["Session 2", "Session 3"])
        // Sessions aren't combat: nobody's hit points or effects change.
        XCTAssertTrue(player.campaign(code: code)?.combatState(of: "p1").events.isEmpty ?? false)
    }

    func testAPlayersSessionRecordIsIgnored() throws {
        var campaign = Campaign(name: "Tomb", joinCode: code, dungeonMaster: CampaignMember(id: "dm", name: "Dana"),
                                players: [CampaignMember(id: "p1", name: "Sam")])
        campaign.apply(CombatEvent(playerID: "p1", kind: .sessionStarted(number: 9), authorID: "p1"))
        XCTAssertEqual(campaign.currentSession, 1)
        XCTAssertFalse(campaign.allows(CombatEvent(playerID: "", kind: .sessionStarted(number: 2), authorID: "p1")))
        campaign.apply(CombatEvent(playerID: "", kind: .sessionStarted(number: 99), authorID: "dm"))
        XCTAssertEqual(campaign.sessionStarts.map(\.number), [2], "numbers come from the order, not the record")
    }

    func testTheChatGetsALineUnderEachSessionsLastMessage() {
        let start = Date(timeIntervalSince1970: 1000)
        var campaign = Campaign(name: "Tomb", joinCode: code, dungeonMaster: CampaignMember(id: "dm", name: "Dana"))
        func message(_ text: String, at seconds: Double) -> ChatMessage {
            ChatMessage(channel: .party, senderID: "dm", senderName: "Dana", text: text,
                        sentAt: start.addingTimeInterval(seconds))
        }
        let messages = [message("hello", at: 0), message("goodnight", at: 10), message("welcome back", at: 30)]
        XCTAssertEqual(campaign.chatTimeline(messages).count, 3)

        campaign.apply(CombatEvent(playerID: "", kind: .sessionStarted(number: 2), authorID: "dm", date: start.addingTimeInterval(20)))
        campaign.apply(CombatEvent(playerID: "", kind: .sessionStarted(number: 3), authorID: "dm", date: start.addingTimeInterval(40)))
        let timeline = campaign.chatTimeline(messages).map { item -> String in
            switch item {
            case .message(let message): return message.text
            case .sessionDivider(let session): return "— \(session.title) —"
            }
        }
        XCTAssertEqual(timeline, ["hello", "goodnight", "— Session 2 —", "welcome back", "— Session 3 —"])
    }
}
