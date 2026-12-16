import XCTest
@testable import CrusadersKit

private let bandit = Creature(id: "bandit", name: "Bandit", size: .medium, type: .humanoid, armorClass: 12,
                              hitPoints: 11, hitDice: "2d8 + 2", abilities: AbilityScores(str: 11, dex: 12, con: 12, int: 10, wis: 10, cha: 10),
                              challengeRating: 0.125)

private func attack(_ name: String, bonus: Int? = 4, damage: DamageDice? = DamageDice(count: 1, sides: 6, bonus: 2),
                    type: String? = "slashing") -> AttackOption {
    AttackOption(id: name, name: name, attackBonus: bonus, damage: damage, damageType: type)
}

/// "Don't use numbers": every line for the party chat is words only.
final class AttackFlavourTests: XCTestCase {
    func testTheStyleComesFromTheWeaponThenTheDamageType() {
        XCTAssertEqual(AttackFlavour.style(attackName: "Scimitar", damageType: "slashing"), .blade)
        XCTAssertEqual(AttackFlavour.style(attackName: "Light Crossbow", damageType: "piercing"), .ranged)
        XCTAssertEqual(AttackFlavour.style(attackName: "Shortbow", damageType: "piercing"), .ranged)
        XCTAssertEqual(AttackFlavour.style(attackName: "Bite", damageType: "piercing"), .natural)
        XCTAssertEqual(AttackFlavour.style(attackName: "Spear", damageType: "piercing"), .point)
        XCTAssertEqual(AttackFlavour.style(attackName: "Greatclub", damageType: "bludgeoning"), .blunt)
        XCTAssertEqual(AttackFlavour.style(attackName: "Fire Ray", damageType: "fire"), .element("fire"))
        XCTAssertEqual(AttackFlavour.style(attackName: "Lash", damageType: "slashing + poison"), .blade)
        XCTAssertEqual(AttackFlavour.style(attackName: "Touch", damageType: "Necrotic"), .element("necrotic"))
        XCTAssertEqual(AttackFlavour.style(attackName: "Thing", damageType: nil), .generic)
    }

    func testMissesGoByHowFarShortTheyFell() {
        XCTAssertEqual(AttackFlavour.missTier(margin: 1, fumble: false), .close)
        XCTAssertEqual(AttackFlavour.missTier(margin: 2, fumble: false), .close)
        XCTAssertEqual(AttackFlavour.missTier(margin: 4, fumble: false), .plain)
        XCTAssertEqual(AttackFlavour.missTier(margin: 6, fumble: false), .wild)
        XCTAssertEqual(AttackFlavour.missTier(margin: 1, fumble: true), .wild)
        XCTAssertEqual(AttackFlavour.missTier(margin: nil, fumble: false), .plain)
    }

    func testHitsGoByTheShareOfTheTargetsHitPoints() {
        XCTAssertEqual(AttackFlavour.hitTier(damage: 2, hitPointsBefore: 40), .scratch)
        XCTAssertEqual(AttackFlavour.hitTier(damage: 5, hitPointsBefore: 40), .light)
        XCTAssertEqual(AttackFlavour.hitTier(damage: 12, hitPointsBefore: 40), .solid)
        XCTAssertEqual(AttackFlavour.hitTier(damage: 20, hitPointsBefore: 40), .heavy)
        XCTAssertEqual(AttackFlavour.hitTier(damage: 40, hitPointsBefore: 40), .felled)
        XCTAssertEqual(AttackFlavour.hitTier(damage: 9, hitPointsBefore: 8), .felled)
        // Without the target's hit points, from the damage alone.
        XCTAssertEqual(AttackFlavour.hitTier(damage: 2, hitPointsBefore: nil), .scratch)
        XCTAssertEqual(AttackFlavour.hitTier(damage: 20, hitPointsBefore: nil), .heavy)
    }

