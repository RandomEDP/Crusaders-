import XCTest
@testable import CrusadersKit

// Uses per long rest for mount actions, and venom and bleed that the app applies on a hit (Spino, 2026-12-05).

private let charge = CreatureFeature(name: "Charge", description: "It charges.", usesPerLongRest: 3)
private let warHorse = Creature(id: "custom-war-horse", name: "War Horse", size: .large, type: .beast, armorClass: 11,
                                hitPoints: 19, speed: "60 ft.",
                                abilities: AbilityScores(str: 18, dex: 12, con: 13, int: 2, wis: 12, cha: 7),
                                challengeRating: 0.5,
                                traits: [CreatureFeature(name: "Trampling Charge", description: "Knocks prone.", usesPerLongRest: 2)],
                                actions: [CreatureFeature(name: "Hooves", description: "")
                                            .withRoll(.starter(.attack)),
                                          charge])
private let orc = Creature(id: "orc", name: "Orc", size: .medium, type: .humanoid, armorClass: 13, hitPoints: 15,
                           hitDice: "2d8 + 6", abilities: AbilityScores(str: 16, dex: 12, con: 16, int: 7, wis: 11, cha: 10),
                           conditionImmunities: "poisoned")
private let venom = HitEffect(kind: .venom, saveDC: 11, saveAbility: .con, damage: "2d8", damageType: "poison",
                              halfOnSave: true, poisonedRounds: 10)
private let bleed = HitEffect(kind: .bleed, saveDC: nil, damage: "1d4", damageType: "slashing", halfOnSave: false,
                              poisonedRounds: 0, turns: 2, endsOnHealing: true)

// MARK: - Rules

final class MountUseRulesTests: XCTestCase {
    func testUsesShowInTheName() {
        XCTAssertEqual(charge.limitedUses, 3)
        XCTAssertEqual(charge.usesText, "(3/Long Rest)")
        XCTAssertEqual(charge.nameWithUses, "Charge (3/Long Rest)")
        XCTAssertEqual(CreatureFeature(name: "Bite", description: "").nameWithUses, "Bite")
        XCTAssertNil(CreatureFeature(name: "Bite", description: "", usesPerLongRest: 0).limitedUses, "0 is no limit")
        // A name that already says how often it works is left alone.
        XCTAssertEqual(CreatureFeature(name: "Roar (1/Day)", description: "", usesPerLongRest: 1).nameWithUses, "Roar (1/Day)")
    }

    func testTheCreatureFormKeepsUses() throws {
        var creature = warHorse
        creature.actions[1].usesPerLongRest = 0
        var saved = try CreatureValidator.validated(creature)
        XCTAssertEqual(saved.traits[0].usesPerLongRest, 2)
        XCTAssertNil(saved.actions[1].usesPerLongRest, "0 means no limit")
        XCTAssertEqual(saved.limitedFeatures.map(\.name), ["Trampling Charge"])

        creature.actions[1].usesPerLongRest = 21
        XCTAssertThrowsError(try CreatureValidator.validated(creature)) { error in
            XCTAssertEqual(error as? CreatureValidationError, .usesOutOfRange(feature: "Charge"))
        }
        saved = try CreatureValidator.validated(warHorse)
        XCTAssertEqual(saved.feature(named: " charge ")?.usesPerLongRest, 3)
        XCTAssertNil(saved.feature(named: "Gallop"))
    }

