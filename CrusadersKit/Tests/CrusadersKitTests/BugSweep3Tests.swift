import XCTest
@testable import CrusadersKit

// Bugs found in the third bug sweep (12 December 2026), each with the test that shows it's fixed.

final class AbilitySoundWordTests: XCTestCase {
    func testEverydayWordsInAnAbilitysDetailDontPickAHouseDamageSound() {
        // "rock", "divine" and "wind" are Crusaders damage types, but here they're just words.
        let stoneSkin = SoundCue(chatText: "🔥 Omi uses Stone Skin (1 of 2 left)\nYour skin turns to rock until your next turn.")
        XCTAssertNotNil(stoneSkin)
        XCTAssertNil(stoneSkin?.damageType)
        let blessing = SoundCue(chatText: "🔥 Omi uses Blessing (1 of 1 left)\nCall on divine favour: a burst of radiant light.")
        XCTAssertEqual(blessing?.damageType, .radiant, "the 5e type in the text still counts")
        let gust = SoundCue(chatText: "🔥 Omi uses Gust (1 of 3 left)\nA gust of wind pushes everyone back.")
        XCTAssertNil(gust?.damageType)
    }

    func testAHouseDamageTypeAfterTheDiceStillCounts() {
        XCTAssertEqual(SoundCue(chatText: "🔥 Omi uses Gale (1 of 2 left)\nDC 13 Str, 2d6 Wind")?.damageType, .wind)
        XCTAssertEqual(SoundCue(chatText: "🔥 Omi uses Rockfall (0 of 1 left)\nDC 12 Dex, 3d8 rock, half on a save")?.damageType,
                       .rock)
        // What the existing abilities did is unchanged.
        XCTAssertEqual(SoundCue(chatText: "🔥 Omi uses Breath Weapon (1 of 2 left)\nDC 12 Dex, 1d10 Acid")?.damageType, .acid)
    }
}

final class LeftPlayerMapCardTests: XCTestCase {
    func testAPlayerWhoLeftCantSlipAMapIntoThePartyChat() {
        // "gone" played here (their phone reported their max HP and AC) and then left.
        let campaign = Campaign(name: "Road", joinCode: "747474", dungeonMaster: CampaignMember(id: "dm", name: "Dana"),
                                players: [CampaignMember(id: "p1", name: "Sam")],
                                combatEvents: [CombatEvent(playerID: "gone", kind: .statusReport(maxHitPoints: 10, armorClass: 12),
                                                           authorID: "gone")])
        let map = SharedMap(sourceMapID: UUID(), title: "Fake map", picture: Data(repeating: 1, count: 100), scaleMiles: 10,
                            terrain: nil)
        // Their old plain messages stay...
        XCTAssertTrue(campaign.allows(ChatMessage(channel: .party, senderID: "gone", senderName: "Kim", text: "Bye")))
        // ...but a map card was let through too, since the check for "only the DM sends maps" came after.
        XCTAssertFalse(campaign.allows(ChatMessage(channel: .party, senderID: "gone", senderName: "Kim", text: map.chatText,
                                                   sharedMap: map)))
        XCTAssertTrue(campaign.allows(ChatMessage(channel: .party, senderID: "dm", senderName: "Dana", text: map.chatText,
                                                  sharedMap: map)))
    }
}

final class LimitedFeatureNameTests: XCTestCase {
    func testAFeatureNameUsedTwiceIsListedOnce() {
        // Uses are counted by name, and the battle and mount lists are keyed by name: two rows with one name used
        // to share one counter and confuse the list.
        var creature = Creature.newNPC(id: "custom-rider")
        creature.name = "Rider"
        creature.traits = [CreatureFeature(name: "Charge", description: "Trait.", usesPerRest: 3)]
        creature.actions = [CreatureFeature(name: "charge ", description: "Action.", usesPerRest: 2)]
        creature.reactions = [CreatureFeature(name: "Parry", description: "", usesPerRest: 1)]
        let limited = creature.limitedFeatures
        XCTAssertEqual(limited.map { FeatureUses.key($0.name) }, ["charge", "parry"])
        // The one listed is the one buttons count against (actions first).
        XCTAssertEqual(limited.first?.limitedUses, 2)
        XCTAssertEqual(limited.first, creature.feature(named: "Charge"))
    }
}

@MainActor
final class DeletedCampaignWhileOpenTests: XCTestCase {
    func testAPlayerWithTheCampaignOpenLearnsTheDMDeletedIt() async throws {
        let directory = InMemoryCampaignDirectory()
        let dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "dm" })
        let player = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        let code = try await dm.create(name: "Night Below", yourName: "Dana").joinCode
        try await player.join(code: code, yourName: "Sam",
                              character: PlayerCharacter(name: "Thalia", race: "Human", characterClass: "Fighter"))

        // The campaign screen and the battle screen refresh just this campaign every few seconds.
        await player.refresh(code: code)
        XCTAssertNotNil(player.campaign(code: code))

        try await dm.deleteCampaign(code: code)
        await player.refresh(code: code)
        // It used to stay open (and keep failing to save) until the player went back to the campaign list.
        XCTAssertNil(player.campaign(code: code))
        XCTAssertEqual(player.endedCampaigns, ["Night Below"])
    }
}

final class MapBuilderChangesTests: XCTestCase {
    func testOpeningANewMapInTheBuilderIsNotAChange() {
        // A new map has no background or scale saved; the builder shows parchment at kingdom scale. Comparing those
        // with the saved map made Cancel ask "Throw away your changes?" when nothing had been touched.
        let fresh = WorldMap(title: "Blank")
        let start = MapBuilderSettings(map: fresh)
        XCTAssertEqual(start.background, .parchment)
        XCTAssertEqual(start.scaleMiles, MapScale.defaultMiles)
        XCTAssertEqual(start, MapBuilderSettings(background: .parchment, scaleMiles: MapScale.defaultMiles, drawing: MapDrawing()))

        // A map with its own picture shows no built-in background; a saved scale and drawing come through.
        var drawing = MapDrawing()
        drawing.addStroke(MapStroke(pen: .river, points: [MapPoint(x: 0.1, y: 0.1), MapPoint(x: 0.9, y: 0.9)]))
        let pictured = WorldMap(title: "Photo", picture: Data(repeating: 1, count: 10), drawing: drawing, scaleMiles: 40)
        let opened = MapBuilderSettings(map: pictured)
        XCTAssertNil(opened.background)
        XCTAssertEqual(opened.scaleMiles, 40)
        XCTAssertEqual(opened.drawing, drawing)

        // A real change is still one.
        var changed = start
        changed.background = .seaChart
        XCTAssertNotEqual(changed, start)
        changed = start
        changed.scaleMiles = 40
        XCTAssertNotEqual(changed, start)
    }
}