    func testTheWordsFitTheWeapon() {
        let first: (Int) -> Int = { _ in 0 }
        XCTAssertEqual(AttackFlavour.line(attacker: "Goblin", attackName: "Scimitar", damageType: "slashing", target: "Thorin",
                                          outcome: .miss(margin: 1, fumble: false), pick: first),
                       "⚔️ Goblin's scimitar glances off Thorin's armour.")
        XCTAssertEqual(AttackFlavour.line(attacker: "Goblin", attackName: "Scimitar", damageType: "slashing", target: "Thorin",
                                          outcome: .miss(margin: 9, fumble: false), pick: first),
                       "⚔️ Goblin swings wildly at Thorin and hits nothing but air.")
        XCTAssertEqual(AttackFlavour.line(attacker: "Bandit", attackName: "Spear", damageType: "piercing", target: "Aria",
                                          outcome: .hit(damage: 7, hitPointsBefore: 12, critical: false), pick: first),
                       "⚔️ Bandit's spear runs Aria through.")
        XCTAssertEqual(AttackFlavour.line(attacker: "Wolf", attackName: "Bite", damageType: "piercing", target: "Aria",
                                          outcome: .hit(damage: 1, hitPointsBefore: 30, critical: false), pick: first),
                       "⚔️ Wolf's bite scratches Aria.")
        XCTAssertEqual(AttackFlavour.line(attacker: "Goblin", attackName: "Shortbow", damageType: "piercing", target: "Marcus",
                                          outcome: .hit(damage: 3, hitPointsBefore: 3, critical: false), pick: first),
                       "⚔️ Goblin's arrow drops Marcus.")
        XCTAssertEqual(AttackFlavour.line(attacker: "Imp", attackName: "Hellfire", damageType: "fire", target: "Aria",
                                          outcome: .hit(damage: 2, hitPointsBefore: 10, critical: false), pick: first),
                       "⚔️ Imp's hellfire singes Aria.")
        XCTAssertEqual(AttackFlavour.line(attacker: "Ogre", attackName: "Greatclub", damageType: "bludgeoning", target: "Aria",
                                          outcome: .hit(damage: 6, hitPointsBefore: 10, critical: true), pick: first),
                       "⚔️ A perfect strike! Ogre's greatclub smashes into Aria, and bones crack.")
        XCTAssertEqual(AttackFlavour.possessive("Marcus"), "Marcus'")
    }