    func testUsesAreSavedAndOldCreaturesStillLoad() throws {
        let data = try JSONEncoder().encode(warHorse)
        XCTAssertEqual(try JSONDecoder().decode(Creature.self, from: data), warHorse)
        let old = try JSONDecoder().decode(CreatureFeature.self, from: Data(#"{"name":"Bite","description":"Ow."}"#.utf8))
        XCTAssertNil(old.usesPerLongRest)
    }

    func testUsesLeftCountDown() {
        var state = MountState(mount: Mount(warHorse))
        XCTAssertEqual(state.usesLeft(of: charge), 3)
        XCTAssertEqual(state.usesLeftText(of: charge), "3 of 3 left")
        state.usesSpent["charge"] = 3
        XCTAssertEqual(state.usesLeft(of: charge), 0)
        XCTAssertFalse(state.canUse(charge))
        state.usesSpent["charge"] = 9
        XCTAssertEqual(state.usesLeft(of: charge), 0, "never below 0")
        XCTAssertNil(state.usesLeft(of: CreatureFeature(name: "Hooves", description: "")))
        XCTAssertTrue(state.canUse(CreatureFeature(name: "Hooves", description: "")))
    }

    func testEveryNewErrorHasAMessage() {
        let errors: [LocalizedError] = [MountError.noUseLimit, MountError.noUsesLeft(name: "Charge"),
                                        CreatureValidationError.usesOutOfRange(feature: "Charge"),
                                        CreatureValidationError.emptyHitEffect(action: "Bite"),
                                        HitEffectError.notInFight, HitEffectError.nothingToApply]
        for error in errors {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty, "\(error)")
        }
    }
}

final class HitEffectRulesTests: XCTestCase {
    func testVenomAndBleedSayWhatTheyDo() {
        XCTAssertEqual(venom.summary,
                       "Venom: DC 11 Constitution save or take 9 (2d8) poison damage and be poisoned for 10 rounds; half damage on a success.")
        var noSave = venom
        noSave.saveDC = nil
        noSave.poisonedRounds = 0
        XCTAssertEqual(noSave.summary, "Venom: it must take 9 (2d8) poison damage.")
        XCTAssertEqual(bleed.summary,
                       "Bleed: it must bleed 2 (1d4) slashing damage at the start of each of its turns for 2 turns or until healed.")
        var untilHealed = HitEffect.starter(.bleed)
        XCTAssertEqual(untilHealed.summary,
                       "Bleed: DC 12 Constitution save or bleed 2 (1d4) damage at the start of each of its turns until it's stopped or healed.")
        untilHealed.endsOnHealing = false
        XCTAssertTrue(untilHealed.summary.hasSuffix("until it's stopped."))
    }

    func testAnEffectNeedsSomethingToDo() {
        XCTAssertTrue(venom.isUsable)
        var poisonOnly = venom
        poisonOnly.damage = ""
        XCTAssertTrue(poisonOnly.isUsable, "Poisoned alone is enough")
        poisonOnly.poisonedRounds = 0
        XCTAssertFalse(poisonOnly.isUsable)
        var dry = bleed
        dry.damage = " "
        XCTAssertFalse(dry.isUsable)
        dry.damage = "lots"
        XCTAssertFalse(dry.damageIsReadable)
    }

    func testAttacksCarryTheirEffect() throws {
        var roll = CreatureActionRoll.starter(.attack)
        roll.hitEffect = venom
        let bite = CreatureFeature(name: "Bite", description: "").withRoll(roll)
        XCTAssertEqual(bite.hitEffect, venom)
        var spider = orc
        spider.actions = [bite]
        XCTAssertEqual(spider.hitEffects.map(\.name), ["Bite"])
        let option = try XCTUnwrap(spider.attackOptions.first)
        XCTAssertEqual(option.effect, venom.summary, "the roll's text says what a hit does")

        // Only attacks take hold on a hit: the form drops it from a save, and the button ignores it.
        var save = roll
        save.kind = .savingThrow
        let breath = CreatureFeature(name: "Breath", description: "").withRoll(save)
        XCTAssertNil(breath.hitEffect)
        spider.actions = [breath]
        XCTAssertNil(try CreatureValidator.validated(spider).actions[0].roll?.hitEffect)
    }

    func testTheFormChecksTheEffect() {
        var roll = CreatureActionRoll.starter(.attack)
        roll.hitEffect = bleed
        roll.hitEffect?.damage = "lots"
        var creature = orc
        creature.actions = [CreatureFeature(name: "Claw", description: "").withRoll(roll)]
        XCTAssertThrowsError(try CreatureValidator.validated(creature)) { error in
            XCTAssertEqual(error as? CreatureValidationError, .unreadableDamage(action: "Claw"))
        }
        creature.actions[0].roll?.hitEffect?.damage = ""
        XCTAssertThrowsError(try CreatureValidator.validated(creature)) { error in
            XCTAssertEqual(error as? CreatureValidationError, .emptyHitEffect(action: "Claw"))
        }
        creature.actions[0].roll?.hitEffect?.damage = "1d4"
        creature.actions[0].roll?.hitEffect?.turns = 0
        XCTAssertThrowsError(try CreatureValidator.validated(creature)) { error in
            XCTAssertEqual(error as? CreatureValidationError, .actionNumbersOutOfRange(action: "Claw"))
        }
    }

