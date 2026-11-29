import XCTest
@testable import CrusadersKit

private let goblin = Creature(id: "goblin", name: "Goblin", size: .small, type: .humanoid, armorClass: 15,
                              hitPoints: 7, hitDice: "2d6", abilities: AbilityScores(str: 8, dex: 14, con: 10, int: 10, wis: 8, cha: 8),
                              challengeRating: 0.25)
private let wolf = Creature(id: "wolf", name: "Wolf", size: .medium, type: .beast, armorClass: 13,
                            hitPoints: 11, hitDice: "2d8 + 2", abilities: AbilityScores(str: 12, dex: 15, con: 12, int: 3, wis: 12, cha: 6),
                            challengeRating: 0.25)

final class EncounterTests: XCTestCase {
    func testCreaturesOfTheSameKindAreNumbered() {
        var encounter = Encounter(name: "Ambush")
        encounter.add(goblin)
        XCTAssertEqual(encounter.creatures.map(\.name), ["Goblin"])
        encounter.add(goblin, count: 2)
        encounter.add(wolf)
        XCTAssertEqual(encounter.creatures.map(\.name), ["Goblin 1", "Goblin 2", "Goblin 3", "Wolf"])
        XCTAssertEqual(encounter.summary, "3 × Goblin, Wolf")

        // Removing one doesn't reuse its number.
        encounter.remove(encounter.creatures[1].id)
        encounter.add(goblin)
        XCTAssertEqual(encounter.creatures.map(\.name), ["Goblin 1", "Goblin 3", "Wolf", "Goblin 4"])
        encounter.add(goblin, count: 0)
        XCTAssertEqual(encounter.creatures.count, 4)
    }

    func testABattleCreatureKeepsWhatCombatNeeds() {
        let creature = BattleCreature(goblin)
        XCTAssertEqual(creature.armorClass, 15)
        XCTAssertEqual(creature.maxHitPoints, 7)
        XCTAssertEqual(creature.initiativeBonus, 2)
        XCTAssertEqual(creature.creatureName, "Goblin")
        XCTAssertEqual(Encounter(name: "Empty").summary, "No creatures yet")
        XCTAssertEqual(BattleFolder(name: "Session 1").summary, "No fights yet")
    }

    func testCreaturesRollInitiativeWithTheirDexterity() {
        var encounter = Encounter(name: "Ambush")
        encounter.add(goblin)
        encounter.add(wolf)
        let start = FightStart.rolling(encounter, folderID: UUID(), playerIDs: ["p1"], roller: .sequence([10, 18]))
        XCTAssertEqual(start.creatureInitiatives.map(\.natural), [10, 18])
        XCTAssertEqual(start.creatureInitiatives.map(\.total), [12, 20])
        XCTAssertEqual(start.playerIDs, ["p1"])
    }
}

final class FightOrderTests: XCTestCase {
    private func fight(_ initiatives: [(String, Int?)], round: Int = 1, pointer: String? = nil,
                       defeated: Set<String> = []) -> Fight {
        let start = FightStart(folderID: UUID(), encounterID: UUID(), name: "Test", creatures: [],
                               creatureInitiatives: [], playerIDs: [])
        let combatants = initiatives.map { name, initiative -> Combatant in
            let creature = BattleCreature(creatureID: "c", creatureName: name, name: name, armorClass: 10,
                                          maxHitPoints: 5, initiativeBonus: 0)
            return Combatant(id: name, name: name, creature: creature, initiative: initiative,
                             hitPoints: defeated.contains(name) ? 0 : 5)
        }
        return Fight(start: start, combatants: combatants, round: round, pointer: pointer)
    }

    func testOrderIsHighestFirstAndPlayersWithoutARollWait() {
        let order = fight([("A", 5), ("B", 18), ("C", nil), ("D", 11)])
        XCTAssertEqual(order.ranked.map(\.name), ["B", "D", "A"])
        XCTAssertEqual(order.waiting.map(\.name), ["C"])
        XCTAssertEqual(order.current?.name, "B")
    }

