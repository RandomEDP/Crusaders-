import XCTest
@testable import CrusadersKit

// Limited uses for creatures, mounts and NPCs with separate short-rest and long-rest give-backs, bonus actions,
// rests for what a player controls, and only the DM giving players' uses back (Spino, 2026-12-07).

private let shieldBash = CreatureFeature(name: "Shield Bash", description: "Knocks prone.", usesPerRest: 3, shortRestRegain: 1)
private let rally = CreatureFeature(name: "Rally", description: "Allies gain 5 temp HP.", usesPerRest: 2, shortRestRegain: 2)
private let lastStand = CreatureFeature(name: "Last Stand", description: "", usesPerRest: 1)

private let goblin = Creature(id: "goblin", name: "Goblin", size: .small, type: .humanoid, armorClass: 15,
                              hitPoints: 7, hitDice: "2d6", abilities: AbilityScores(str: 8, dex: 14, con: 10, int: 10, wis: 8, cha: 8),
                              challengeRating: 0.25, traits: [lastStand])

private var bram: Creature {
    var creature = Creature.newNPC(id: "custom-sir-bram")
    creature.name = "Sir Bram"
    creature.traits = [lastStand]
    creature.bonusActionList = [shieldBash]
    creature.reactions = [rally]
    return creature
}

private let warHorse = Creature(id: "custom-war-horse", name: "War Horse", size: .large, type: .beast, armorClass: 11,
                                hitPoints: 19, speed: "60 ft.", challengeRating: 0.5,
                                bonusActions: [CreatureFeature(name: "Gallop", description: "", usesPerRest: 2, shortRestRegain: 1)])
private let gallop = warHorse.bonusActionList[0]

// MARK: - Rules

final class LimitedUseRulesTests: XCTestCase {
    func testWhatEachRestGivesBack() {
        XCTAssertEqual(shieldBash.regain(on: .shortRest), 1)
        XCTAssertEqual(shieldBash.regain(on: .longRest), 3, "a long rest gives back all of them unless set lower")
        XCTAssertEqual(lastStand.regain(on: .shortRest), 0, "old features: nothing back on a short rest")
        XCTAssertEqual(CreatureFeature(name: "X", description: "", usesPerRest: 2, shortRestRegain: 9).regain(on: .shortRest), 2,
                       "never more than the limit")
        XCTAssertEqual(CreatureFeature(name: "X", description: "").regain(on: .longRest), 0, "no limit, nothing to give back")
    }

    func testTheStatBlockText() {
        XCTAssertEqual(lastStand.nameWithUses, "Last Stand (1/Long Rest)")
        XCTAssertEqual(rally.usesText, "(2/Short Rest)")
        XCTAssertEqual(shieldBash.usesText, "(3 uses: 1 back on a Short Rest, 3 on a Long Rest)")
        XCTAssertEqual(CreatureFeature(name: "X", description: "", usesPerRest: 3, longRestRegain: 2).usesText,
                       "(3 uses: 2 back on a Long Rest)")
        XCTAssertEqual(CreatureFeature(name: "X", description: "", usesPerRest: 1, longRestRegain: 0).usesText,
                       "(1 use, not regained on a rest)")
        XCTAssertEqual(shieldBash.usedUpText, "Used up until a short rest")
        XCTAssertEqual(lastStand.usedUpText, "Used up until a long rest")
    }

    func testWithUsesStoresItTheWayOlderVersionsRead() {
        let plain = CreatureFeature(name: "Bite", description: "")
        let limited = plain.withUses(3, shortRestRegain: 0, longRestRegain: 3)
        XCTAssertEqual(limited.usesPerRest, 3)
        XCTAssertNil(limited.shortRestRegain, "none on a short rest is stored as nil")
        XCTAssertNil(limited.longRestRegain, "all on a long rest is stored as nil")
        let mixed = plain.withUses(3, shortRestRegain: 1, longRestRegain: 2)
        XCTAssertEqual(mixed.shortRestRegain, 1)
        XCTAssertEqual(mixed.longRestRegain, 2)
        let off = mixed.withUses(nil)
        XCTAssertNil(off.usesPerRest)
        XCTAssertNil(off.shortRestRegain)
        XCTAssertNil(off.longRestRegain)
        XCTAssertNil(plain.withUses(0).usesPerRest)
    }