    func testEffectsAreSavedAndOlderOnesLoad() throws {
        var roll = CreatureActionRoll.starter(.attack)
        roll.hitEffect = bleed
        let data = try JSONEncoder().encode(roll)
        XCTAssertEqual(try JSONDecoder().decode(CreatureActionRoll.self, from: data), roll)
        // Attacks saved before effects existed have none; effects saved by a later version with fewer fields load.
        let old = try JSONDecoder().decode(CreatureActionRoll.self, from: Data(#"{"kind":"attack","damage":"1d6"}"#.utf8))
        XCTAssertNil(old.hitEffect)
        let sparse = try JSONDecoder().decode(HitEffect.self, from: Data(#"{"kind":"bleed","damage":"1d4","glows":true}"#.utf8))
        XCTAssertEqual(sparse.kind, .bleed)
        XCTAssertNil(sparse.saveDC)
        XCTAssertNil(sparse.turns)
        XCTAssertTrue(sparse.endsOnHealing)
    }

    func testOngoingDamageLabel() {
        XCTAssertEqual(OngoingDamage(name: "Bleeding (Wolf: Bite)", damage: "1d4", turnsLeft: 2).label,
                       "Bleeding (Wolf: Bite) · 1d4 · 2 turns left")
        XCTAssertEqual(OngoingDamage(name: "Bleeding", damage: "1d4", turnsLeft: 1).label, "Bleeding · 1d4 · 1 turn left")
        XCTAssertEqual(OngoingDamage(name: "Bleeding", damage: "1d4").label, "Bleeding · 1d4 · until healed")
        XCTAssertEqual(OngoingDamage(name: "Bleeding", damage: "1d4", endsOnHealing: false).label, "Bleeding · 1d4 · until stopped")
    }

    func testNewEventsSurviveSavingAndLoading() throws {
        let events = [
            CombatEvent(playerID: "", kind: .mountFeatureUsed(mountID: UUID(), featureName: "Charge", count: 1), authorID: "dm"),
            CombatEvent(playerID: "", kind: .ongoingDamageSaved(fightID: UUID(), targetID: "p1",
                                                                damage: OngoingDamage(name: "Bleeding", damage: "1d4")),
                        authorID: "dm"),
            CombatEvent(playerID: "", kind: .ongoingDamageEnded(fightID: UUID(), targetID: "p1", damageID: UUID()), authorID: "dm")
        ]
        let data = try JSONEncoder().encode(events)
        XCTAssertEqual(try JSONDecoder().decode([CombatEvent].self, from: data), events)
    }
}

// MARK: - In a campaign

/// A DM and two players sharing one directory.
@MainActor
private struct EffectTable {
    let dm: CampaignManager
    let player1: CampaignManager
    let player2: CampaignManager
    let code = "737373"

    init() {
        let directory = InMemoryCampaignDirectory()
        dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                             makeCode: { "737373" }, newMemberID: { "dm" })
        player1 = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        player2 = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p2" })
    }

    func setUp() async throws {
        try await dm.create(name: "Road", yourName: "Dana")
        try await player1.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        try await player2.join(code: code, yourName: "Lee", character: PlayerCharacter(name: "Bram", race: "", characterClass: ""))
        await refreshAll()
    }

    func refreshAll() async {
        await dm.refresh()
        await player1.refresh()
        await player2.refresh()
    }

    /// A fight against two orcs. Orc 1 rolls 16, Aria 10, Bram 8, Orc 2 rolls 6.
    func startFight() async throws -> [UUID] {
        let folder = try await dm.createBattleFolder(named: "Session 1", inCampaign: code)
        let encounter = try await dm.addEncounter(named: "Gate", toFolder: folder.id, inCampaign: code)
        try await dm.addCreature(orc, count: 2, toEncounter: encounter, inFolder: folder.id, inCampaign: code)
        try await dm.startFight(encounter, inFolder: folder.id, inCampaign: code, roller: .sequence([15, 5]))
        try await dm.setInitiative(10, for: "p1", inCampaign: code)
        try await dm.setInitiative(8, for: "p2", inCampaign: code)
        return fight.ranked.compactMap(\.creature?.id)
    }

    var campaign: Campaign { dm.campaign(code: code)! }
    var fight: Fight { campaign.activeFight! }
    func combatant(_ id: String) -> Combatant { fight.combatant(id: id)! }
    func hitPoints(of playerID: String) -> Int { campaign.combatState(of: playerID).health(maxHitPoints: 30).current }
}

@MainActor
final class CampaignMountUseTests: XCTestCase {
    func testTheControllerSpendsUsesAndALongRestGivesThemBack() async throws {
        let table = EffectTable()
        try await table.setUp()
        let mount = try await table.dm.giveMount(warHorse, named: "Thunder", controlledBy: "p1", inCampaign: table.code)
        await table.refreshAll()

        for _ in 0..<3 { try await table.player1.useMountFeature(charge, of: mount.id, inCampaign: table.code) }
        await table.refreshAll()
        let state = try XCTUnwrap(table.campaign.mount(id: mount.id))
        XCTAssertEqual(state.usesLeft(of: charge), 0)
        XCTAssertEqual(table.campaign.combatEvents.last?.note, "Thunder used Charge (0 of 3 left)")
        await assertThrows(MountError.noUsesLeft(name: "Charge")) {
            try await table.player1.useMountFeature(charge, of: mount.id, inCampaign: table.code)
        }

        // The DM gives one back after a mistake.
        try await table.dm.giveBackMountUse(charge, of: mount.id, inCampaign: table.code)
        XCTAssertEqual(table.campaign.mount(id: mount.id)?.usesLeft(of: charge), 1)

        // The controller's long rest gives them all back, along with its hit points.
        try await table.player1.restOwnCharacter(inCampaign: table.code)
        await table.refreshAll()
        XCTAssertEqual(table.campaign.mount(id: mount.id)?.usesLeft(of: charge), 3)
    }

    func testOnlyTheDMAndTheControllerSpendUses() async throws {
        let table = EffectTable()
        try await table.setUp()
        let mount = try await table.dm.giveMount(warHorse, named: "Thunder", controlledBy: "p1", inCampaign: table.code)
        await table.refreshAll()
        await assertThrows(MountError.notYourMount) {
            try await table.player2.useMountFeature(charge, of: mount.id, inCampaign: table.code)
        }
        await assertThrows(MountError.noUseLimit) {
            try await table.player1.useMountFeature(CreatureFeature(name: "Hooves", description: ""), of: mount.id,
                                                    inCampaign: table.code)
        }
        await assertThrows(MountError.onlyDungeonMaster) {
            try await table.player1.giveBackMountUse(charge, of: mount.id, inCampaign: table.code)
        }
        try await table.dm.useMountFeature(charge, of: mount.id, inCampaign: table.code)
        XCTAssertEqual(table.campaign.mount(id: mount.id)?.usesLeft(of: charge), 2)

        // Someone else's long rest doesn't rest a mount another player controls.
        try await table.player2.restOwnCharacter(inCampaign: table.code)
        await table.dm.refresh()
        XCTAssertEqual(table.campaign.mount(id: mount.id)?.usesLeft(of: charge), 2)
    }

    func testForgedUsesAreIgnored() {
        var campaign = Campaign(name: "T", joinCode: "111111", dungeonMaster: CampaignMember(id: "dm", name: "D"),
                                players: [CampaignMember(id: "p1", name: "S"), CampaignMember(id: "p2", name: "L")])
        let mount = Mount(warHorse, controllerID: "p1")
        campaign.apply(CombatEvent(playerID: "", kind: .mountSaved(mount), authorID: "dm"))
        // Another player spending, a player giving uses back, and a player writing as someone else are all ignored.
        campaign.apply(CombatEvent(playerID: "p2", kind: .mountFeatureUsed(mountID: mount.id, featureName: "Charge", count: 1),
                                   authorID: "p2"))
        campaign.apply(CombatEvent(playerID: "p1", kind: .mountFeatureUsed(mountID: mount.id, featureName: "Charge", count: -1),
                                   authorID: "p1"))
        campaign.apply(CombatEvent(playerID: "p1", kind: .mountFeatureUsed(mountID: mount.id, featureName: "Charge", count: 1),
                                   authorID: "p2"))
        XCTAssertEqual(campaign.mounts.first?.usesLeft(of: charge), 3)
        campaign.apply(CombatEvent(playerID: "p1", kind: .mountFeatureUsed(mountID: mount.id, featureName: "charge", count: 1),
                                   authorID: "p1"))
        XCTAssertEqual(campaign.mounts.first?.usesLeft(of: charge), 2, "names match ignoring case")
        XCTAssertEqual(campaign.combatState(of: "p1").events, [], "mount uses stay off the character's log")
    }
}

@MainActor
final class CampaignHitEffectTests: XCTestCase {
    func testVenomPoisonsAndHurtsAPlayer() async throws {
        let table = EffectTable()
        try await table.setUp()
        _ = try await table.startFight()
        let result = try await table.dm.applyHitEffect(venom, source: "Orc 1: Bite", to: "p1", savePassed: false,
                                                       inCampaign: table.code, roller: .sequence([3, 4]))
        XCTAssertEqual(result.message, "Aria took 7 poison damage (2d8: [3, 4]) and is poisoned for 10 rounds.")
        XCTAssertEqual(table.hitPoints(of: "p1"), 23)
        let poisoned = try XCTUnwrap(table.campaign.combatState(of: "p1").activeEffects.first)
        XCTAssertEqual(poisoned.name, "Poisoned (Orc 1: Bite)")
        XCTAssertEqual(poisoned.durationRounds, 10)
        XCTAssertEqual(poisoned.summary, ["Disadvantage on attack rolls and ability checks"])

        // Bram makes the save: half damage, rounded down, and no Poisoned.
        let saved = try await table.dm.applyHitEffect(venom, source: "Orc 1: Bite", to: "p2", savePassed: true,
                                                      inCampaign: table.code, roller: .sequence([3, 4]))
        XCTAssertEqual(table.hitPoints(of: "p2"), 27)
        XCTAssertEqual(table.campaign.combatState(of: "p2").activeEffects, [])
        XCTAssertTrue(saved.message.hasPrefix("Bram made the save and took 3 poison damage"), saved.message)
    }

    func testVenomOnACreatureFollowsItsImmunities() async throws {
        let table = EffectTable()
        try await table.setUp()
        let orcs = try await table.startFight()
        var noDamage = venom
        noDamage.halfOnSave = false
        let passed = try await table.dm.applyHitEffect(noDamage, source: "Spider: Bite", to: orcs[0].uuidString, savePassed: true,
                                                       inCampaign: table.code, roller: .sequence([3, 4]))
        XCTAssertEqual(passed.message, "Orc 1 made the save: no effect.")
        XCTAssertEqual(table.combatant(orcs[0].uuidString).hitPoints, 15)

        // Without the Library the app can't see the immunity, so the orc is poisoned.
        try await table.dm.applyHitEffect(venom, source: "Spider: Bite", to: orcs[0].uuidString, savePassed: false,
                                          inCampaign: table.code, roller: .sequence([3, 4]))
        XCTAssertEqual(table.combatant(orcs[0].uuidString).hitPoints, 8)
        XCTAssertEqual(table.combatant(orcs[0].uuidString).conditions.map(\.condition.name), ["Poisoned"])
        XCTAssertEqual(table.combatant(orcs[0].uuidString).conditions.first?.rounds, 10)

        // With it, the orc's stat block says it can't be poisoned.
        let library = CreatureCatalog(baseCreatures: [orc])
        let immune = try await table.dm.applyHitEffect(venom, source: "Spider: Bite", to: orcs[1].uuidString, savePassed: false,
                                                       inCampaign: table.code, library: library, roller: .sequence([3, 4]))
        XCTAssertEqual(table.combatant(orcs[1].uuidString).conditions, [])
        XCTAssertTrue(immune.message.contains("is immune to being poisoned"), immune.message)
    }

    func testBleedingHurtsAtTheStartOfEachTurnThenStops() async throws {
        let table = EffectTable()
        try await table.setUp()
        _ = try await table.startFight()
        try await table.dm.applyHitEffect(bleed, source: "Orc 1: Axe", to: "p1", savePassed: true,
                                          inCampaign: table.code)
        XCTAssertEqual(table.combatant("p1").ongoingDamage.map(\.turnsLeft), [2], "no save: it always takes hold")
        XCTAssertEqual(table.hitPoints(of: "p1"), 30, "nothing until Aria's turn")

        // Orc 1 → Aria: she bleeds 3.
        try await table.dm.nextTurn(inCampaign: table.code, roller: .sequence([3]))
        XCTAssertEqual(table.fight.current?.id, "p1")
        XCTAssertEqual(table.hitPoints(of: "p1"), 27)
        XCTAssertEqual(table.combatant("p1").ongoingDamage.map(\.turnsLeft), [1])

        // Bram, Orc 2, Orc 1 (round 2), then Aria again: her last turn of bleeding.
        for _ in 0..<3 { try await table.dm.nextTurn(inCampaign: table.code, roller: .sequence([4])) }
        XCTAssertEqual(table.hitPoints(of: "p1"), 27, "only on her own turns")
        try await table.dm.nextTurn(inCampaign: table.code, roller: .sequence([2]))
        XCTAssertEqual(table.hitPoints(of: "p1"), 25)
        XCTAssertEqual(table.combatant("p1").ongoingDamage, [])
        for _ in 0..<4 { try await table.dm.nextTurn(inCampaign: table.code, roller: .sequence([4])) }
        XCTAssertEqual(table.hitPoints(of: "p1"), 25, "it stopped")
    }

    func testHealingOrTheDMStopsTheBleeding() async throws {
        let table = EffectTable()
        try await table.setUp()
        let orcs = try await table.startFight()
        var forever = bleed
        forever.turns = nil
        try await table.dm.applyHitEffect(forever, source: "Wolf: Bite", to: "p1", savePassed: false, inCampaign: table.code)
        try await table.dm.heal(2, for: "p1", inCampaign: table.code)
        XCTAssertEqual(table.combatant("p1").ongoingDamage, [], "healing stops it")

        forever.endsOnHealing = false
        try await table.dm.applyHitEffect(forever, source: "Wolf: Bite", to: orcs[1].uuidString, savePassed: false,
                                          inCampaign: table.code)
        try await table.dm.changeCreatureHitPoints(orcs[1], by: 1, inCampaign: table.code)
        let ongoing = try XCTUnwrap(table.combatant(orcs[1].uuidString).ongoingDamage.first)
        XCTAssertEqual(ongoing.label, "Bleeding (Wolf: Bite) · 1d4 · until stopped")

        // The orc bleeds on its own turn: Orc 1 → Aria → Bram → Orc 2.
        for _ in 0..<3 { try await table.dm.nextTurn(inCampaign: table.code, roller: .sequence([4])) }
        XCTAssertEqual(table.combatant(orcs[1].uuidString).hitPoints, 11)

        try await table.dm.endOngoingDamage(ongoing.id, on: orcs[1].uuidString, inCampaign: table.code)
        XCTAssertEqual(table.combatant(orcs[1].uuidString).ongoingDamage, [])
        XCTAssertEqual(table.campaign.combatEvents.last?.note, "Orc 2 stopped bleeding (wolf: bite)")
    }

    func testOnlyTheDMAppliesEffects() async throws {
        let table = EffectTable()
        try await table.setUp()
        _ = try await table.startFight()
        await table.player1.refresh()
        await assertThrows(BattleError.onlyDungeonMaster) {
            try await table.player1.applyHitEffect(venom, source: "Orc 1: Bite", to: "p2", savePassed: false,
                                                   inCampaign: table.code)
        }
        await assertThrows(HitEffectError.notInFight) {
            try await table.dm.applyHitEffect(venom, source: "Orc 1: Bite", to: "nobody", savePassed: false,
                                              inCampaign: table.code)
        }
        var empty = bleed
        empty.damage = ""
        await assertThrows(HitEffectError.nothingToApply) {
            try await table.dm.applyHitEffect(empty, source: "Orc 1: Bite", to: "p1", savePassed: false, inCampaign: table.code)
        }

        // A player's own bleeding event is ignored.
        var campaign = table.campaign
        campaign.apply(CombatEvent(playerID: "p1", kind: .ongoingDamageSaved(fightID: table.fight.id, targetID: "p2",
                                                                             damage: OngoingDamage(name: "Fake", damage: "9d9")),
                                   authorID: "p1"))
        XCTAssertEqual(campaign.activeFight?.combatant(id: "p2")?.ongoingDamage, [])
    }
}

@MainActor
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