    func testTiesGoToTheHigherDexterityThenPlayers() {
        let start = FightStart(folderID: UUID(), encounterID: UUID(), name: "Test", creatures: [],
                               creatureInitiatives: [], playerIDs: [])
        let quick = BattleCreature(creatureID: "c", creatureName: "Quick", name: "Quick", armorClass: 10, maxHitPoints: 5, initiativeBonus: 3)
        let slow = BattleCreature(creatureID: "c", creatureName: "Slow", name: "Slow", armorClass: 10, maxHitPoints: 5, initiativeBonus: 0)
        let fight = Fight(start: start, combatants: [
            Combatant(id: "slow", name: "Slow", creature: slow, initiative: 12, initiativeBonus: 0, hitPoints: 5),
            Combatant(id: "p1", name: "Aria", player: CampaignMember(id: "p1", name: "Sam"), initiative: 12),
            Combatant(id: "quick", name: "Quick", creature: quick, initiative: 12, initiativeBonus: 3, hitPoints: 5)
        ])
        XCTAssertEqual(fight.ranked.map(\.name), ["Quick", "Aria", "Slow"])
    }

    func testNextTurnWrapsIntoANewRound() {
        let start = fight([("A", 20), ("B", 10)])
        XCTAssertEqual(start.nextTurn?.combatant.name, "B")
        XCTAssertEqual(start.nextTurn?.round, 1)
        XCTAssertNil(start.previousTurn, "nothing before the first turn")

        let last = fight([("A", 20), ("B", 10)], pointer: "B")
        XCTAssertEqual(last.nextTurn?.combatant.name, "A")
        XCTAssertEqual(last.nextTurn?.round, 2)

        let secondRound = fight([("A", 20), ("B", 10)], round: 2, pointer: "A")
        XCTAssertEqual(secondRound.previousTurn?.combatant.name, "B")
        XCTAssertEqual(secondRound.previousTurn?.round, 1)
    }

    func testDefeatedCreaturesLoseTheirTurns() {
        let order = fight([("A", 20), ("B", 15), ("C", 10)], pointer: "B", defeated: ["B"])
        XCTAssertEqual(order.current?.name, "C", "B was on, then went down")
        XCTAssertEqual(order.turnOrder.map(\.name), ["A", "C"])
        XCTAssertEqual(order.nextTurn?.combatant.name, "A")
        XCTAssertEqual(order.nextTurn?.round, 2)
    }

    func testTheCornerListShowsEveryoneWhenShortAndTheNextFiveWhenLong() {
        let short = fight([("A", 20), ("B", 15), ("C", 10)], pointer: "B")
        XCTAssertEqual(short.cornerList().map(\.name), ["A", "B", "C"], "short: the whole order")

        let long = fight([("A", 20), ("B", 19), ("C", 18), ("D", 17), ("E", 16), ("F", 15), ("G", 14)], pointer: "F")
        XCTAssertEqual(long.cornerList().map(\.name), ["F", "G", "A", "B", "C"], "long: current then the next 4")
        XCTAssertEqual(long.upcoming(20).count, 7, "nobody is listed twice")
    }

    func testAllCreaturesDefeated() {
        XCTAssertTrue(fight([("A", 20), ("B", 10)], defeated: ["A", "B"]).allCreaturesDefeated)
        XCTAssertFalse(fight([("A", 20), ("B", 10)], defeated: ["A"]).allCreaturesDefeated)
        XCTAssertNil(fight([("A", 20)], defeated: ["A"]).current)
    }
}

final class CreatureAttackTests: XCTestCase {
    private func attack(_ text: String, name: String = "Bite") -> AttackOption? {
        AttackOption(creatureAction: CreatureFeature(name: name, description: text), index: 0)
    }

    func testReadsToHitAndDamage() throws {
        let scimitar = try XCTUnwrap(attack("Melee Weapon Attack: +4 to hit, reach 5 ft., one target. Hit: 5 (1d6 + 2) slashing damage.",
                                            name: "Scimitar"))
        XCTAssertEqual(scimitar.attackBonus, 4)
        XCTAssertEqual(scimitar.damage, DamageDice(count: 1, sides: 6, bonus: 2))
        XCTAssertEqual(scimitar.damageType, "slashing")
        XCTAssertNil(scimitar.saveText)
    }