    func testOldSavesStillReadAndNewOnesRoundTrip() throws {
        // A mount feature saved by the version before: uses per long rest only.
        let old = try JSONDecoder().decode(CreatureFeature.self,
                                           from: Data(#"{"name":"Charge","description":"","usesPerLongRest":3}"#.utf8))
        XCTAssertEqual(old.limitedUses, 3)
        XCTAssertEqual(old.usesText, "(3/Long Rest)")
        let data = try JSONEncoder().encode(shieldBash)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"usesPerLongRest\":3"), "still saved under the old key: \(json)")
        XCTAssertEqual(try JSONDecoder().decode(CreatureFeature.self, from: data), shieldBash)
        // Creatures without bonus actions read as they were, and ones with them round-trip.
        XCTAssertEqual(try JSONDecoder().decode(Creature.self, from: JSONEncoder().encode(bram)), bram)
        var none = goblin
        none.bonusActionList = []
        XCTAssertNil(none.bonusActions)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(none), as: UTF8.self).contains("bonusActions"))
    }

    func testUsesCountDownAndEachRestGivesBackItsShare() {
        var uses = FeatureUses()
        for _ in 0..<3 { uses.spend("Shield Bash") }
        uses.spend("rally", count: 2)
        uses.spend("Last Stand")
        XCTAssertEqual(uses.usesLeft(of: shieldBash), 0)
        XCTAssertFalse(uses.canUse(shieldBash))
        uses.rest(.shortRest)
        XCTAssertEqual(uses.usesLeft(of: shieldBash), 1, "1 back on a short rest")
        XCTAssertEqual(uses.usesLeft(of: rally), 2, "all back on a short rest")
        XCTAssertEqual(uses.usesLeft(of: lastStand), 0, "nothing back on a short rest")
        uses.rest(.shortRest)
        XCTAssertEqual(uses.usesLeft(of: shieldBash), 2)
        uses.rest(.longRest)
        XCTAssertEqual(uses.usesLeft(of: shieldBash), 3)
        XCTAssertEqual(uses.usesLeft(of: lastStand), 1)
        XCTAssertEqual(uses.usesLeftText(of: shieldBash), "3 of 3 left")
        // Giving back never goes above the limit; spending never below none.
        uses.spend("Shield Bash", count: -5)
        XCTAssertEqual(uses.usesLeft(of: shieldBash), 3)
        uses.spend("Shield Bash", count: 9)
        XCTAssertEqual(uses.usesLeft(of: shieldBash), 0)
        XCTAssertNil(uses.usesLeft(of: CreatureFeature(name: "Club", description: "")))
    }

    func testARestBeforeAnythingIsSpentChangesNothing() {
        var uses = FeatureUses()
        uses.rest(.longRest)
        XCTAssertEqual(uses, .none)
    }

    func testBonusActionsAreInTheStatBlockAndThePicker() throws {
        XCTAssertEqual(bram.allFeatures.map(\.name), ["Last Stand", "Shortsword", "Shield Bash", "Rally"])
        XCTAssertEqual(bram.limitedFeatures.map(\.name), ["Last Stand", "Shield Bash", "Rally"])
        XCTAssertEqual(bram.feature(named: "shield bash"), shieldBash)
        XCTAssertEqual(CreatureFeatureKind.bonusAction.noun, "bonus action")
        XCTAssertEqual(CreatureFeatureKind.bonusAction.features(of: bram), [shieldBash])
        // Picking one from the List keeps its uses, but not action-button numbers.
        var withNumbers = shieldBash
        withNumbers.roll = .starter(.attack)
        let picked = SavedFeatures.adding(withNumbers, as: .bonusAction, to: goblin)
        XCTAssertEqual(picked.bonusActionList, [shieldBash])
        XCTAssertTrue(SavedFeatures.creature(picked, has: shieldBash, as: .bonusAction))
        let catalog = CreatureCatalog(baseCreatures: [goblin], entries: [bram])
        XCTAssertEqual(catalog.savedFeatures(.bonusAction).map(\.name), ["Shield Bash"])
    }

    func testTheFormKeepsBonusActionsAndRestNumbers() throws {
        var creature = bram
        creature.bonusActionList.append(CreatureFeature(name: "  ", description: ""))
        creature.reactions[0].shortRestRegain = 7
        let saved = try CreatureValidator.validated(creature)
        XCTAssertEqual(saved.bonusActionList, [shieldBash], "blank rows are dropped")
        XCTAssertEqual(saved.reactions[0].shortRestRegain, 2, "clamped to the limit")
        XCTAssertEqual(saved.reactions[0].regain(on: .shortRest), 2)
        creature.bonusActionList = [CreatureFeature(name: "Dash", description: "", usesPerRest: 25)]
        XCTAssertThrowsError(try CreatureValidator.validated(creature)) { error in
            XCTAssertEqual(error as? CreatureValidationError, .usesOutOfRange(feature: "Dash"))
        }
    }

    func testEveryNewErrorHasAMessage() {
        let errors: [LocalizedError] = [CreatureUseError.onlyDungeonMaster, CreatureUseError.notInFight,
                                        CreatureUseError.noUseLimit, CreatureUseError.noUsesLeft(name: "Rally")]
        for error in errors {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty, "\(error)")
        }
    }
}