    func testNoLineEverHasANumber() {
        let attacks: [(String, String?)] = [("Scimitar", "slashing"), ("Spear", "piercing"), ("Maul", "bludgeoning"),
                                            ("Bite", "piercing"), ("Longbow", "piercing"), ("Sling", "bludgeoning"),
                                            ("Breath", "cold"), ("Spores", "botanic"), ("Smite", "divine"), ("Zap", "lightning"),
                                            ("Odd Thing", nil), ("Gust", "wind"), ("Mind Spike", "psychic")]
        var outcomes: [AttackOutcome] = [.miss(margin: nil, fumble: true)]
        outcomes += [1, 4, 9].map { AttackOutcome.miss(margin: $0, fumble: false) }
        for damage in [1, 3, 7, 14, 40] {
            outcomes.append(.hit(damage: damage, hitPointsBefore: 30, critical: false))
            outcomes.append(.hit(damage: damage, hitPointsBefore: nil, critical: true))
        }
        for (name, type) in attacks {
            for outcome in outcomes {
                for choice in 0..<4 {
                    let line = AttackFlavour.line(attacker: "Goblin", attackName: name, damageType: type, target: "Thorin",
                                                  outcome: outcome, pick: { _ in choice })
                    XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), line)
                    XCTAssertFalse(line.contains("{"), line)
                    XCTAssertTrue(line.contains("Thorin") || line.contains("Goblin"), line)
                }
            }
        }
    }

    func testHitOrMissComesFromTheTargetsAC() {
        let scimitar = attack("Scimitar")
        let hit = scimitar.roll(using: .sequence([11, 4]))   // 15 to hit, 6 damage
        XCTAssertEqual(AttackOutcome.of(hit, armorClass: 15, hitPointsBefore: 20), .hit(damage: 6, hitPointsBefore: 20, critical: false))
        XCTAssertEqual(AttackOutcome.of(hit, armorClass: 16, hitPointsBefore: 20), .miss(margin: 1, fumble: false))
        let natural20 = scimitar.roll(using: .sequence([20, 3, 3]))
        XCTAssertEqual(AttackOutcome.of(natural20, armorClass: 30, hitPointsBefore: nil), .hit(damage: 8, hitPointsBefore: nil, critical: true))
        let natural1 = scimitar.roll(using: .sequence([1]))
        XCTAssertEqual(AttackOutcome.of(natural1, armorClass: 2, hitPointsBefore: nil), .miss(margin: nil, fumble: true))
        // AC unknown: the DM's call, or nothing.
        XCTAssertNil(AttackOutcome.of(hit, armorClass: nil, hitPointsBefore: nil))
        XCTAssertEqual(AttackOutcome.of(hit, armorClass: nil, hitPointsBefore: nil, calledHit: false), .miss(margin: nil, fumble: false))
        // A saving-throw attack has no hit or miss.
        let breath = AttackOption(id: "b", name: "Breath", attackBonus: nil, saveText: "DC 12", damage: DamageDice(count: 2, sides: 6),
                                  damageType: "fire")
        XCTAssertNil(AttackOutcome.of(breath.roll(using: .sequence([3, 4])), armorClass: 12, hitPointsBefore: 10))
    }

    func testAMultiattackCountsDownTheTargetsHitPoints() {
        let bite = attack("Bite", damage: DamageDice(count: 1, sides: 8), type: "piercing")
        let claw = attack("Claw", damage: DamageDice(count: 1, sides: 6), type: "slashing")
        // Bite hits for 6 of 10, claw hits for 5 (felling what's left), the last claw misses.
        let results = [bite.roll(using: .sequence([15, 6])), claw.roll(using: .sequence([12, 5])), claw.roll(using: .sequence([3, 2]))]
        let described = AttackFlavour.describe(results, attacker: "Bear", target: "Aria", armorClass: 14, hitPoints: 10,
                                               pick: { _ in 0 })
        XCTAssertEqual(described.map(\.outcome), [.hit(damage: 6, hitPointsBefore: 10, critical: false),
                                                  .hit(damage: 5, hitPointsBefore: 4, critical: false),
                                                  .miss(margin: 7, fumble: false)])
        XCTAssertEqual(described[1].flavour, "⚔️ Bear's claw drags Aria to the ground.")
        XCTAssertEqual(AttackFlavour.totalDamage(described), 11)
        XCTAssertEqual(AttackFlavour.dungeonMasterLine(described[0], target: "Aria", armorClass: 14), "→ Hit Aria (AC 14): 6 piercing")
        XCTAssertEqual(AttackFlavour.dungeonMasterLine(described[2], target: "Aria", armorClass: nil), "→ Missed Aria")

        // With the AC unknown, the DM's calls are used in order.
        let called = AttackFlavour.describe(Array(results.prefix(2)), attacker: "Bear", target: "Aria", armorClass: nil,
                                            hitPoints: nil, calledHits: [false, true], pick: { _ in 0 })
        XCTAssertEqual(called.map { $0.outcome?.isHit }, [false, true])
    }
}

/// Modifying creatures for one fight, e.g. bandits with more hit points to ambush a stronger party.
@MainActor
final class ModifiedCreatureTests: XCTestCase {
    private var dm: CampaignManager!
    private var player: CampaignManager!
    private let code = "727272"