    func testAddsExtraDamageButNotASavesDamage() throws {
        let bite = try XCTUnwrap(attack("Melee Weapon Attack: +14 to hit, reach 10 ft., one target. Hit: 19 (2d10 + 8) piercing damage plus 7 (2d6) fire damage."))
        XCTAssertEqual(bite.attackBonus, 14)
        XCTAssertEqual(bite.damage, DamageDice(terms: [.init(count: 2, sides: 10), .init(count: 2, sides: 6)], bonus: 8))
        XCTAssertEqual(bite.damageType, "piercing + fire")

        let spider = try XCTUnwrap(attack("Melee Weapon Attack: +5 to hit, reach 5 ft., one creature. Hit: 7 (1d8 + 3) piercing damage, and the target must make a DC 11 Constitution saving throw, taking 9 (2d8) poison damage on a failed save, or half as much damage on a successful one."))
        XCTAssertEqual(spider.damage, DamageDice(count: 1, sides: 8, bonus: 3))
        XCTAssertEqual(spider.damageType, "piercing")
    }

    func testSavingThrowActionsRollDamageWithTheDC() throws {
        let breath = try XCTUnwrap(attack("The dragon exhales fire in a 60-foot cone. Each creature in that area must make a DC 21 Dexterity saving throw, taking 63 (18d6) fire damage on a failed save, or half as much damage on a successful one.",
                                          name: "Fire Breath (Recharge 5–6)"))
        XCTAssertNil(breath.attackBonus)
        XCTAssertEqual(breath.saveText, "DC 21 Dexterity")
        XCTAssertEqual(breath.damage, DamageDice(count: 18, sides: 6))
        XCTAssertEqual(breath.damageType, "fire")
    }

    func testFlatDamageAndNothingToRoll() throws {
        let cat = try XCTUnwrap(attack("Melee Weapon Attack: +0 to hit, reach 5 ft., one target. Hit: 1 slashing damage.", name: "Claws"))
        XCTAssertEqual(cat.attackBonus, 0)
        XCTAssertEqual(cat.damage, DamageDice(terms: [], bonus: 1))

        let minus = try XCTUnwrap(attack("Melee Weapon Attack: −1 to hit, reach 5 ft., one target. Hit: 1 (1d4 − 1) bludgeoning damage."))
        XCTAssertEqual(minus.attackBonus, -1)
        XCTAssertEqual(minus.damage, DamageDice(count: 1, sides: 4, bonus: -1))

        XCTAssertNil(attack("The dragon makes three attacks: one with its bite and two with its claws.", name: "Multiattack"))
    }

    func testEverySRDCreatureActionReadsWithoutCrashing() throws {
        let creatures = try SRDCreatures.load()
        let attacks = creatures.flatMap(\.attackOptions)
        XCTAssertGreaterThan(attacks.count, 300)
        let goblin = try XCTUnwrap(creatures.first { $0.id == "goblin" })
        XCTAssertEqual(goblin.attackOptions.map(\.name), ["Scimitar", "Shortbow"])
        XCTAssertTrue(attacks.allSatisfy { $0.attackBonus != nil || $0.damage != nil })
    }

    func testRollingACreatureAttack() throws {
        let scimitar = try XCTUnwrap(attack("Melee Weapon Attack: +4 to hit, reach 5 ft., one target. Hit: 5 (1d6 + 2) slashing damage.",
                                            name: "Scimitar"))
        let hit = scimitar.roll(using: .sequence([20, 3, 5]))
        XCTAssertEqual(hit.toHit?.total, 24)
        XCTAssertEqual(hit.damage?.total, 10, "a natural 20 doubles the dice: 3 + 5 + 2")
        XCTAssertTrue(hit.chatText(characterName: "Goblin 1").hasPrefix("⚔️ Goblin 1 attacks with Scimitar"))
    }
}

/// A DM and two players sharing one directory.
@MainActor
private struct BattleTable {
    let dm: CampaignManager
    let player1: CampaignManager
    let player2: CampaignManager
    let code = "818181"