// MARK: - In a campaign

/// A DM and two players sharing one directory.
@MainActor
private struct UseTable {
    let dm: CampaignManager
    let player1: CampaignManager
    let player2: CampaignManager
    let code = "747474"

    init() {
        let directory = InMemoryCampaignDirectory()
        dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                             makeCode: { "747474" }, newMemberID: { "dm" })
        player1 = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        player2 = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p2" })
    }

    func setUp() async throws {
        try await dm.create(name: "Keep", yourName: "Dana")
        try await player1.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        try await player2.join(code: code, yourName: "Lee", character: PlayerCharacter(name: "Bram", race: "", characterClass: ""))
        await refreshAll()
    }

    func refreshAll() async {
        await dm.refresh()
        await player1.refresh()
        await player2.refresh()
    }

    var campaign: Campaign { dm.campaign(code: code)! }

    /// A goblin against the party, with Sir Bram on the players' side.
    func startFight(folder folderName: String = "Session 1") async throws -> (goblin: BattleCreature, bram: BattleCreature) {
        let folder = try await dm.createBattleFolder(named: folderName, inCampaign: code)
        let encounter = try await dm.addEncounter(named: "Gate", toFolder: folder.id, inCampaign: code)
        try await dm.addCreature(goblin, toEncounter: encounter, inFolder: folder.id, inCampaign: code)
        try await dm.addCreature(bram, asAlly: true, toEncounter: encounter, inFolder: folder.id, inCampaign: code)
        try await dm.startFight(encounter, inFolder: folder.id, inCampaign: code, roller: .sequence([10, 15]))
        let creatures = try XCTUnwrap(campaign.activeFight?.start.creatures)
        return (try XCTUnwrap(creatures.first { !$0.isAlly }), try XCTUnwrap(creatures.first { $0.isAlly }))
    }
}

