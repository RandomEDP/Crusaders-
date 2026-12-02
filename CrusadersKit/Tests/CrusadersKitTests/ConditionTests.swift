import XCTest
@testable import CrusadersKit

private let orc = Creature(id: "orc", name: "Orc", size: .medium, type: .humanoid, armorClass: 13, hitPoints: 15, hitDice: "2d8 + 6",
                           abilities: AbilityScores(str: 16, dex: 12, con: 16, int: 7, wis: 11, cha: 10),
                           conditionImmunities: "poisoned, frightened")

final class ConditionRulesTests: XCTestCase {
    private func condition(_ id: String) -> BattleCondition {
        BattleCondition.standard.first { $0.id == id }!
    }

    private func orcWith(_ ids: [String]) -> Combatant {
        let creature = BattleCreature(orc)
        return Combatant(id: "o", name: "Orc", creature: creature, initiative: 10, hitPoints: 15,
                         conditions: ids.map { AppliedCondition(condition: condition($0), startRound: 1, rounds: nil) })
    }

    func testTheFifteenConditionsAreThere() {
        XCTAssertEqual(BattleCondition.standard.count, 15)
        XCTAssertEqual(BattleCondition.standard.map(\.name), BattleCondition.standard.map(\.name).sorted())
        XCTAssertTrue(BattleCondition.standard.allSatisfy { !$0.isCustom && !$0.details.isEmpty })
    }

    func testConditionsChangeHowItAttacks() {
        XCTAssertEqual(orcWith([]).attackMode, .normal)
        XCTAssertNil(orcWith([]).attackModeReason)
        XCTAssertEqual(orcWith(["poisoned", "prone"]).attackMode, .disadvantage)
        XCTAssertEqual(orcWith(["poisoned", "prone"]).attackModeReason, "Poisoned, Prone")
        XCTAssertEqual(orcWith(["invisible"]).attackMode, .advantage)
        XCTAssertEqual(orcWith(["invisible", "blinded"]).attackMode, .normal, "advantage and disadvantage cancel out")
        XCTAssertEqual(orcWith(["charmed"]).attackMode, .normal)
    }

    func testConditionsChangeSpeedACAndWhetherItCanAct() {
        XCTAssertFalse(orcWith(["prone"]).speedIsZero)
        XCTAssertTrue(orcWith(["grappled"]).speedIsZero)
        XCTAssertNil(orcWith(["grappled"]).cantActReason)
        XCTAssertEqual(orcWith(["stunned", "poisoned"]).cantActReason, "Stunned")
        XCTAssertEqual(orcWith([]).armorClass, 13)
        var shaken = orcWith([])
        shaken.conditions = [AppliedCondition(condition: BattleCondition(id: "custom-a", name: "Shaken",
                                                                         effects: ConditionEffects(armorClassChange: -2)),
                                              startRound: 1, rounds: nil)]
        XCTAssertEqual(shaken.armorClass, 11)
        XCTAssertNil(Combatant(id: "p", name: "Aria", initiative: 3).armorClass, "players' AC is on their sheet")
        XCTAssertEqual(ConditionEffects(attackMode: .disadvantage, armorClassChange: -2, speedZero: true, cantAct: true).summary,
                       ["Disadvantage on its attacks", "AC −2", "Speed 0", "Can't take actions"])
        XCTAssertEqual(ConditionEffects(attackMode: .advantage, armorClassChange: 1).summary, ["Advantage on its attacks", "AC +1"])
    }

    func testConditionsRunOutAfterTheirRounds() {
        let poisoned = AppliedCondition(condition: condition("poisoned"), startRound: 2, rounds: 3)
        XCTAssertEqual(poisoned.roundsLeft(atRound: 2), 3)
        XCTAssertEqual(poisoned.label(atRound: 2), "Poisoned · 3 rounds left")
        XCTAssertEqual(poisoned.label(atRound: 4), "Poisoned · 1 round left")
        XCTAssertTrue(poisoned.isActive(atRound: 4))
        XCTAssertFalse(poisoned.isActive(atRound: 5))
        let prone = AppliedCondition(condition: condition("prone"), startRound: 1, rounds: nil)
        XCTAssertNil(prone.roundsLeft(atRound: 99))
        XCTAssertTrue(prone.isActive(atRound: 99))
        XCTAssertEqual(prone.label(atRound: 3), "Prone")
    }

