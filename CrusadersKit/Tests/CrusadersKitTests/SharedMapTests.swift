import XCTest
@testable import CrusadersKit

private let dm = CampaignMember(id: "dm", name: "Dana")
private let sam = CampaignMember(id: "p1", name: "Sam")
private let lee = CampaignMember(id: "p2", name: "Lee")
private let campaign = Campaign(name: "Night Below", joinCode: "424242", dungeonMaster: dm, players: [sam, lee])

private func dmMap() -> WorldMap {
    var drawing = MapDrawing()
    drawing.assets = [
        MapPlacedAsset(source: .builtIn(.castle, style: 0), name: "Highkeep", position: MapPoint(x: 0.2, y: 0.2)),
        MapPlacedAsset(source: .builtIn(.bridge, style: 0), name: "Secret ford", position: MapPoint(x: 0.5, y: 0.5),
                       isHidden: true),
    ]
    drawing.strokes = [MapStroke(pen: .river, points: [MapPoint(x: 0.5, y: 0), MapPoint(x: 0.5, y: 1)])]
    return WorldMap(title: "The Reach", drawing: drawing, scaleMiles: 300)
}

private func shared(_ map: WorldMap, version: Date = Date(timeIntervalSince1970: 100)) -> SharedMap {
    SharedMap.make(from: map, picture: Data(repeating: 1, count: 1_000), pictureAspect: nil, version: version)
}

final class SharedMapTests: XCTestCase {
    func testWhatIsSentLeavesOutHiddenBridges() throws {
        let map = shared(dmMap())
        XCTAssertEqual(map.title, "The Reach")
        XCTAssertEqual(map.scaleMiles, 300)
        XCTAssertEqual(map.chatText, "Shared the map \u{201C}The Reach\u{201D}.")
        // The river blocks the way, and the hidden bridge isn't sent, so there's no way across.
        let terrain = try XCTUnwrap(map.terrain)
        let grid = MapTerrainMap(drawing: MapDrawing(terrain: terrain), aspect: MapBackground.aspect)
        XCTAssertNil(grid.route(from: MapPoint(x: 0.1, y: 0.5), to: MapPoint(x: 0.9, y: 0.5), mapMiles: 300, mph: 3))
        // On the DM's own map the bridge lets them through.
        let dmGrid = dmMap().terrainMap(pictureAspect: nil)
        XCTAssertNotNil(dmGrid.route(from: MapPoint(x: 0.1, y: 0.5), to: MapPoint(x: 0.9, y: 0.5), mapMiles: 300, mph: 3))
    }

    func testAddingAMapAndUpdatingItKeepsThePlayersPins() throws {
        var book = WorldMapBook(pictureAllowance: MapPictureLimits.totalBytes)
        let first = try book.add(shared(dmMap()))
        XCTAssertEqual(book.maps.count, 1)
        XCTAssertNotNil(first.sharedFrom)
        XCTAssertNotEqual(first.id, first.sharedFrom?.mapID)
        try book.savePlace(MapPlace(name: "Our camp", kind: .settlement, x: 0.3, y: 0.3), onMap: first.id)

        var renamed = shared(dmMap(), version: Date(timeIntervalSince1970: 200))
        renamed.sourceMapID = try XCTUnwrap(first.sharedFrom?.mapID)
        renamed.title = "The Reach (revealed)"
        let updated = try book.add(renamed)
        XCTAssertEqual(book.maps.count, 1)
        XCTAssertEqual(updated.id, first.id)
        XCTAssertEqual(updated.title, "The Reach (revealed)")
        XCTAssertEqual(updated.places.map(\.name), ["Our camp"])
    }

    func testAnOlderVersionNeverReplacesANewerOne() throws {
        let source = dmMap()
        var book = WorldMapBook()
        var newer = shared(source, version: Date(timeIntervalSince1970: 200))
        newer.title = "Newer"
        try book.add(newer)
        var older = shared(source, version: Date(timeIntervalSince1970: 100))
        older.title = "Older"
        try book.add(older)
        XCTAssertEqual(book.maps.map(\.title), ["Newer"])
        XCTAssertEqual(book.copy(of: source.id)?.title, "Newer")
    }