@MainActor
final class CreatureUseCampaignTests: XCTestCase {
    func testTheDMSpendsAndGivesBackACreaturesUses() async throws {
        let table = UseTable()
        try await table.setUp()
        let (goblinInFight, _) = try await table.startFight()
        try await table.dm.useCreatureFeature(lastStand, of: goblinInFight, isNPC: false, inCampaign: table.code)
        XCTAssertEqual(table.campaign.uses(of: goblinInFight, isNPC: false).usesLeft(of: lastStand), 0)
        XCTAssertEqual(table.campaign.combatEvents.last?.note, "Goblin used Last Stand (0 of 1 left)")
        await assertThrows(CreatureUseError.noUsesLeft(name: "Last Stand")) {
            try await table.dm.useCreatureFeature(lastStand, of: goblinInFight, isNPC: false, inCampaign: table.code)
        }
        await assertThrows(CreatureUseError.noUseLimit) {
            try await table.dm.useCreatureFeature(CreatureFeature(name: "Scimitar", description: ""), of: goblinInFight,
                                                  isNPC: false, inCampaign: table.code)
        }
        try await table.dm.giveBackCreatureUse(lastStand, of: goblinInFight, isNPC: false, inCampaign: table.code)
        XCTAssertEqual(table.campaign.uses(of: goblinInFight, isNPC: false).usesLeft(of: lastStand), 1)
        XCTAssertTrue(table.campaign.combatState(of: "").events.isEmpty, "uses stay off the characters' logs")
    }

    func testAnNPCsUsesLastAcrossFightsUntilARest() async throws {
        let table = UseTable()
        try await table.setUp()
        let (_, bramInFight) = try await table.startFight()
        try await table.dm.useCreatureFeature(shieldBash, of: bramInFight, isNPC: true, inCampaign: table.code)
        try await table.dm.useCreatureFeature(shieldBash, of: bramInFight, isNPC: true, inCampaign: table.code)
        try await table.dm.endFight(inCampaign: table.code)

        // A new fight with a new copy of Sir Bram: still 1 left.
        let (_, bramAgain) = try await table.startFight(folder: "Session 2")
        XCTAssertNotEqual(bramAgain.id, bramInFight.id)
        XCTAssertEqual(table.campaign.uses(of: bramAgain, isNPC: true).usesLeft(of: shieldBash), 1)

        // The DM's short rest gives 1 back, the long rest the rest.
        try await table.dm.restCreatures(.shortRest, inCampaign: table.code)
        XCTAssertEqual(table.campaign.uses(of: bramAgain, isNPC: true).usesLeft(of: shieldBash), 2)
        try await table.dm.restCreatures(.longRest, inCampaign: table.code)
        XCTAssertEqual(table.campaign.uses(of: bramAgain, isNPC: true).usesLeft(of: shieldBash), 3)
    }

    func testAPlayerRunningAnAllySpendsAndRestsItButNeverGivesUsesBack() async throws {
        let table = UseTable()
        try await table.setUp()
        let (goblinInFight, bramInFight) = try await table.startFight()
        await table.player1.refresh()
        await assertThrows(CreatureUseError.onlyDungeonMaster) {
            try await table.player1.useCreatureFeature(shieldBash, of: bramInFight, isNPC: true, inCampaign: table.code)
        }
        try await table.dm.giveAllyControl(bramInFight.id, to: "p1", inCampaign: table.code)
        await table.refreshAll()
        XCTAssertEqual(Set(table.player1.campaign(code: table.code)!.restableHolders(for: "p1")),
                       [bramInFight.id.uuidString, "npc:custom-sir-bram"])

        for _ in 0..<3 {
            try await table.player1.useCreatureFeature(shieldBash, of: bramInFight, isNPC: true, inCampaign: table.code)
        }
        await table.dm.refresh()
        XCTAssertEqual(table.campaign.uses(of: bramInFight, isNPC: true).usesLeft(of: shieldBash), 0)
        await assertThrows(CreatureUseError.onlyDungeonMaster) {
            try await table.player1.giveBackCreatureUse(shieldBash, of: bramInFight, isNPC: true, inCampaign: table.code)
        }
        await assertThrows(CreatureUseError.onlyDungeonMaster) {
            try await table.player1.useCreatureFeature(lastStand, of: goblinInFight, isNPC: false, inCampaign: table.code)
        }
        await table.player2.refresh()
        await assertThrows(CreatureUseError.onlyDungeonMaster) {
            try await table.player2.restCreatures(.longRest, holderID: "npc:custom-sir-bram", inCampaign: table.code)
        }

        // The player rests Sir Bram from his drop-down: a short rest gives 1 back.
        try await table.player1.restCreatures(.shortRest, holderID: "npc:custom-sir-bram", name: "Sir Bram",
                                              inCampaign: table.code)
        await table.dm.refresh()
        XCTAssertEqual(table.campaign.uses(of: bramInFight, isNPC: true).usesLeft(of: shieldBash), 1)
        XCTAssertEqual(table.campaign.combatEvents.last?.note, "Short rest for Sir Bram")

        // Their own long rest rests him too.
        try await table.player1.restOwnCharacter(inCampaign: table.code)
        await table.dm.refresh()
        XCTAssertEqual(table.campaign.uses(of: bramInFight, isNPC: true).usesLeft(of: shieldBash), 3)
    }

