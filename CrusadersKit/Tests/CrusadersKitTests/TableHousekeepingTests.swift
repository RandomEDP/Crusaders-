import XCTest
@testable import CrusadersKit

/// Fixes from the end-to-end QA pass: leaving and deleting campaigns, party lists that follow level-ups,
/// refreshes that never go backwards, rests and hit dice, XP from fights, and inventories showing current names.
@MainActor
final class TableHousekeepingTests: XCTestCase {
    private var directory: InMemoryCampaignDirectory!
    private var dm: CampaignManager!
    private var player: CampaignManager!
    private var other: CampaignManager!
    private var code = ""
    private var hero = PlayerCharacter(name: "Thalia", race: "Human", characterClass: "Fighter", level: 1)

    override func setUp() async throws {
        directory = InMemoryCampaignDirectory()
        dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "dm" })
        player = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        other = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p2" })
        code = try await dm.create(name: "Night Below", yourName: "Dana").joinCode
        try await player.join(code: code, yourName: "Sam", character: hero)
        try await other.join(code: code, yourName: "Ava",
                             character: PlayerCharacter(name: "Aria", race: "Elf", characterClass: "Wizard"))
        await dm.refresh()
    }

    // MARK: Leaving and deleting

    func testAPlayerLeavesAndComesOffEveryonesPartyList() async throws {
        try await player.leaveCampaign(code: code)
        XCTAssertNil(player.campaign(code: code))
        await dm.refresh()
        XCTAssertEqual(dm.campaign(code: code)?.players.map(\.id), ["p2"])
        // Rejoining with the same character works again.
        try await player.join(code: code, yourName: "Sam", character: hero)
        XCTAssertEqual(player.campaign(code: code)?.players.map(\.id), ["p2", "p1"])
    }

    func testTheDMDeletesTheCampaignAndPlayersAreToldOnRefresh() async throws {
        await assertThrows(CampaignError.notAPlayer) { try await self.dm.leaveCampaign(code: self.code) }
        await assertThrows(CampaignError.onlyDungeonMasterCanDelete) { try await self.player.deleteCampaign(code: self.code) }

        try await dm.deleteCampaign(code: code)
        XCTAssertNil(dm.campaign(code: code))
        await player.refresh()
        XCTAssertNil(player.campaign(code: code))
        XCTAssertEqual(player.endedCampaigns, ["Night Below"])
        XCTAssertNil(player.refreshError)
        let newcomer = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence())
        await assertThrows(CampaignError.campaignNotFound) {
            try await newcomer.join(code: self.code, yourName: "Bo", character: self.hero)
        }
    }

    // MARK: Party list follows the character

    func testALevelUpReachesTheDMsPartyList() async throws {
        hero.level = 2
        let updated = try await player.updateCharacter(hero, inCampaign: code)
        XCTAssertEqual(updated?.player(id: "p1")?.character?.summary, "Level 2 Human Fighter")
        let unchanged = try await player.updateCharacter(hero, inCampaign: code)
        XCTAssertNil(unchanged, "nothing sent when nothing changed")
        let someoneElse = try await player.updateCharacter(PlayerCharacter(name: "X", race: "", characterClass: ""),
                                                           inCampaign: code)
        XCTAssertNil(someoneElse, "only the character this player joined with")
        await dm.refresh()
        XCTAssertEqual(dm.campaign(code: code)?.player(id: "p1")?.character?.summary, "Level 2 Human Fighter")
    }

    // MARK: Refreshing never goes backwards

    func testARefreshThatIsOlderThanWhatsSavedIsIgnored() async throws {
        let stale = try XCTUnwrap(dm.campaign(code: code))
        try await dm.giveCoins(5, of: .gp, to: "p1", inCampaign: code)
        // An older copy of the campaign lands from a slow fetch.
        let slow = InMemoryCampaignDirectory(campaigns: [stale])
        let saved = InMemoryCampaignPersistence(SavedCampaigns(me: dm.me, book: dm.book))
        let reopened = CampaignManager(directory: slow, persistence: saved)
        await reopened.refresh()
        XCTAssertEqual(reopened.campaign(code: code)?.purse(of: "p1"), CoinPurse([.gp: 5]))
        await reopened.refresh(code: code)
        XCTAssertEqual(reopened.campaign(code: code)?.purse(of: "p1"), CoinPurse([.gp: 5]))
    }

    // MARK: Rests, hit dice and experience

    func testPlayersCanRestTheirOwnCharacterButNotGiveThemselvesXP() async throws {
        try await dm.dealDamage(6, to: "p1", inCampaign: code)
        await other.refresh(code: code)
        // Someone else's rest on Sam's character is ignored.
        let meddled = try await other.record([CombatEvent(playerID: "p1", kind: .longRest, authorID: "p2",
                                                          date: Date().addingTimeInterval(1))], code: code)
        XCTAssertEqual(meddled.combatState(of: "p1").health(maxHitPoints: 12).current, 6)
        XCTAssertTrue(meddled.characterEvents(for: "p1").isEmpty)

        await player.refresh(code: code)
        try await player.restOwnCharacter(inCampaign: code)
        XCTAssertEqual(player.campaign(code: code)?.combatState(of: "p1").health(maxHitPoints: 12).current, 12)
        await assertThrows(CampaignError.playerNotFound) {
            try await self.dm.restOwnCharacter(inCampaign: self.code)
        }

        var campaign = try XCTUnwrap(player.campaign(code: code))
        campaign.apply(CombatEvent(playerID: "p1", kind: .experienceAwarded(amount: 1000, fightID: nil), authorID: "p1",
                                   date: Date().addingTimeInterval(5)))
        XCTAssertFalse(campaign.characterEvents(for: "p1").contains {
            if case .experienceAwarded = $0.kind { return true } else { return false }
        }, "a player's own XP award is ignored")
    }

    func testHitDiceHealOnAShortRestAndHalfComeBackOnALongRest() async throws {
        try await dm.dealDamage(8, to: "p1", inCampaign: code)
        await player.refresh(code: code)
        try await player.healWithHitDice(5, dice: "1d10 + 1", inCampaign: code)
        XCTAssertEqual(player.campaign(code: code)?.combatState(of: "p1").health(maxHitPoints: 12).current, 9)
        await assertThrows(CombatError.invalidAmount) { try await self.player.healWithHitDice(0, dice: "", inCampaign: self.code) }

        var fighter = PlayerCharacter(name: "Bram", race: "Human", characterClass: "Fighter", level: 5)
        XCTAssertEqual(fighter.hitDiceRemaining, 5)
        try fighter.spendHitDice(4)
        XCTAssertEqual(fighter.hitDiceRemaining, 1)
        XCTAssertThrowsError(try fighter.spendHitDice(2)) { XCTAssertEqual($0 as? CharacterError, .noHitDiceLeft) }
        fighter.rest(long: false)
        XCTAssertEqual(fighter.hitDiceRemaining, 1, "a short rest doesn't bring hit dice back")
        fighter.rest(long: true)
        XCTAssertEqual(fighter.hitDiceRemaining, 3, "half of 5, rounded down, comes back")

        let data = try JSONEncoder().encode(fighter)
        XCTAssertEqual(try JSONDecoder().decode(PlayerCharacter.self, from: data).hitDiceUsed, 2)
    }

    func testTheDMSharesAFightsXPAndItIsMarkedGiven() async throws {
        let fightID = UUID()
        XCTAssertFalse(try XCTUnwrap(dm.campaign(code: code)).experienceWasAwarded(forFight: fightID))
        try await dm.awardExperience(101, forFight: fightID, inCampaign: code)
        let campaign = try XCTUnwrap(dm.campaign(code: code))
        XCTAssertTrue(campaign.experienceWasAwarded(forFight: fightID))
        for id in ["p1", "p2"] {
            let awards = campaign.characterEvents(for: id).compactMap { event -> Int? in
                if case .experienceAwarded(let amount, _) = event.kind { return amount } else { return nil }
            }
            XCTAssertEqual(awards, [50], "101 XP between two players, rounded down")
        }
        await assertThrows(CombatError.onlyDungeonMaster) {
            try await self.player.awardExperience(100, inCampaign: self.code)
        }
        await assertThrows(CombatError.invalidAmount) { try await self.dm.awardExperience(1, inCampaign: self.code) }
    }

    func testTheDMsLongRestIsListedForThePlayersPhoneToApply() async throws {
        try await dm.longRest("p1", inCampaign: code)
        let events = try XCTUnwrap(dm.campaign(code: code)).characterEvents(for: "p1")
        XCTAssertEqual(events.count, 1)
        XCTAssertTrue(try XCTUnwrap(dm.campaign(code: code)).characterEvents(for: "p2").isEmpty)
    }

    // MARK: Item names

    func testInventoriesShowTheItemsCurrentName() async throws {
        try await dm.addItem(itemID: "rope", name: "Old rope name", quantity: 1, to: "p1", inCampaign: code)
        try await dm.addItem(itemID: "gone-item", name: "Lost thing", quantity: 1, to: "p1", inCampaign: code)
        let rope = EquipmentItem(id: "rope", name: "Hempen Rope", category: .gear, group: "Gear")
        let catalog = ItemCatalog(baseItems: [rope])
        let names = try XCTUnwrap(dm.campaign(code: code)).inventory(of: "p1", namedFrom: catalog).map(\.name)
        XCTAssertEqual(names, ["Hempen Rope", "Lost thing"])
    }

    private func assertThrows<E: Error & Equatable>(_ expected: E, file: StaticString = #filePath, line: UInt = #line,
                                                    _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? E, expected, file: file, line: line)
        }
    }
}
