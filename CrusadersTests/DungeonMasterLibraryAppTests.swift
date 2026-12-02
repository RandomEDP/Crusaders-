import XCTest
import SwiftData
import CrusadersKit
@testable import Crusaders

/// The DM library from the app's side: only the DM has one, it is saved beside the characters,
/// and the map screens work the same for the DM as for a character.
@MainActor
final class DungeonMasterLibraryAppTests: XCTestCase {
    private func makeModel(_ directory: CampaignDirectory, store: DungeonMasterLibraryStore? = nil) -> AppModel {
        AppModel(campaigns: CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence()),
                 chat: CampaignChat(service: InMemoryChatService()), dungeonMasterLibraryStore: store)
    }

    /// A DM and a player (Sam playing Thalia) in one campaign.
    private func table(store: DungeonMasterLibraryStore? = nil) async throws -> (dm: AppModel, player: AppModel, code: String, hero: PlayerCharacter) {
        let directory = InMemoryCampaignDirectory()
        let dm = makeModel(directory, store: store)
        let player = makeModel(directory)
        var draft = CharacterDraft.starter(catalog: player.rules)
        draft.name = "Thalia"
        let hero = try player.createCharacter(from: draft)
        let code = try await dm.createCampaign(name: "Tomb", yourName: "Dana").joinCode
        try await player.joinCampaign(code: code, yourName: "Sam", characterID: hero.id)
        await dm.campaigns.refresh()
        return (dm, player, code, hero)
    }

    func testOnlyTheDMHasADMLibrary() async throws {
        let t = try await table()
        XCTAssertTrue(t.dm.isDungeonMaster(code: t.code))
        XCTAssertFalse(t.player.isDungeonMaster(code: t.code))
        XCTAssertThrowsError(try t.player.saveSessionPage(id: nil, title: "Prep", text: "Goblins", session: 1, code: t.code)) {
            XCTAssertEqual($0 as? DungeonMasterLibraryError, .onlyDungeonMaster)
        }
        XCTAssertThrowsError(try t.player.updateMaps(of: .dungeonMaster(code: t.code)) { try $0.addMap(title: "Realm") })
        XCTAssertTrue(t.player.dungeonMasterLibraries.isEmpty)
        XCTAssertThrowsError(try t.dm.saveSessionPage(id: nil, title: "Prep", text: "x", session: 1, code: "000000"))
    }

    func testTheDMWritesSessionPagesAndPlayerNotesTaggedWithTheSession() async throws {
        let t = try await table()
        try t.dm.saveSessionPage(id: nil, title: "Prep", text: "Goblins in the cave", session: 1, code: t.code)
        try await t.dm.startNewSession(inCampaign: t.code)
        XCTAssertEqual(t.dm.currentSession(code: t.code), 2)
        XCTAssertNotNil(t.dm.sessionStart(2, code: t.code))
        XCTAssertNil(t.dm.sessionStart(1, code: t.code))

        let samID = t.player.campaigns.me.id
        let note = try t.dm.savePlayerNote(id: nil, title: "Hook", text: "Looking for her brother", playerID: samID, code: t.code)
        XCTAssertEqual(note.session, 2)
        let library = t.dm.dungeonMasterLibrary(code: t.code)
        XCTAssertEqual(library.pages(inSession: 1).map(\.title), ["Prep"])
        XCTAssertEqual(library.notebook(for: samID)?.playerName, "Sam")
        XCTAssertEqual(library.notebook(for: samID)?.characterName, "Thalia")
    }

    func testTheDMsMapsUseTheSameMapCodeAsACharacters() async throws {
        let t = try await table()
        let owner = MapOwner.dungeonMaster(code: t.code)
        let map = try t.dm.updateMaps(of: owner) { try $0.addMap(title: "The Realm") }
        try t.dm.updateMaps(of: owner) { try $0.savePlace(MapPlace(name: "Highcrown", kind: .kingdom), onMap: map.id) }
        XCTAssertEqual(t.dm.maps(of: owner).map(id: map.id)?.places.map(\.name), ["Highcrown"])
        XCTAssertNil(t.dm.maps(of: owner).pictureAllowance, "the DM's maps have no shared picture cap")

        // The character's maps go through the same calls, into the character's own library.
        let mine = MapOwner.character(t.hero.id, code: t.code)
        try t.player.updateMaps(of: mine) { try $0.addMap(title: "What Thalia knows") }
        XCTAssertEqual(t.player.campaignLibrary(for: t.hero.id, code: t.code).maps.map(\.title), ["What Thalia knows"])
        XCTAssertEqual(t.player.maps(of: mine).pictureAllowance, MapPictureLimits.totalBytes)
        XCTAssertTrue(t.dm.maps(of: mine).maps.isEmpty, "a DM can't reach a player's maps")
    }

    func testTheLibraryIsSavedAndComesBackAfterARelaunch() async throws {
        let store = InMemoryDungeonMasterLibraryStore()
        let t = try await table(store: store)
        try t.dm.updateDungeonMasterLibrary(code: t.code) { $0.setOutline("A lich wants the crown") }
        XCTAssertEqual(store.libraries[t.code]?.narrative.outline, "A lich wants the crown")

        let relaunched = AppModel(campaigns: t.dm.campaigns, dungeonMasterLibraryStore: store)
        XCTAssertEqual(relaunched.dungeonMasterLibrary(code: t.code).narrative.outline, "A lich wants the crown")
    }

    func testNothingIsSavedWhenTheWritingIsTooBig() async throws {
        let store = InMemoryDungeonMasterLibraryStore()
        let t = try await table(store: store)
        let huge = String(repeating: "dragon ", count: DungeonMasterLibrary.maxTextBytes / 7 + 10)
        XCTAssertThrowsError(try t.dm.saveSessionPage(id: nil, title: "Epic", text: huge, session: 1, code: t.code)) {
            XCTAssertEqual($0 as? DungeonMasterLibraryError, .full)
        }
        XCTAssertTrue(t.dm.dungeonMasterLibrary(code: t.code).isEmpty)
        XCTAssertNil(store.libraries[t.code])
    }

    func testASaveProblemIsShownInsteadOfLost() async throws {
        let store = InMemoryDungeonMasterLibraryStore()
        let t = try await table(store: store)
        store.failure = CocoaError(.fileWriteNoPermission)
        try t.dm.updateDungeonMasterLibrary(code: t.code) { $0.setOutline("A lich") }
        XCTAssertNotNil(t.dm.dungeonMasterLibraryProblem)
        store.failure = nil
        try t.dm.updateDungeonMasterLibrary(code: t.code) { $0.setOutline("A lich and a dragon") }
        XCTAssertNil(t.dm.dungeonMasterLibraryProblem)
    }

    // MARK: SwiftData

    private func makeSwiftDataStore() throws -> SwiftDataCharacterStore {
        let setup = try CharacterPersistence.inMemory(reason: nil)
        XCTAssertNotNil(setup.dungeonMasterLibraryStore)
        return try XCTUnwrap(setup.store as? SwiftDataCharacterStore)
    }

    private func rows(_ store: SwiftDataCharacterStore) throws -> [StoredCharacter] {
        try store.container.mainContext.fetch(FetchDescriptor<StoredCharacter>())
    }

    func testSwiftDataKeepsTheLibraryBesideCharactersWithoutMixingThemUp() throws {
        let store = try makeSwiftDataStore()
        var draft = CharacterDraft.starter()
        draft.name = "Aria"
        let aria = try draft.build()
        try store.save(aria)

        var library = DungeonMasterLibrary()
        try library.saveSessionPage(title: "Prep", text: "Goblins", session: 1)
        let realm = try library.changeMaps { try $0.addMap(title: "Realm") }
        try library.changeMaps { try $0.setPicture(Data(repeating: 7, count: MapPictureLimits.maxBytes), ofMap: realm.id) }
        try library.changeMaps { try $0.addMap(title: "City") }
        try store.saveDungeonMasterLibrary(library, code: "123456")

        XCTAssertEqual(try store.loadCharacters(), [aria], "library rows never show up as characters")
        XCTAssertEqual(try store.loadDungeonMasterLibraries()["123456"], library)
        XCTAssertEqual(try rows(store).count, 4, "a character, the writing, and one row per map")

        // Saving again updates the rows instead of adding more; a deleted map's row goes.
        library.changeMaps { $0.deleteMap(realm.id) }
        try store.saveDungeonMasterLibrary(library, code: "123456")
        XCTAssertEqual(try rows(store).count, 3)
        XCTAssertEqual(try store.loadDungeonMasterLibraries()["123456"]?.maps.map(\.title), ["City"])

        // Another campaign's library is left alone, and an emptied library is removed.
        var other = DungeonMasterLibrary()
        other.setOutline("Pirates")
        try store.saveDungeonMasterLibrary(other, code: "999999")
        try store.saveDungeonMasterLibrary(DungeonMasterLibrary(), code: "123456")
        XCTAssertEqual(Array(try store.loadDungeonMasterLibraries().keys), ["999999"])
        XCTAssertEqual(try store.loadCharacters(), [aria])

        try store.deleteAllDungeonMasterLibraries()
        XCTAssertTrue(try store.loadDungeonMasterLibraries().isEmpty)
        XCTAssertEqual(try store.loadCharacters(), [aria])
    }

    func testSwiftDataKeepsTheNewestWhenTwoDevicesMadeTheSameRow() throws {
        let store = try makeSwiftDataStore()
        let context = store.container.mainContext
        var old = DungeonMasterLibrary()
        old.setOutline("Old plan")
        var new = DungeonMasterLibrary()
        new.setOutline("New plan")
        let id = DungeonMasterLibraryRecord.writingID(code: "123456")
        let oldRow = StoredCharacter(characterID: id, payload: try DungeonMasterLibraryRecord(campaignCode: "123456", content: .writing(old)).encoded(),
                                     createdAt: Date(timeIntervalSince1970: 100))
        let newRow = StoredCharacter(characterID: id, payload: try DungeonMasterLibraryRecord(campaignCode: "123456", content: .writing(new)).encoded(),
                                     createdAt: Date(timeIntervalSince1970: 50))
        newRow.updatedAt = Date(timeIntervalSince1970: 200)
        context.insert(oldRow)
        context.insert(newRow)
        try context.save()
        XCTAssertEqual(try store.loadDungeonMasterLibraries()["123456"]?.narrative.outline, "New plan")
    }
}