    init() {
        let directory = InMemoryCampaignDirectory()
        dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                             makeCode: { "818181" }, newMemberID: { "dm" })
        player1 = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        player2 = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p2" })
    }

    func setUp() async throws {
        try await dm.create(name: "Tomb", yourName: "Dana")
        try await player1.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        try await player2.join(code: code, yourName: "Lee", character: PlayerCharacter(name: "Bram", race: "", characterClass: ""))
        await dm.refresh()
    }

    var dmCampaign: Campaign { dm.campaign(code: code)! }

    /// A folder "Session 1" with one fight, "Ambush": 2 goblins and a wolf.
    func planAmbush() async throws -> (folder: UUID, encounter: UUID) {
        let folder = try await dm.createBattleFolder(named: " Session 1 ", inCampaign: code)
        let encounter = try await dm.addEncounter(named: "Ambush", toFolder: folder.id, inCampaign: code)
        try await dm.addCreature(goblin, count: 2, toEncounter: encounter, inFolder: folder.id, inCampaign: code)
        try await dm.addCreature(wolf, toEncounter: encounter, inFolder: folder.id, inCampaign: code)
        return (folder.id, encounter)
    }
}

@MainActor
final class CampaignBattleTests: XCTestCase {
    func testTheDMPlansFoldersOfFights() async throws {
        let table = BattleTable()
        try await table.setUp()
        let ids = try await table.planAmbush()
        let folders = table.dmCampaign.battleFolders
        XCTAssertEqual(folders.map(\.name), ["Session 1"])
        XCTAssertEqual(folders.first?.encounters.map(\.name), ["Ambush"])
        XCTAssertEqual(folders.first?.encounter(id: ids.encounter)?.summary, "2 × Goblin, Wolf")

        try await table.dm.createBattleFolder(named: "Session 2", inCampaign: table.code)
        try await table.dm.updateBattleFolder(ids.folder, inCampaign: table.code) { $0.name = "Session 1: the road" }
        XCTAssertEqual(table.dmCampaign.battleFolders.map(\.name), ["Session 1: the road", "Session 2"])

        try await table.dm.deleteBattleFolder(ids.folder, inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.battleFolders.map(\.name), ["Session 2"])
        // Battle events never show on a character's combat log.
        XCTAssertEqual(table.dmCampaign.combatState(of: "p1").events, [])
    }

    func testOnlyTheDMPlansAndRunsBattles() async throws {
        let table = BattleTable()
        try await table.setUp()
        let ids = try await table.planAmbush()
        await table.player1.refresh()
        await assertThrows(BattleError.onlyDungeonMaster) {
            try await table.player1.createBattleFolder(named: "Mine", inCampaign: table.code)
        }
        await assertThrows(BattleError.onlyDungeonMaster) {
            try await table.player1.startFight(ids.encounter, inFolder: ids.folder, inCampaign: table.code)
        }
        await assertThrows(BattleError.emptyName) {
            try await table.dm.createBattleFolder(named: "  ", inCampaign: table.code)
        }
        await assertThrows(BattleError.noFight) {
            try await table.dm.nextTurn(inCampaign: table.code)
        }
        let empty = try await table.dm.addEncounter(named: "Nobody", toFolder: ids.folder, inCampaign: table.code)
        await assertThrows(BattleError.noCreatures) {
            try await table.dm.startFight(empty, inFolder: ids.folder, inCampaign: table.code)
        }
    }

    func testAPlayersForgedBattleEventIsIgnored() {
        var campaign = Campaign(name: "T", joinCode: "111111", dungeonMaster: CampaignMember(id: "dm", name: "D"),
                                players: [CampaignMember(id: "p1", name: "S")])
        campaign.apply(CombatEvent(playerID: "p1", kind: .battleFolderSaved(BattleFolder(name: "Fake")), authorID: "p1"))
        XCTAssertEqual(campaign.battleFolders, [])
        let start = FightStart(folderID: UUID(), encounterID: UUID(), name: "Fake", creatures: [],
                               creatureInitiatives: [], playerIDs: ["p1"])
        campaign.apply(CombatEvent(playerID: "p1", kind: .fightStarted(start), authorID: "p1"))
        XCTAssertNil(campaign.activeFight)
    }

