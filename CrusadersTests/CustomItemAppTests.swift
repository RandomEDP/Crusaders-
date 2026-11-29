import XCTest
import CloudKit
import CrusadersKit
@testable import Crusaders

/// The DM's own items for a campaign: made, given to a character, equipped and rolled with, and stored in iCloud
/// inside the existing `LoadoutChange` record type.
@MainActor
final class CustomItemAppTests: XCTestCase {
    private func makeModel(_ directory: CampaignDirectory, chat: CampaignChat? = nil, roller: DiceRoller = .random) -> AppModel {
        AppModel(campaigns: CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence()),
                 chat: chat, diceRoller: roller)
    }

    func testADMsSwordCanBeGivenEquippedAndRolledWith() async throws {
        let directory = InMemoryCampaignDirectory()
        let chatService = InMemoryChatService()
        let dm = makeModel(directory, chat: CampaignChat(service: chatService))
        let player = makeModel(directory, chat: CampaignChat(service: chatService), roller: .sequence([12, 6]))
        var draft = CharacterDraft.starter(catalog: player.rules)
        draft.name = "Thalia"
        let hero = try player.createCharacter(from: draft)
        let campaign = try await dm.createCampaign(name: "Tomb", yourName: "Dana")
        let code = campaign.joinCode
        try await player.joinCampaign(code: code, yourName: "Aria", characterID: hero.id)
        await dm.campaigns.refresh()
        let playerID = player.campaigns.me.id

        var blade = CustomItems.copy(of: try XCTUnwrap(dm.itemLibrary.catalog.item(id: "longsword")))
        blade.name = "Dragonbone Blade"
        blade.magicBonus = 1
        blade = try await dm.saveCustomItem(blade, inCampaign: code)
        XCTAssertNil(dm.itemLibrary.catalog.item(id: blade.id), "not in the Library")
        XCTAssertEqual(dm.itemCatalog(inCampaign: code).item(id: blade.id)?.name, "Dragonbone Blade")

        try await dm.addItem(blade, quantity: 1, to: playerID, inCampaign: code)
        await player.campaigns.refresh()
        try await player.equip(blade.id, in: .mainHand, for: playerID, inCampaign: code)

        let sheet = try XCTUnwrap(player.sheet(for: hero.id, campaignCode: code))
        let attack = try XCTUnwrap(sheet.attackOptions.first { $0.name == "Dragonbone Blade" })
        let outcome = try await player.rollAttack(attack, characterID: hero.id, campaignCode: code)
        XCTAssertEqual(outcome.postedTo, "Tomb")
        XCTAssertTrue(outcome.text.hasPrefix("⚔️ Thalia attacks with Dragonbone Blade"))
    }

    func testOnlyTheDMCanMakeItems() async throws {
        let directory = InMemoryCampaignDirectory()
        let dm = makeModel(directory)
        let player = makeModel(directory)
        var draft = CharacterDraft.starter(catalog: player.rules)
        draft.name = "Thalia"
        let hero = try player.createCharacter(from: draft)
        let campaign = try await dm.createCampaign(name: "Tomb", yourName: "Dana")
        try await player.joinCampaign(code: campaign.joinCode, yourName: "Aria", characterID: hero.id)

        do {
            try await player.saveCustomItem(CustomItems.simple(name: "Free gold"), inCampaign: campaign.joinCode)
            XCTFail("players can't make items")
        } catch {
            XCTAssertEqual(error as? CustomItemError, .onlyDungeonMaster)
        }
    }

    func testCloudKitCustomItemRecordsRoundTripInsideLoadoutChange() throws {
        let claw = CustomItems.simple(name: "Scorpion claw", description: "Hard and tough.", value: Cost(amount: 3, coin: .sp))
        let change = CustomItemChange(item: claw, authorID: "dm", date: Date(timeIntervalSince1970: 3_000))
        let record = CloudKitCampaignDirectory.customItemRecord(change, code: "042917")
        XCTAssertEqual(record.recordType, "LoadoutChange", "no new record type for Ethan to add")
        XCTAssertEqual(record.recordID.recordName, "campaignitem-\(change.id.uuidString)")
        XCTAssertEqual(record["joinCode"] as? String, "042917")
        XCTAssertEqual(record["playerID"] as? String, "")
        XCTAssertEqual(CloudKitCampaignDirectory.customItemChange(from: record), change)

        // The two kinds of LoadoutChange record never get mixed up (older app versions skip item records).
        XCTAssertNil(CloudKitCampaignDirectory.loadoutChange(from: record))
        let loadout = LoadoutChange(playerID: "p1", loadout: Loadout(mainHandID: "longsword"), authorID: "p1",
                                    date: Date(timeIntervalSince1970: 3_000))
        XCTAssertNil(CloudKitCampaignDirectory.customItemChange(from: CloudKitCampaignDirectory.loadoutRecord(loadout, code: "042917")))

        record["loadout"] = "not json" as CKRecordValue
        XCTAssertNil(CloudKitCampaignDirectory.customItemChange(from: record))
    }
}
