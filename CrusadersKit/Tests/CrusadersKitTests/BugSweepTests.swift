import XCTest
@testable import CrusadersKit

// Bugs found in the December 2026 bug sweep, each with the test that shows it's fixed.

private let horse = Creature(id: "riding-horse", name: "Riding Horse", size: .large, type: .beast, armorClass: 10,
                             hitPoints: 13, hitDice: "2d10 + 2", speed: "60 ft.",
                             abilities: AbilityScores(str: 16, dex: 10, con: 12, int: 2, wis: 11, cha: 7),
                             challengeRating: 0.25)

/// A campaign directory whose search can lag behind its saves, like iCloud's does for a few seconds: while
/// `lag(behind:)` holds a copy, every search answers with that copy (plus the change just saved, as the real
/// directory adds it). Saves still reach the real store underneath.
private actor LaggingDirectory: CampaignDirectory {
    private let inner = InMemoryCampaignDirectory()
    private var stale: Campaign?

    func lag(behind campaign: Campaign?) {
        stale = campaign
    }

    func publish(_ campaign: Campaign) async throws {
        try await inner.publish(campaign)
    }

    func campaign(forJoinCode code: String) async throws -> Campaign? {
        if let stale { return stale }
        return try await inner.campaign(forJoinCode: code)
    }

    func addPlayer(_ player: CampaignMember, toCampaignWithCode code: String) async throws -> Campaign {
        try await inner.addPlayer(player, toCampaignWithCode: code)
    }

    func record(_ change: InventoryChange, inCampaignWithCode code: String) async throws -> Campaign {
        let fresh = try await inner.record(change, inCampaignWithCode: code)
        guard var copy = stale else { return fresh }
        copy.apply(change)
        return copy
    }

    func record(_ change: LoadoutChange, inCampaignWithCode code: String) async throws -> Campaign {
        let fresh = try await inner.record(change, inCampaignWithCode: code)
        guard var copy = stale else { return fresh }
        copy.apply(change)
        return copy
    }

    func record(_ events: [CombatEvent], inCampaignWithCode code: String) async throws -> Campaign {
        let fresh = try await inner.record(events, inCampaignWithCode: code)
        guard var copy = stale else { return fresh }
        for event in events { copy.apply(event) }
        return copy
    }

    func record(_ change: CoinChange, inCampaignWithCode code: String) async throws -> Campaign {
        let fresh = try await inner.record(change, inCampaignWithCode: code)
        guard var copy = stale else { return fresh }
        copy.apply(change)
        return copy
    }

    func record(_ change: CustomItemChange, inCampaignWithCode code: String) async throws -> Campaign {
        let fresh = try await inner.record(change, inCampaignWithCode: code)
        guard var copy = stale else { return fresh }
        copy.apply(change)
        return copy
    }

    func record(_ change: PortraitChange, inCampaignWithCode code: String) async throws -> Campaign {
        let fresh = try await inner.record(change, inCampaignWithCode: code)
        guard var copy = stale else { return fresh }
        copy.apply(change)
        return copy
    }

    func removePlayer(_ memberID: String, fromCampaignWithCode code: String) async throws {
        try await inner.removePlayer(memberID, fromCampaignWithCode: code)
    }

    func deleteCampaign(code: String) async throws {
        try await inner.deleteCampaign(code: code)
    }
}

@MainActor
final class CampaignLogMergeTests: XCTestCase {
    private let code = "515151"