    func testForgedUseEventsAreIgnored() async throws {
        let table = UseTable()
        try await table.setUp()
        let (goblinInFight, bramInFight) = try await table.startFight()
        var campaign = table.campaign
        let goblinHolder = goblinInFight.usesHolderID(isNPC: false)
        // A player spending a creature's use they don't run, giving uses back, or writing as someone else.
        campaign.apply(CombatEvent(playerID: "p1", kind: .creatureFeatureUsed(holderID: goblinHolder, featureName: "Last Stand",
                                                                              count: 1), authorID: "p1"))
        campaign.apply(CombatEvent(playerID: "p2", kind: .creatureFeatureUsed(holderID: goblinHolder, featureName: "Last Stand",
                                                                              count: 1), authorID: "p1"))
        XCTAssertEqual(campaign.uses(of: goblinInFight, isNPC: false).usesLeft(of: lastStand), 1)
        campaign.apply(CombatEvent(playerID: "", kind: .creatureFeatureUsed(holderID: goblinHolder, featureName: "Last Stand",
                                                                            count: 1), authorID: "dm"))
        campaign.apply(CombatEvent(playerID: "p1", kind: .creaturesRested(rest: .longRest, holderID: nil), authorID: "p1"))
        XCTAssertEqual(campaign.uses(of: goblinInFight, isNPC: false).usesLeft(of: lastStand), 0,
                       "a player's rest only rests what they run")
        let bramHolder = bramInFight.usesHolderID(isNPC: true)
        campaign.apply(CombatEvent(playerID: "", kind: .creatureFeatureUsed(holderID: bramHolder, featureName: "Rally",
                                                                            count: 2), authorID: "dm"))
        campaign.apply(CombatEvent(playerID: "p1", kind: .creatureFeatureUsed(holderID: bramHolder, featureName: "Rally",
                                                                              count: -2), authorID: "p1"))
        XCTAssertEqual(campaign.uses(of: bramInFight, isNPC: true).usesLeft(of: rally), 0)
    }

    func testMountsUseTheSameRestsAndTheControllerCanRestThem() async throws {
        let table = UseTable()
        try await table.setUp()
        let mount = try await table.dm.giveMount(warHorse, named: "Thunder", controlledBy: "p1", inCampaign: table.code)
        await table.refreshAll()
        try await table.player1.useMountFeature(gallop, of: mount.id, inCampaign: table.code)
        try await table.player1.useMountFeature(gallop, of: mount.id, inCampaign: table.code)
        try await table.dm.changeMountHitPoints(mount.id, by: -5, inCampaign: table.code)
        await table.refreshAll()
        XCTAssertEqual(table.campaign.mount(id: mount.id)?.usesLeft(of: gallop), 0)

        // Another player can't rest it; its controller can, and a short rest gives 1 back without healing.
        await assertThrows(CreatureUseError.onlyDungeonMaster) {
            try await table.player2.restCreatures(.shortRest, holderID: mount.id.uuidString, inCampaign: table.code)
        }
        try await table.player1.restCreatures(.shortRest, holderID: mount.id.uuidString, name: "Thunder", inCampaign: table.code)
        await table.dm.refresh()
        XCTAssertEqual(table.campaign.mount(id: mount.id)?.usesLeft(of: gallop), 1)
        XCTAssertEqual(table.campaign.mount(id: mount.id)?.hitPoints, 14)

        // The DM's long rest for every creature heals it and gives everything back.
        try await table.dm.restCreatures(.longRest, inCampaign: table.code)
        XCTAssertEqual(table.campaign.mount(id: mount.id)?.usesLeft(of: gallop), 2)
        XCTAssertEqual(table.campaign.mount(id: mount.id)?.hitPoints, 19)
    }
}

