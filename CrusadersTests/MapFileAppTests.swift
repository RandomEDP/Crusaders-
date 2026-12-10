import XCTest
import UIKit
import CrusadersKit
@testable import Crusaders

/// Saving a map to the phone and opening it again: the picture, the file, and which libraries it can go back in.
@MainActor
final class MapFileAppTests: XCTestCase {
    private func makeModel(_ directory: CampaignDirectory, chat: ChatService) -> AppModel {
        AppModel(campaigns: CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence()),
                 chat: CampaignChat(service: chat))
    }

    /// A DM with a built map using one imported asset, and a player with a character in the campaign.
    private func table() async throws -> (dm: AppModel, player: AppModel, code: String, mapID: UUID, heroID: PlayerCharacter.ID,
                                          tower: MapCustomAsset) {
        let directory = InMemoryCampaignDirectory()
        let chat = InMemoryChatService()
        let dm = makeModel(directory, chat: chat)
        let player = makeModel(directory, chat: chat)
        var draft = CharacterDraft.starter(catalog: player.rules)
        draft.name = "Thalia"
        let hero = try player.createCharacter(from: draft)
        let code = try await dm.createCampaign(name: "Tomb", yourName: "Dana").joinCode
        try await player.joinCampaign(code: code, yourName: "Sam", characterID: hero.id)
        await dm.campaigns.refresh()
        await player.campaigns.refresh(code: code)

        let tower = try dm.importMapAsset(name: "Wizard tower", picture: Data(repeating: 3, count: 500),
                                          clearBackground: true, sets: Set(MapAssetSet.allCases))
        let owner = MapOwner.dungeonMaster(code: code)
        let map = try dm.updateMaps(of: owner) { try $0.addMap(title: "The Realm") }
        var drawing = MapDrawing()
        try drawing.place(.builtIn(.castle, style: 0), name: "Highkeep", at: MapPoint(x: 0.3, y: 0.4))
        try drawing.place(.custom(tower.id), name: "Spire", at: MapPoint(x: 0.6, y: 0.5))
        let secret = try drawing.place(.builtIn(.tower, style: 0), name: "Witch tower", at: MapPoint(x: 0.7, y: 0.6))
        drawing.setHidden(secret.id, true)
        try dm.saveMapBuilder(owner: owner, mapID: map.id, background: .parchment, scaleMiles: 300, drawing: drawing)
        return (dm, player, code, map.id, hero.id, tower)
    }

    func testTheSavedPictureIsABigMapImage() throws {
        let map = WorldMap(title: "Plain", places: [MapPlace(name: "Ford", kind: .settlement, x: 0.5, y: 0.5)],
                           background: .parchment, scaleMiles: 50)
        let image = try XCTUnwrap(MapImageExport.render(map, shelf: MapAssetShelf()))
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        XCTAssertEqual(max(width, height), MapImageExport.side, accuracy: 2)
        XCTAssertEqual(Double(width / height), MapBackground.aspect, accuracy: 0.02)
    }

    func testTheMapFileIsWrittenUnderTheMapsName() async throws {
        let t = try await table()
        let file = try t.dm.mapFile(t.mapID, of: .dungeonMaster(code: t.code))
        XCTAssertEqual(file.assets.map(\.id), [t.tower.id])
        XCTAssertEqual(file.campaignCode, t.code)
        let url = try MapFileExport(file: file).writeTemporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertEqual(url.lastPathComponent, "The Realm.crusadersmap")
        XCTAssertTrue(AppModel.isMapFile(url))
        XCTAssertEqual(try t.dm.readMapFile(at: url), file)
    }

    func testTheDMDeletesAMapAndOpensItAgainReadyToEdit() async throws {
        let t = try await table()
        let owner = MapOwner.dungeonMaster(code: t.code)
        try await t.dm.sendMap(t.mapID, code: t.code, to: .party)
        let original = try XCTUnwrap(t.dm.maps(of: owner).map(id: t.mapID))
        let file = try t.dm.mapFile(t.mapID, of: owner)

        try t.dm.updateMaps(of: owner) { $0.deleteMap(t.mapID) }
        try t.dm.deleteMapAsset(t.tower.id)
        XCTAssertNil(t.dm.maps(of: owner).map(id: t.mapID))

        let back = try t.dm.addSavedMap(file, to: owner)
        // Same map, same id, still sent to the party, hidden tower still hidden, imported asset back on the shelf.
        XCTAssertEqual(back.id, t.mapID)
        XCTAssertEqual(back.drawing, original.drawing)
        XCTAssertEqual(back.sharedTo, [.party])
        XCTAssertEqual(back.drawing?.assets.filter(\.isHidden).count, 1)
        XCTAssertEqual(t.dm.mapAssetShelf.asset(id: t.tower.id)?.name, "Wizard tower")
        // Sending it again still works (and updates the players' copies, which follow the same id).
        try await t.dm.resendMap(back.id, code: t.code)
    }

    func testOpeningAFileFromFilesAsksWhereItGoes() async throws {
        let t = try await table()
        let file = try t.dm.mapFile(t.mapID, of: .dungeonMaster(code: t.code))
        let url = try MapFileExport(file: file).writeTemporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        t.player.openMapFile(at: url)
        XCTAssertNil(t.player.importProblem)
        let pending = try XCTUnwrap(t.player.pendingMapFile)
        // The player has no DM library here, only their character's maps.
        let destinations = t.player.mapDestinations
        XCTAssertEqual(destinations.map(\.owner), [.character(t.heroID, code: t.code)])
        XCTAssertEqual(destinations.first?.subtitle, "Thalia's maps")
        let added = try t.player.addSavedMap(pending.file, to: .character(t.heroID, code: t.code))
        XCTAssertEqual(added.title, "The Realm")
        XCTAssertEqual(added.sharedTo, [], "a player's copy isn't sent anywhere")

        // The DM's own list puts their campaign's DM library first.
        XCTAssertEqual(t.dm.mapDestinations.first?.owner, .dungeonMaster(code: t.code))
    }

    func testAFileThatIsntAMapSaysSo() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).crusadersmap")
        try Data("hello".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = AppModel()
        model.openMapFile(at: url)
        XCTAssertNil(model.pendingMapFile)
        XCTAssertEqual(model.importProblem, MapFileError.notAMapFile.localizedDescription)
    }
}