    func testImmunitiesComeFromTheStatBlock() {
        XCTAssertTrue(orc.isImmune(toCondition: "Poisoned"))
        XCTAssertTrue(orc.isImmune(toCondition: "frightened"))
        XCTAssertFalse(orc.isImmune(toCondition: "Prone"))
        XCTAssertFalse(Creature(id: "x", name: "X", size: .tiny, type: .beast).isImmune(toCondition: "Poisoned"))
    }

    func testConditionsAreSavedAndLoaded() throws {
        let custom = BattleCondition(id: "custom-web", name: "Webbed", details: "Stuck in webs.",
                                     effects: ConditionEffects(attackMode: .disadvantage, armorClassChange: -1, speedZero: true),
                                     defaultRounds: 2)
        let applied = AppliedCondition(condition: custom, startRound: 3, rounds: 2)
        let events = [
            CombatEvent(playerID: "", kind: .customConditionSaved(custom), authorID: "dm"),
            CombatEvent(playerID: "", kind: .creatureConditionAdded(fightID: UUID(), creatureID: UUID(), condition: applied), authorID: "dm"),
            CombatEvent(playerID: "", kind: .creatureConditionRemoved(fightID: UUID(), creatureID: UUID(), appliedID: applied.id), authorID: "dm"),
            CombatEvent(playerID: "", kind: .customConditionDeleted(conditionID: custom.id), authorID: "dm")
        ]
        let data = try JSONEncoder().encode(events)
        XCTAssertEqual(try JSONDecoder().decode([CombatEvent].self, from: data), events)

        // Effects saved by a later version with fewer or more fields still load.
        let effects = try JSONDecoder().decode(ConditionEffects.self, from: Data(#"{"speedZero":true,"glows":true}"#.utf8))
        XCTAssertEqual(effects, ConditionEffects(speedZero: true))
    }
}

/// A DM and a player sharing one directory, with a fight against two orcs going.
@MainActor
private struct ConditionTable {
    let dm: CampaignManager
    let player: CampaignManager
    let code = "727272"

    init() {
        let directory = InMemoryCampaignDirectory()
        dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                             makeCode: { "727272" }, newMemberID: { "dm" })
        player = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
    }

    /// Starts the fight and returns the two orcs' ids.
    func startFight() async throws -> [UUID] {
        try await dm.create(name: "Keep", yourName: "Dana")
        try await player.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        await dm.refresh()
        let folder = try await dm.createBattleFolder(named: "Session 1", inCampaign: code)
        let encounter = try await dm.addEncounter(named: "Gate", toFolder: folder.id, inCampaign: code)
        try await dm.addCreature(orc, count: 2, toEncounter: encounter, inFolder: folder.id, inCampaign: code)
        try await dm.startFight(encounter, inFolder: folder.id, inCampaign: code, roller: .sequence([15, 5]))
        try await dm.setInitiative(10, for: "p1", inCampaign: code)
        return fight.combatants.compactMap(\.creature?.id).sorted { $0.uuidString < $1.uuidString }
    }

    var campaign: Campaign { dm.campaign(code: code)! }
    var fight: Fight { campaign.activeFight! }

    func combatant(_ id: UUID) -> Combatant { fight.combatant(id: id.uuidString)! }
}

@MainActor
final class CampaignConditionTests: XCTestCase {
    private var prone: BattleCondition { BattleCondition.standard.first { $0.id == "prone" }! }
    private var poisoned: BattleCondition { BattleCondition.standard.first { $0.id == "poisoned" }! }