    func testStartingAFightRollsInitiativeAndPlayersAddTheirs() async throws {
        let table = BattleTable()
        try await table.setUp()
        let ids = try await table.planAmbush()
        // Goblins roll 10 and 3 (+2), the wolf 15 (+2).
        try await table.dm.startFight(ids.encounter, inFolder: ids.folder, inCampaign: table.code,
                                      roller: .sequence([10, 3, 15]))
        var fight = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertEqual(fight.name, "Ambush")
        XCTAssertEqual(fight.ranked.map(\.name), ["Wolf", "Goblin 1", "Goblin 2"])
        XCTAssertEqual(fight.ranked.map(\.initiative), [17, 12, 5])
        XCTAssertEqual(fight.waiting.map(\.name), ["Aria", "Bram"])

        // A player rolls their own (in the app or typed in from real dice); the DM types in the other.
        await table.player1.refresh()
        try await table.player1.setInitiative(14, natural: 12, for: "p1", inCampaign: table.code)
        await assertThrows(CombatError.notYourCharacter) {
            try await table.player1.setInitiative(20, for: "p2", inCampaign: table.code)
        }
        await assertThrows(BattleError.invalidInitiative) {
            try await table.player1.setInitiative(99, for: "p1", inCampaign: table.code)
        }
        await table.dm.refresh()
        try await table.dm.setInitiative(20, for: "p2", inCampaign: table.code)
        fight = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertEqual(fight.ranked.map(\.name), ["Bram", "Wolf", "Aria", "Goblin 1", "Goblin 2"])
        XCTAssertEqual(fight.waiting, [])
        XCTAssertEqual(fight.current?.name, "Bram")

        // Rolling again replaces the old roll.
        try await table.dm.setInitiative(1, for: "p2", inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.activeFight?.ranked.last?.name, "Bram")
    }

    func testTurnsGoRoundAndMoveTheCampaignsRoundOn() async throws {
        let table = BattleTable()
        try await table.setUp()
        let ids = try await table.planAmbush()
        try await table.dm.startFight(ids.encounter, inFolder: ids.folder, inCampaign: table.code,
                                      roller: .sequence([10, 3, 15]))
        try await table.dm.setInitiative(20, for: "p1", inCampaign: table.code)
        try await table.dm.setInitiative(1, for: "p2", inCampaign: table.code)
        // Aria 20, Wolf 17, Goblin 1 12, Goblin 2 5, Bram 1
        XCTAssertEqual(table.dmCampaign.activeFight?.current?.name, "Aria")
        for _ in 0..<4 { try await table.dm.nextTurn(inCampaign: table.code) }
        XCTAssertEqual(table.dmCampaign.activeFight?.current?.name, "Bram")
        XCTAssertEqual(table.dmCampaign.round, 0)

        try await table.dm.nextTurn(inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.activeFight?.current?.name, "Aria")
        XCTAssertEqual(table.dmCampaign.activeFight?.round, 2)
        XCTAssertEqual(table.dmCampaign.round, 1, "a new fight round counts down potion effects")

        try await table.dm.previousTurn(inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.activeFight?.current?.name, "Bram")
        XCTAssertEqual(table.dmCampaign.activeFight?.round, 1)

        // Players see whose turn it is.
        await table.player2.refresh()
        XCTAssertEqual(table.player2.campaign(code: table.code)?.activeFight?.current?.name, "Bram")
    }