// MARK: - Players' own uses

@MainActor
final class PlayerUseGiveBackTests: XCTestCase {
    func testTheReportListsAbilitiesAndSpellSlots() {
        var hero = PlayerCharacter(name: "Aria", race: "", characterClass: "")
        let rage = CharacterResource(name: "Rage", uses: 3, used: 2)
        hero.resources = [rage, CharacterResource(name: " ", uses: 1)]
        hero.spellSlotsUsed = [1, 0, 0, 0, 0, 0, 0, 0, 0]
        let report = PlayerUsesReport(character: hero, spellSlotMaximums: [2, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(report.resources, [.init(id: rage.id, name: "Rage", left: 1, uses: 3)])
        XCTAssertEqual(report.spellSlots, [.init(level: 1, left: 1, maximum: 2)])
        XCTAssertFalse(report.isEmpty)
        XCTAssertTrue(PlayerUsesReport().isEmpty)

        hero.apply(.resource(report.resources[0]))
        hero.apply(.spellSlot(level: 1))
        XCTAssertEqual(hero.resources[0].remaining, 2)
        XCTAssertEqual(hero.spellSlotsUsed(atLevel: 1), 0)
        XCTAssertEqual(UseGiveBack.spellSlot(level: 3).name, "3rd-level spell slot")
    }

    func testOnlyTheDMGivesAPlayersUsesBackAndThePhoneAppliesIt() async throws {
        let table = UseTable()
        try await table.setUp()
        let rage = PlayerUsesReport.Resource(id: UUID(), name: "Rage", left: 0, uses: 2)
        let report = PlayerUsesReport(resources: [rage])
        try await table.player1.reportUses(report, inCampaign: table.code)
        let again = try await table.player1.reportUses(report, inCampaign: table.code)
        XCTAssertNil(again, "the same report isn't sent twice")
        await table.dm.refresh()
        XCTAssertEqual(table.campaign.usesReport(of: "p1"), report)
        XCTAssertNil(table.campaign.usesReport(of: "p2"))
        XCTAssertTrue(table.campaign.combatState(of: "p1").events.isEmpty, "reports stay off the character's log")

        await assertThrows(CombatError.onlyDungeonMaster) {
            try await table.player1.giveBackUse(.resource(rage), to: "p1", inCampaign: table.code)
        }
        try await table.dm.giveBackUse(.resource(rage), to: "p1", inCampaign: table.code)
        XCTAssertEqual(table.campaign.combatEvents.last?.note, "Gave Aria back one Rage")
        let events = table.campaign.characterEvents(for: "p1")
        XCTAssertEqual(events.count, 1)
        guard case .useGivenBack(let giveBack) = events.first?.kind else { return XCTFail("no give-back") }
        XCTAssertEqual(giveBack.resourceID, rage.id)

        // A player writing their own give-back is ignored.
        var campaign = table.campaign
        campaign.apply(CombatEvent(playerID: "p1", kind: .useGivenBack(.spellSlot(level: 1)), authorID: "p1"))
        XCTAssertEqual(campaign.characterEvents(for: "p1").count, 1)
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