    func testTheDMGivesAndRemovesConditions() async throws {
        let table = ConditionTable()
        let orcs = try await table.startFight()
        try await table.dm.addCondition(prone, rounds: nil, to: orcs[0], inCampaign: table.code)
        try await table.dm.addCondition(poisoned, rounds: 2, to: orcs[0], inCampaign: table.code)
        XCTAssertEqual(table.combatant(orcs[0]).conditions.map(\.condition.name), ["Prone", "Poisoned"])
        XCTAssertEqual(table.combatant(orcs[0]).attackMode, .disadvantage)
        XCTAssertEqual(table.combatant(orcs[1]).conditions, [], "only the one picked")

        // Giving Poisoned again starts it over rather than adding a second one.
        try await table.dm.addCondition(poisoned, rounds: 5, to: orcs[0], inCampaign: table.code)
        XCTAssertEqual(table.combatant(orcs[0]).conditions.map(\.rounds), [nil, 5])

        let proneID = try XCTUnwrap(table.combatant(orcs[0]).conditions.first?.id)
        try await table.dm.removeCondition(proneID, from: orcs[0], inCampaign: table.code)
        XCTAssertEqual(table.combatant(orcs[0]).conditions.map(\.condition.name), ["Poisoned"])
        let campaign = table.campaign
        XCTAssertEqual(campaign.combatState(of: "p1").events, [], "conditions never show on a character's log")
    }

    func testConditionsWearOffAsTheRoundsGoBy() async throws {
        let table = ConditionTable()
        let orcs = try await table.startFight()
        try await table.dm.addCondition(poisoned, rounds: 1, to: orcs[0], inCampaign: table.code)
        try await table.dm.addCondition(prone, rounds: 2, to: orcs[0], inCampaign: table.code)
        XCTAssertEqual(table.fight.round, 1)
        // Three turns (orc, Aria, orc) then round 2.
        for _ in 0..<3 { try await table.dm.nextTurn(inCampaign: table.code) }
        XCTAssertEqual(table.fight.round, 2)
        XCTAssertEqual(table.combatant(orcs[0]).conditions.map(\.condition.name), ["Prone"])
        XCTAssertEqual(table.combatant(orcs[0]).conditions.first?.roundsLeft(atRound: 2), 1)
        for _ in 0..<3 { try await table.dm.nextTurn(inCampaign: table.code) }
        XCTAssertEqual(table.combatant(orcs[0]).conditions, [])
    }

    func testANewFightStartsWithoutConditions() async throws {
        let table = ConditionTable()
        let orcs = try await table.startFight()
        try await table.dm.addCondition(prone, rounds: nil, to: orcs[0], inCampaign: table.code)
        let fight = table.fight
        try await table.dm.startFight(fight.start.encounterID, inFolder: fight.start.folderID, inCampaign: table.code)
        XCTAssertTrue(table.fight.combatants.allSatisfy { $0.conditions.isEmpty })
    }

    func testConditionRulesAreChecked() async throws {
        let table = ConditionTable()
        let orcs = try await table.startFight()
        await assertThrows(BattleError.invalidRounds) {
            try await table.dm.addCondition(self.prone, rounds: 0, to: orcs[0], inCampaign: table.code)
        }
        await assertThrows(BattleError.notInFight) {
            try await table.dm.addCondition(self.prone, rounds: nil, to: UUID(), inCampaign: table.code)
        }
        await assertThrows(BattleError.conditionNotFound) {
            try await table.dm.removeCondition(UUID(), from: orcs[0], inCampaign: table.code)
        }
        await table.player.refresh()
        await assertThrows(BattleError.onlyDungeonMaster) {
            try await table.player.addCondition(self.prone, rounds: nil, to: orcs[0], inCampaign: table.code)
        }
        await assertThrows(BattleError.onlyDungeonMaster) {
            try await table.player.saveCustomCondition(BattleCondition(id: "custom-x", name: "X"), inCampaign: table.code)
        }
        try await table.dm.endFight(inCampaign: table.code)
        await assertThrows(BattleError.noFight) {
            try await table.dm.addCondition(self.prone, rounds: nil, to: orcs[0], inCampaign: table.code)
        }
    }

