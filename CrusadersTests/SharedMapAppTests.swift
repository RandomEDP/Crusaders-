import XCTest
import UIKit
import CrusadersKit
@testable import Crusaders

/// Maps the DM sends in the chat, from the app's side: what goes out (hidden parts left out), "Add to my maps",
/// and revealing a hidden part updating the players' copies.
@MainActor
final class SharedMapAppTests: XCTestCase {
    private func makeModel(_ directory: CampaignDirectory, chat: ChatService) -> AppModel {
        AppModel(campaigns: CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence()),
                 chat: CampaignChat(service: chat))
    }

    /// A DM with a built map (a castle shown, a secret tower hidden) and a player with a character in the campaign.
    private func table() async throws -> (dm: AppModel, player: AppModel, code: String, mapID: UUID, towerID: UUID) {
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

        let owner = MapOwner.dungeonMaster(code: code)
        let map = try dm.updateMaps(of: owner) { try $0.addMap(title: "The Realm") }
        var drawing = MapDrawing()
        try drawing.place(.builtIn(.castle, style: 0), name: "Highkeep", at: MapPoint(x: 0.3, y: 0.4))
        let tower = try drawing.place(.builtIn(.tower, style: 0), name: "Witch tower", at: MapPoint(x: 0.7, y: 0.6))
        drawing.setHidden(tower.id, true)
        try dm.saveMapBuilder(owner: owner, mapID: map.id, background: .parchment, scaleMiles: 300, drawing: drawing)
        return (dm, player, code, map.id, tower.id)
    }

    private func newestMap(_ model: AppModel, code: String) async throws -> SharedMap {
        let campaign = try XCTUnwrap(model.campaigns.campaign(code: code))
        for channel in campaign.chatChannels(for: model.campaigns.me.id) {
            await model.chat.load(channel, campaign: campaign, viewer: model.campaigns.me)
        }
        return try XCTUnwrap(model.chat.newestSharedMaps(in: campaign).values.first)
    }

    func testThePlayersPictureIsAMapImage() throws {
        let map = WorldMap(title: "Plain", background: .parchment, scaleMiles: 50)
        let snapshot = try XCTUnwrap(MapSnapshot.render(map, shelf: MapAssetShelf()))
        let image = try XCTUnwrap(UIImage(data: snapshot.picture))
        XCTAssertLessThanOrEqual(snapshot.picture.count, MapPictureLimits.maxBytes)
        XCTAssertEqual(Double(image.size.width / image.size.height), snapshot.aspect, accuracy: 0.02)
    }

    func testTheDMSendsAMapAndThePlayerAddsIt() async throws {
        let t = try await table()
        let message = try await t.dm.sendMap(t.mapID, code: t.code, to: .party)
        XCTAssertEqual(message.sharedMap?.title, "The Realm")
        XCTAssertEqual(message.sharedMap?.scaleMiles, 300)
        XCTAssertEqual(t.dm.maps(of: .dungeonMaster(code: t.code)).map(id: t.mapID)?.sharedTo, [.party])
        XCTAssertEqual(t.dm.status(of: try XCTUnwrap(message.sharedMap), code: t.code), .unavailable)

        let shared = try await newestMap(t.player, code: t.code)
        XCTAssertEqual(t.player.status(of: shared, code: t.code), .notAdded)
        let copy = try t.player.addSharedMap(shared, code: t.code)
        XCTAssertEqual(t.player.status(of: shared, code: t.code), .added)
        XCTAssertEqual(copy.title, "The Realm")
        XCTAssertEqual(copy.scaleMiles, 300)
        XCTAssertNotNil(copy.picture)
        XCTAssertEqual(copy.sharedFrom?.mapID, t.mapID)
        // Hidden things never reach the player, not even in the copy's drawing.
        XCTAssertTrue(copy.drawing?.assets.isEmpty ?? true)
    }

    func testOnlyTheDMCanSendMaps() async throws {
        let t = try await table()
        do {
            _ = try await t.player.sendMap(t.mapID, code: t.code, to: .party)
            XCTFail("A player sent a map")
        } catch {
            XCTAssertEqual(error as? CampaignLibraryError, .mapNotFound, "players don't have the DM's maps at all")
        }
    }

    func testRevealingSendsANewVersionAndCopiesUpdate() async throws {
        let t = try await table()
        try await t.dm.sendMap(t.mapID, code: t.code, to: .party, now: Date(timeIntervalSinceNow: -60))
        let first = try await newestMap(t.player, code: t.code)
        let copy = try t.player.addSharedMap(first, code: t.code)
        try t.player.updateMaps(of: .character(try XCTUnwrap(t.player.myCharacterID(inCampaign: t.code)), code: t.code)) {
            try $0.savePlace(MapPlace(name: "Our camp", kind: .settlement, x: 0.5, y: 0.5), onMap: copy.id)
        }

        try await t.dm.reveal([t.towerID], onMap: t.mapID, code: t.code)
        XCTAssertFalse(t.dm.maps(of: .dungeonMaster(code: t.code)).map(id: t.mapID)?.drawing?.hasHiddenParts ?? true)

        let second = try await newestMap(t.player, code: t.code)
        XCTAssertGreaterThan(second.version, first.version)
        XCTAssertNotEqual(second.picture, first.picture, "the tower is on the new picture")
        t.player.updateSharedMapCopies(code: t.code)
        let characterID = try XCTUnwrap(t.player.myCharacterID(inCampaign: t.code))
        let updated = try XCTUnwrap(t.player.maps(of: .character(characterID, code: t.code)).map(id: copy.id))
        XCTAssertEqual(updated.sharedFrom?.version, second.version)
        XCTAssertEqual(updated.places.map(\.name), ["Our camp"], "the player's own pins stay")
        XCTAssertEqual(t.player.maps(of: .character(characterID, code: t.code)).maps.count, 1)
    }

    func testAMapThePlayerNeverAddedIsNotAddedForThem() async throws {
        let t = try await table()
        try await t.dm.sendMap(t.mapID, code: t.code, to: .party)
        _ = try await newestMap(t.player, code: t.code)
        t.player.updateSharedMapCopies(code: t.code)
        let characterID = try XCTUnwrap(t.player.myCharacterID(inCampaign: t.code))
        XCTAssertTrue(t.player.maps(of: .character(characterID, code: t.code)).maps.isEmpty)
    }
}