    func testAMapThatDoesNotFitTheAllowanceIsRefused() {
        var book = WorldMapBook(pictureAllowance: 500)
        XCTAssertThrowsError(try book.add(shared(dmMap()))) {
            XCTAssertEqual($0 as? CampaignLibraryError, .mapPicturesFull)
        }
        XCTAssertTrue(book.maps.isEmpty)
        var big = shared(dmMap())
        big.picture = Data(repeating: 1, count: MapPictureLimits.maxBytes + 1)
        var empty = WorldMapBook()
        XCTAssertThrowsError(try empty.add(big)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .pictureTooLarge)
        }
    }

    func testTheDMRemembersWhereAMapWasSent() throws {
        let map = dmMap()
        var book = WorldMapBook(maps: [map])
        try book.markSent(map.id, to: .party)
        try book.markSent(map.id, to: .whisper(playerID: "p1"))
        try book.markSent(map.id, to: .party)
        XCTAssertEqual(book.map(id: map.id)?.sharedTo, [.party, .whisper(playerID: "p1")])
        XCTAssertThrowsError(try book.markSent(UUID(), to: .party))
    }

    func testOldSavedMapsAndNewFieldsRoundTrip() throws {
        var map = dmMap()
        map.sharedTo = [.whisper(playerID: "p2")]
        map.sharedFrom = SharedMapSource(mapID: UUID(), version: Date(timeIntervalSince1970: 5))
        var decoded = try JSONDecoder().decode(WorldMap.self, from: JSONEncoder().encode(map))
        XCTAssertEqual(decoded.drawing?.assets, map.drawing?.assets)
        decoded.drawing = map.drawing // Line points are rounded when saved.
        XCTAssertEqual(decoded, map)

        let plain = try JSONEncoder().encode(WorldMap(title: "Plain"))
        let json = String(decoding: plain, as: UTF8.self)
        XCTAssertFalse(json.contains("sharedTo"))
        XCTAssertFalse(json.contains("sharedFrom"))
    }
}

@MainActor
final class SendingMapsInChatTests: XCTestCase {
    func testTheDMSendsAMapToThePartyAndPlayersSeeIt() async throws {
        let service = InMemoryChatService()
        let dmPhone = CampaignChat(service: service)
        let map = shared(dmMap())
        let message = try await dmPhone.sendMap(map, in: .party, campaign: campaign, as: dm)
        XCTAssertEqual(message.sharedMap, map)
        XCTAssertEqual(message.text, map.chatText)

        let samPhone = CampaignChat(service: service)
        await samPhone.load(.party, campaign: campaign, viewer: sam)
        XCTAssertEqual(samPhone.newestSharedMaps(in: campaign)[map.sourceMapID], map)
    }

    func testAMapSentToOnePlayerIsOnlyTheirs() async throws {
        let service = InMemoryChatService()
        let map = shared(dmMap())
        try await CampaignChat(service: service).sendMap(map, in: .whisper(playerID: "p1"), campaign: campaign, as: dm)

        let leePhone = CampaignChat(service: service)
        await leePhone.load(.party, campaign: campaign, viewer: lee)
        await leePhone.load(.whisper(playerID: "p2"), campaign: campaign, viewer: lee)
        XCTAssertTrue(leePhone.newestSharedMaps(in: campaign).isEmpty)

        let samPhone = CampaignChat(service: service)
        await samPhone.load(.whisper(playerID: "p1"), campaign: campaign, viewer: sam)
        XCTAssertNotNil(samPhone.newestSharedMaps(in: campaign)[map.sourceMapID])
    }

    func testOnlyTheDMCanSendMaps() async {
        let chat = CampaignChat(service: InMemoryChatService())
        do {
            try await chat.sendMap(shared(dmMap()), in: .party, campaign: campaign, as: sam)
            XCTFail("A player sent a map")
        } catch {
            XCTAssertEqual(error as? ChatError, .onlyDungeonMasterCanShareMaps)
        }
        XCTAssertFalse(campaign.allows(ChatMessage(channel: .party, senderID: "p1", senderName: "Sam", text: "x",
                                                   sharedMap: shared(dmMap()))))
    }

    func testTheNewestVersionWins() async throws {
        let service = InMemoryChatService()
        let dmPhone = CampaignChat(service: service)
        let source = dmMap()
        try await dmPhone.sendMap(shared(source, version: Date(timeIntervalSince1970: 100)), in: .party,
                                  campaign: campaign, as: dm, now: Date(timeIntervalSince1970: 100))
        var revealed = shared(source, version: Date(timeIntervalSince1970: 300))
        revealed.title = "Revealed"
        try await dmPhone.sendMap(revealed, in: .party, campaign: campaign, as: dm, now: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(dmPhone.newestSharedMaps(in: campaign)[source.id]?.title, "Revealed")

        let message = try XCTUnwrap(dmPhone.loaded.values.flatMap { $0 }.first { $0.sharedMap?.title == "The Reach" })
        let copy = WorldMap(title: "The Reach", sharedFrom: SharedMapSource(mapID: source.id, version: Date(timeIntervalSince1970: 50)))
        XCTAssertTrue(message.updates(copy))
        XCTAssertFalse(message.updates(WorldMap(title: "Mine")))
    }
}