    func testAPlayersForgedConditionIsIgnored() async throws {
        let table = ConditionTable()
        let orcs = try await table.startFight()
        var campaign = table.campaign
        let applied = AppliedCondition(condition: prone, startRound: 1, rounds: nil)
        campaign.apply(CombatEvent(playerID: "p1", kind: .creatureConditionAdded(fightID: table.fight.id, creatureID: orcs[0],
                                                                                 condition: applied), authorID: "p1"))
        campaign.apply(CombatEvent(playerID: "p1", kind: .customConditionSaved(BattleCondition(id: "custom-f", name: "Fake")),
                                   authorID: "p1"))
        XCTAssertEqual(campaign.activeFight?.combatant(id: orcs[0].uuidString)?.conditions, [])
        XCTAssertEqual(campaign.customConditions, [])
    }

    func testTheDMMakesTheirOwnConditions() async throws {
        let table = ConditionTable()
        let orcs = try await table.startFight()
        var webbed = BattleCondition.newCustom()
        webbed.name = "  Webbed "
        webbed.details = " Stuck in sticky webs. "
        webbed.effects = ConditionEffects(attackMode: .disadvantage, speedZero: true)
        webbed.defaultRounds = 3
        let saved = try await table.dm.saveCustomCondition(webbed, inCampaign: table.code)
        XCTAssertEqual(saved.name, "Webbed")
        XCTAssertEqual(saved.details, "Stuck in sticky webs.")
        XCTAssertEqual(table.campaign.customConditions, [saved])
        XCTAssertEqual(table.campaign.conditionChoices.count, 16)
        XCTAssertEqual(table.campaign.conditionChoices.last?.name, "Webbed")

        // It can be given to a creature like any other.
        try await table.dm.addCondition(saved, rounds: saved.defaultRounds, to: orcs[1], inCampaign: table.code)
        XCTAssertEqual(table.combatant(orcs[1]).conditions.first?.condition.name, "Webbed")
        XCTAssertTrue(table.combatant(orcs[1]).speedIsZero)

        // Changing it keeps one copy; the orc keeps the version it was given.
        var changed = saved
        changed.name = "Sticky webs"
        try await table.dm.saveCustomCondition(changed, inCampaign: table.code)
        XCTAssertEqual(table.campaign.customConditions.map(\.name), ["Sticky webs"])
        XCTAssertEqual(table.combatant(orcs[1]).conditions.first?.condition.name, "Webbed")

        // Names must be new, lengths and AC changes sensible.
        var clash = BattleCondition.newCustom()
        clash.name = "poisoned"
        await assertThrows(BattleError.conditionNameTaken) {
            try await table.dm.saveCustomCondition(clash, inCampaign: table.code)
        }
        clash.name = "Sticky Webs"
        await assertThrows(BattleError.conditionNameTaken) {
            try await table.dm.saveCustomCondition(clash, inCampaign: table.code)
        }
        clash.name = "  "
        await assertThrows(BattleError.emptyName) {
            try await table.dm.saveCustomCondition(clash, inCampaign: table.code)
        }
        clash.name = "Cursed"
        clash.defaultRounds = 601
        await assertThrows(BattleError.invalidRounds) {
            try await table.dm.saveCustomCondition(clash, inCampaign: table.code)
        }
        clash.defaultRounds = nil
        clash.effects.armorClassChange = -11
        await assertThrows(BattleError.invalidArmorClassChange) {
            try await table.dm.saveCustomCondition(clash, inCampaign: table.code)
        }
        await assertThrows(BattleError.conditionNameTaken) {
            try await table.dm.saveCustomCondition(BattleCondition(id: "prone", name: "Prone 2"), inCampaign: table.code)
        }

        // Deleting it leaves the orc's copy until the fight ends.
        try await table.dm.deleteCustomCondition(saved.id, inCampaign: table.code)
        XCTAssertEqual(table.campaign.customConditions, [])
        XCTAssertEqual(table.combatant(orcs[1]).conditions.count, 1)
        await assertThrows(BattleError.conditionNotFound) {
            try await table.dm.deleteCustomCondition(saved.id, inCampaign: table.code)
        }
    }

    func testEveryNewErrorHasAMessage() {
        for error in [BattleError.invalidRounds, .conditionNameTaken, .conditionNotFound, .invalidArmorClassChange] {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty, "\(error)")
        }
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