    func testMergingKeepsEveryChangeOnceInDateOrder() {
        let start = Date(timeIntervalSince1970: 1_000)
        let first = CombatEvent(playerID: "p1", kind: .healing(amount: 1), authorID: "dm", date: start)
        let second = CombatEvent(playerID: "p1", kind: .healing(amount: 2), authorID: "dm", date: start.addingTimeInterval(1))
        let third = CombatEvent(playerID: "p1", kind: .healing(amount: 3), authorID: "dm", date: start.addingTimeInterval(2))
        let coins = CoinChange(playerID: "p1", deltas: [.gp: 5], authorID: "dm", date: start)
        var latest = Campaign(name: "New name", joinCode: code, dungeonMaster: CampaignMember(id: "dm", name: "Dana"),
                              players: [CampaignMember(id: "p2", name: "Lee")], combatEvents: [first, third])
        let older = Campaign(name: "Old name", joinCode: code, dungeonMaster: CampaignMember(id: "dm", name: "Dana"),
                             players: [CampaignMember(id: "p1", name: "Sam")], combatEvents: [first, second],
                             coinChanges: [coins])
        latest.mergeLogs(from: older)
        XCTAssertEqual(latest.combatEvents.map(\.id), [first.id, second.id, third.id])
        XCTAssertEqual(latest.coinChanges.map(\.id), [coins.id])
        // The name and party come from the copy merged into.
        XCTAssertEqual(latest.name, "New name")
        XCTAssertEqual(latest.players.map(\.id), ["p2"])
        // Merging again changes nothing.
        let once = latest
        latest.mergeLogs(from: older)
        XCTAssertEqual(latest, once)
    }

    func testASearchThatLagsBehindASaveNoLongerLosesTheSaveBeforeIt() async throws {
        let directory = LaggingDirectory()
        let dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                                 makeCode: { "515151" }, newMemberID: { "dm" })
        let player = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        try await dm.create(name: "Road", yourName: "Dana")
        try await player.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        await dm.refresh()
        let bramble = try await dm.giveMount(horse, named: "Bramble", inCampaign: code)
        try await dm.addToSaddlebags(itemID: "rope-hempen-50-feet", name: "Rope", quantity: 2, mount: bramble.id,
                                     inCampaign: code)
        await player.refresh()

        // From here on, iCloud's search shows the campaign as it was before the next saves.
        await directory.lag(behind: player.campaign(code: code))

        // Taking an item out of the saddlebags is two saves: the saddlebags, then the inventory. The second
        // search didn't show the first save yet, so the item used to vanish from both until the next refresh.
        try await player.takeFromSaddlebags(itemID: "rope-hempen-50-feet", quantity: 1, to: "p1", mount: bramble.id,
                                            inCampaign: code)
        var campaign = try XCTUnwrap(player.campaign(code: code))
        XCTAssertEqual(campaign.inventory(of: "p1").first?.quantity, 1)
        XCTAssertEqual(campaign.mount(id: bramble.id)?.saddlebags.first?.quantity, 1)

        // Two quick hits on the mount: the second save's search used to undo the first hit.
        try await dm.changeMountHitPoints(bramble.id, by: -3, inCampaign: code)
        try await dm.changeMountHitPoints(bramble.id, by: -4, inCampaign: code)
        XCTAssertEqual(dm.campaign(code: code)?.mount(id: bramble.id)?.hitPoints, 6)

        // A refresh that lags behind still brings in what's new and keeps what this phone already has.
        await dm.refresh(code: code)
        XCTAssertEqual(dm.campaign(code: code)?.mount(id: bramble.id)?.hitPoints, 6)

        // Once the search catches up, every change is there exactly once.
        await directory.lag(behind: nil)
        await dm.refresh(code: code)
        await player.refresh(code: code)
        campaign = try XCTUnwrap(player.campaign(code: code))
        XCTAssertEqual(campaign.mount(id: bramble.id)?.hitPoints, 6)
        XCTAssertEqual(campaign.inventory(of: "p1").first?.quantity, 1)
        XCTAssertEqual(dm.campaign(code: code)?.inventory(of: "p1").first?.quantity, 1)
        XCTAssertEqual(Set(campaign.combatEvents.map(\.id)).count, campaign.combatEvents.count)
    }
}