    func testCreaturesTakeDamageAndDefeatedOnesAreSkipped() async throws {
        let table = BattleTable()
        try await table.setUp()
        let ids = try await table.planAmbush()
        try await table.dm.startFight(ids.encounter, inFolder: ids.folder, inCampaign: table.code,
                                      roller: .sequence([10, 3, 15]))
        let fight = try XCTUnwrap(table.dmCampaign.activeFight)
        let wolf = try XCTUnwrap(fight.ranked.first { $0.name == "Wolf" }?.creature)
        try await table.dm.changeCreatureHitPoints(wolf.id, by: -4, inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.activeFight?.combatant(id: wolf.id.uuidString)?.hitPointsText, "7 / 11 HP")
        try await table.dm.changeCreatureHitPoints(wolf.id, by: 50, inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.activeFight?.combatant(id: wolf.id.uuidString)?.hitPoints, 11, "never above max")
        try await table.dm.changeCreatureHitPoints(wolf.id, by: -99, inCampaign: table.code)
        let after = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertEqual(after.combatant(id: wolf.id.uuidString)?.hitPoints, 0)
        XCTAssertEqual(after.current?.name, "Goblin 1", "the wolf was first, and is down")
        await assertThrows(BattleError.invalidAmount) {
            try await table.dm.changeCreatureHitPoints(wolf.id, by: 0, inCampaign: table.code)
        }
        await assertThrows(BattleError.notInFight) {
            try await table.dm.changeCreatureHitPoints(UUID(), by: -1, inCampaign: table.code)
        }
    }

    func testEndingAFightAndStartingTheNextOne() async throws {
        let table = BattleTable()
        try await table.setUp()
        let ids = try await table.planAmbush()
        try await table.dm.startFight(ids.encounter, inFolder: ids.folder, inCampaign: table.code)
        let first = try XCTUnwrap(table.dmCampaign.activeFight?.id)
        // Starting another ends the one that was going.
        try await table.dm.startFight(ids.encounter, inFolder: ids.folder, inCampaign: table.code)
        let second = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertNotEqual(second.id, first)
        XCTAssertEqual(second.waiting.count, 2, "everyone rolls again")
        try await table.dm.endFight(inCampaign: table.code)
        XCTAssertNil(table.dmCampaign.activeFight)
        XCTAssertEqual(table.dmCampaign.battleFolders.count, 1, "the plan stays for next time")
    }

    func testRefreshingOneCampaign() async throws {
        let table = BattleTable()
        try await table.setUp()
        let ids = try await table.planAmbush()
        try await table.dm.startFight(ids.encounter, inFolder: ids.folder, inCampaign: table.code)
        XCTAssertNil(table.player1.campaign(code: table.code)?.activeFight)
        await table.player1.refresh(code: table.code)
        XCTAssertNotNil(table.player1.campaign(code: table.code)?.activeFight)
        await table.player1.refresh(code: "000000")
    }

    func testBattleEventsSurviveSavingAndLoading() throws {
        var encounter = Encounter(name: "Ambush")
        encounter.add(goblin, count: 2)
        let folder = BattleFolder(name: "Session 1", encounters: [encounter])
        let start = FightStart.rolling(encounter, folderID: folder.id, playerIDs: ["p1"], roller: .sequence([4, 5]))
        let events = [
            CombatEvent(playerID: "", kind: .battleFolderSaved(folder), authorID: "dm"),
            CombatEvent(playerID: "", kind: .fightStarted(start), authorID: "dm"),
            CombatEvent(playerID: "p1", kind: .initiativeRolled(fightID: start.fightID, total: 9, natural: 7), authorID: "p1"),
            CombatEvent(playerID: "", kind: .turnPassed(fightID: start.fightID, combatantID: "p1", round: 2), authorID: "dm"),
            CombatEvent(playerID: "", kind: .creatureHitPoints(fightID: start.fightID, creatureID: encounter.creatures[0].id,
                                                               change: -3), authorID: "dm"),
            CombatEvent(playerID: "", kind: .fightEnded(fightID: start.fightID), authorID: "dm")
        ]
        let data = try JSONEncoder().encode(events)
        XCTAssertEqual(try JSONDecoder().decode([CombatEvent].self, from: data), events)
    }

    private func assertThrows<E: Error & Equatable>(
        _ expected: E,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () async throws -> Any
    ) async {
        do {
            _ = try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? E, expected, file: file, line: line)
        }
    }
}

final class BattleErrorMessageTests: XCTestCase {
    func testEveryErrorHasAMessage() {
        let errors: [BattleError] = [.emptyName, .onlyDungeonMaster, .folderNotFound, .encounterNotFound, .noCreatures,
                                     .noFight, .notInFight, .invalidInitiative, .invalidAmount]
        for error in errors {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty, "\(error)")
        }
    }
}