    override func setUp() async throws {
        let directory = InMemoryCampaignDirectory()
        dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                             makeCode: { "727272" }, newMemberID: { "dm" })
        player = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        try await dm.create(name: "Road", yourName: "Dana")
        try await player.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        await dm.refresh()
    }

    private func planAmbush() async throws -> (folder: UUID, encounter: UUID) {
        let folder = try await dm.createBattleFolder(named: "Session 4", inCampaign: code)
        let encounter = try await dm.addEncounter(named: "Bandit ambush", toFolder: folder.id, inCampaign: code)
        try await dm.addCreature(bandit, count: 2, toEncounter: encounter, inFolder: folder.id, inCampaign: code)
        return (folder.id, encounter)
    }

    func testAChangedCreatureAddsItsBonusesToEveryAttack() throws {
        let creature = try BattleCreature(bandit).modified(name: " Bandit captain ", armorClass: 15, maxHitPoints: 30,
                                                            attackBonusChange: 2, damageBonusChange: 3)
        XCTAssertEqual(creature.name, "Bandit captain")
        let scimitar = creature.adjusting(attack("Scimitar", bonus: 3, damage: DamageDice(count: 1, sides: 6, bonus: 1)))
        XCTAssertEqual(scimitar.attackBonus, 5)
        XCTAssertEqual(scimitar.damage, DamageDice(count: 1, sides: 6, bonus: 4))
        let multi = creature.adjusting(CreatureMultiattack(id: "m", name: "Multiattack", attacks: [attack("A", bonus: 1), attack("B", bonus: 2)]))
        XCTAssertEqual(multi.attacks.map(\.attackBonus), [3, 4])
        XCTAssertEqual(creature.changes(from: bandit), ["Renamed", "AC 15 (was 12)", "30 HP (was 11)", "+2 to hit", "+3 damage"])
        // Nothing changed: nothing listed, and zero changes are stored as none.
        let same = try BattleCreature(bandit).modified(name: "Bandit", armorClass: 12, maxHitPoints: 11,
                                                       attackBonusChange: 0, damageBonusChange: 0)
        XCTAssertNil(same.attackBonusChange)
        XCTAssertEqual(same.changes(from: bandit), [])
        XCTAssertEqual(same.adjusting(attack("Scimitar")), attack("Scimitar"))

        XCTAssertThrowsError(try BattleCreature(bandit).modified(name: "Bandit", armorClass: 0, maxHitPoints: 11,
                                                                 attackBonusChange: 0, damageBonusChange: 0))
        XCTAssertThrowsError(try BattleCreature(bandit).modified(name: "Bandit", armorClass: 12, maxHitPoints: 0,
                                                                 attackBonusChange: 0, damageBonusChange: 0))
        XCTAssertThrowsError(try BattleCreature(bandit).modified(name: " ", armorClass: 12, maxHitPoints: 11,
                                                                 attackBonusChange: 0, damageBonusChange: 0))
        XCTAssertThrowsError(try BattleCreature(bandit).modified(name: "Bandit", armorClass: 12, maxHitPoints: 11,
                                                                 attackBonusChange: 21, damageBonusChange: 0))
    }

    func testAChangeInTheBattleFolderLastsForThatFightOnly() async throws {
        let ids = try await planAmbush()
        let first = try XCTUnwrap(dm.campaign(code: code)?.battleFolder(id: ids.folder)?.encounter(id: ids.encounter)?.creatures.first)
        let tougher = try first.modified(name: first.name, armorClass: 13, maxHitPoints: 25, attackBonusChange: 1,
                                         damageBonusChange: 0)
        try await dm.modifyCreature(tougher, inEncounter: ids.encounter, inFolder: ids.folder, inCampaign: code)
        let encounter = try XCTUnwrap(dm.campaign(code: code)?.battleFolder(id: ids.folder)?.encounter(id: ids.encounter))
        XCTAssertEqual(encounter.creatures.map(\.maxHitPoints), [25, 11])
        XCTAssertEqual(encounter.creatures[0].attackBonusChange, 1)
        XCTAssertEqual(encounter.creatures[0].creatureID, "bandit")
        XCTAssertEqual(bandit.hitPoints, 11, "the Library creature is never changed")

        // Starting the fight uses the changed numbers.
        try await dm.startFight(ids.encounter, inFolder: ids.folder, inCampaign: code, roller: .sequence([10, 5]))
        let fight = try XCTUnwrap(dm.campaign(code: code)?.activeFight)
        let changed = try XCTUnwrap(fight.combatant(id: first.id.uuidString))
        XCTAssertEqual(changed.hitPoints, 25)
        XCTAssertEqual(changed.armorClass, 13)

        await player.refresh()
        do {
            try await player.modifyCreature(tougher, inEncounter: ids.encounter, inFolder: ids.folder, inCampaign: code)
            XCTFail("only the DM")
        } catch {
            XCTAssertEqual(error as? BattleError, .onlyDungeonMaster)
        }
    }

    func testChangingACreatureMidFightAddsTheExtraHitPoints() async throws {
        let ids = try await planAmbush()
        try await dm.startFight(ids.encounter, inFolder: ids.folder, inCampaign: code, roller: .sequence([10, 5]))
        var fight = try XCTUnwrap(dm.campaign(code: code)?.activeFight)
        let first = fight.start.creatures[0]
        let second = fight.start.creatures[1]
        try await dm.changeCreatureHitPoints(first.id, by: -4, inCampaign: code)      // 7 / 11
        try await dm.changeCreatureHitPoints(second.id, by: -11, inCampaign: code)    // down

        try await dm.modifyFightCreature(try first.modified(name: "Bandit boss", armorClass: 14, maxHitPoints: 21,
                                                            attackBonusChange: 0, damageBonusChange: 2), inCampaign: code)
        try await dm.modifyFightCreature(try second.modified(name: second.name, armorClass: 12, maxHitPoints: 30,
                                                             attackBonusChange: 0, damageBonusChange: 0), inCampaign: code)
        fight = try XCTUnwrap(dm.campaign(code: code)?.activeFight)
        let boss = try XCTUnwrap(fight.combatant(id: first.id.uuidString))
        XCTAssertEqual(boss.name, "Bandit boss")
        XCTAssertEqual(boss.hitPoints, 17, "7 plus the 10 extra")
        XCTAssertEqual(boss.hitPointsText, "17 / 21 HP")
        XCTAssertEqual(boss.armorClass, 14)
        XCTAssertEqual(boss.creature?.damageBonusChange, 2)
        XCTAssertEqual(fight.combatant(id: second.id.uuidString)?.hitPoints, 0, "a defeated creature stays down")

        // Fewer max hit points never leave it above the new max, or kill it.
        try await dm.modifyFightCreature(try boss.creature!.modified(name: "Bandit boss", armorClass: 14, maxHitPoints: 5,
                                                                     attackBonusChange: 0, damageBonusChange: 0), inCampaign: code)
        fight = try XCTUnwrap(dm.campaign(code: code)?.activeFight)
        XCTAssertEqual(fight.combatant(id: first.id.uuidString)?.hitPoints, 5)

        // The folder keeps the fight as planned.
        let planned = try XCTUnwrap(dm.campaign(code: code)?.battleFolder(id: ids.folder)?.encounter(id: ids.encounter))
        XCTAssertEqual(planned.creatures.map(\.maxHitPoints), [11, 11])
        XCTAssertEqual(planned.creatures.map(\.name), ["Bandit 1", "Bandit 2"])

        // Players see the new name too, but can't change creatures.
        await player.refresh(code: code)
        XCTAssertEqual(player.campaign(code: code)?.activeFight?.combatant(id: first.id.uuidString)?.name, "Bandit boss")
        do {
            try await player.modifyFightCreature(first, inCampaign: code)
            XCTFail("only the DM")
        } catch {
            XCTAssertEqual(error as? BattleError, .onlyDungeonMaster)
        }
        XCTAssertEqual(BattleError.invalidCreatureChange.errorDescription?.isEmpty, false)
    }

    func testAForgedChangeFromAPlayerIsIgnored() async throws {
        let ids = try await planAmbush()
        try await dm.startFight(ids.encounter, inFolder: ids.folder, inCampaign: code, roller: .sequence([10, 5]))
        var campaign = try XCTUnwrap(dm.campaign(code: code))
        let fight = try XCTUnwrap(campaign.activeFight)
        var forged = fight.start.creatures[0]
        forged.maxHitPoints = 1
        campaign.apply(CombatEvent(playerID: "p1", kind: .creatureModified(fightID: fight.id, creature: forged), authorID: "p1"))
        XCTAssertEqual(campaign.activeFight?.start.creatures[0].maxHitPoints, 11)
    }

    func testTheNewEventSurvivesTheTripThroughICloud() throws {
        var creature = BattleCreature(bandit)
        creature.attackBonusChange = 2
        let event = CombatEvent(playerID: "", kind: .creatureModified(fightID: UUID(), creature: creature), authorID: "dm")
        let data = try JSONEncoder().encode(event)
        XCTAssertEqual(try JSONDecoder().decode(CombatEvent.self, from: data), event)
        // Folders saved before this change still read.
        let old = try JSONEncoder().encode(BattleCreature(bandit))
        XCTAssertNil(try JSONDecoder().decode(BattleCreature.self, from: old).damageBonusChange)
    }
}