@MainActor
final class MountControllerLeftTests: XCTestCase {
    func testAMountWhoseControllerLeftGoesBackToTheDungeonMaster() async throws {
        let code = "616161"
        let directory = InMemoryCampaignDirectory()
        let dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                                 makeCode: { "616161" }, newMemberID: { "dm" })
        let player = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        try await dm.create(name: "Road", yourName: "Dana")
        try await player.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        await dm.refresh()
        let bramble = try await dm.giveMount(horse, named: "Bramble", controlledBy: "p1", inCampaign: code)
        await player.refresh()
        try await player.ride(bramble.id, control: .controlled, inCampaign: code)

        try await player.leaveCampaign(code: code)
        await dm.refresh()
        let state = try XCTUnwrap(dm.campaign(code: code)?.mount(id: bramble.id))
        XCTAssertNil(state.riderID)
        XCTAssertNil(state.mount.controllerID)

        // Saving the mount used to fail with "player not found", because it still named the player who left.
        var renamed = state.mount
        renamed.name = "Old Bramble"
        try await dm.saveMount(renamed, inCampaign: code)
        XCTAssertEqual(dm.campaign(code: code)?.mount(id: bramble.id)?.mount.name, "Old Bramble")
    }

    func testSaddlebagsShowTheItemsCurrentNames() {
        let catalog = ItemCatalog(baseItems: (try? SRDItems.load()) ?? [])
        let state = MountState(mount: Mount(horse), saddlebags: [
            InventoryEntry(itemID: "rope-hempen-50-feet", name: "Old rope name", quantity: 2),
            InventoryEntry(itemID: "custom-gone", name: "Lucky charm", quantity: 1)
        ])
        let named = state.saddlebags(namedFrom: catalog)
        XCTAssertEqual(named.map(\.name), ["Rope, Hempen (50 feet)", "Lucky charm"])
        XCTAssertEqual(named.map(\.quantity), [2, 1])
    }
}

final class SavingThrowConditionTests: XCTestCase {
    private func goblin(_ conditionIDs: [String]) -> Combatant {
        Combatant(id: "goblin", name: "Goblin", initiative: 10, conditions: conditionIDs.compactMap { id in
            BattleCondition.standard.first { $0.id == id }.map { AppliedCondition(condition: $0, startRound: 1, rounds: nil) }
        })
    }

    func testStunnedParalyzedAndUnconsciousCreaturesFailStrengthAndDexteritySaves() {
        let stunned = goblin(["stunned"])
        XCTAssertEqual(stunned.conditionsFailingSave(.dex), ["Stunned"])
        XCTAssertEqual(stunned.conditionsFailingSave(.str), ["Stunned"])
        XCTAssertEqual(stunned.conditionsFailingSave(.con), [])
        XCTAssertEqual(stunned.savingThrowNote(.dex), "Stunned: it fails Dexterity saves automatically.")
        XCTAssertNil(stunned.savingThrowNote(.wis))
        for id in ["paralyzed", "petrified", "unconscious"] {
            XCTAssertFalse(goblin([id]).conditionsFailingSave(.str).isEmpty, id)
        }
        // Failing outright wins over disadvantage.
        XCTAssertEqual(goblin(["paralyzed", "restrained"]).savingThrowNote(.dex),
                       "Paralyzed: it fails Dexterity saves automatically.")
    }

    func testRestrainedCreaturesSaveWithDisadvantageOnDexterity() {
        let restrained = goblin(["restrained"])
        XCTAssertEqual(restrained.suggestedSaveMode(.dex), .disadvantage)
        XCTAssertEqual(restrained.suggestedSaveMode(.str), .normal)
        XCTAssertEqual(restrained.savingThrowNote(.dex), "Restrained: disadvantage on Dexterity saves is suggested.")
        XCTAssertEqual(goblin([]).suggestedSaveMode(.dex), .normal)
        XCTAssertNil(goblin(["poisoned"]).savingThrowNote(.dex))
    }
}
