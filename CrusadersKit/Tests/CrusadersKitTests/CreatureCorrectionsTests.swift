import XCTest
@testable import CrusadersKit

/// The small corrections to creatures and mounts: save proficiency boxes and save buttons, attacks that use an
/// ability, an "On hit effect" under an attack line that's always shown, a minimum range, and mount sheets.
final class CreatureSaveProficiencyTests: XCTestCase {
    /// Str 18 (+4), Dex 12 (+1), Con 16 (+3), CR 2 (proficiency +2).
    private let smilodon = Creature(id: "custom-smilodon", name: "Smilodon", size: .large, type: .beast,
                                    abilities: AbilityScores(str: 18, dex: 12, con: 16, int: 3, wis: 12, cha: 8),
                                    challengeRating: 2)

    func testOldSavingThrowTextIsRead() {
        XCTAssertEqual(Creature.readSavingThrows("Dex +5, Wis +3"), [.dex: 5, .wis: 3])
        XCTAssertEqual(Creature.readSavingThrows("Constitution +6; Int −1"), [.con: 6, .int: -1])
        XCTAssertEqual(Creature.readSavingThrows("Str+4, nonsense, Cha"), [.str: 4])
        XCTAssertEqual(Creature.readSavingThrows(nil), [:])
    }

    func testSavesAreTheModifierPlusProficiencyWhenTicked() {
        var creature = smilodon
        XCTAssertNil(creature.saveProficiencies)
        XCTAssertEqual(creature.savingThrowBonus(.str), 4)
        XCTAssertEqual(creature.savingThrowBonus(.cha), -1)
        XCTAssertNil(creature.savingThrowsText)

        creature.setSaveProficiency(.str, true)
        creature.setSaveProficiency(.con, true)
        XCTAssertEqual(creature.saveProficiencies, [.str, .con])
        XCTAssertEqual(creature.savingThrowBonus(.str), 6)
        XCTAssertEqual(creature.savingThrowBonus(.con), 5)
        XCTAssertEqual(creature.savingThrowBonus(.dex), 1)
        XCTAssertEqual(creature.savingThrowsText, "Str +6, Con +5")

        creature.abilities[.str] = 20
        creature.challengeRating = 5
        XCTAssertEqual(creature.savingThrowBonus(.str), 8, "follows the score and the proficiency bonus")

        creature.setSaveProficiency(.str, false)
        creature.setSaveProficiency(.con, false)
        XCTAssertEqual(creature.saveProficiencies, [])
        XCTAssertNil(creature.savingThrowsText)
    }

    func testOldTextTicksTheBoxesAndKeepsItsNumbersUntilChanged() throws {
        let red = try XCTUnwrap(try SRDCreatures.load().first { $0.id == "adult-red-dragon" })
        XCTAssertEqual(red.proficientSaves, [.dex, .con, .wis, .cha])
        XCTAssertEqual(red.savingThrowBonus(.con), 13)
        XCTAssertEqual(red.savingThrowBonus(.str), 8, "not proficient: its modifier")
        XCTAssertEqual(red.savingThrowsText, "Dex +6, Con +13, Wis +7, Cha +11")

        var changed = red
        changed.setSaveProficiency(.str, true)
        XCTAssertEqual(changed.saveProficiencies, [.str, .dex, .con, .wis, .cha])
        XCTAssertEqual(changed.savingThrowBonus(.str), 14)
        let saved = try CreatureValidator.validated(changed)
        XCTAssertEqual(saved.savingThrows, "Str +14, Dex +6, Con +13, Wis +7, Cha +11",
                       "written out as text for older app versions")
    }

    func testProficienciesAreSavedAndOldCreaturesStillLoad() throws {
        var creature = smilodon
        creature.setSaveProficiency(.con, true)
        let decoded = try JSONDecoder().decode(Creature.self, from: JSONEncoder().encode(creature))
        XCTAssertEqual(decoded.saveProficiencies, [.con])

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(smilodon)) as? [String: Any])
        json["saveProficiencies"] = nil
        json["savingThrows"] = "Con +5"
        let old = try JSONDecoder().decode(Creature.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.saveProficiencies)
        XCTAssertEqual(old.proficientSaves, [.con])
    }

    func testEachAbilityIsASaveButtonThatRolls() throws {
        var creature = smilodon
        creature.setSaveProficiency(.con, true)
        let saves = creature.savingThrowOptions
        XCTAssertEqual(saves.map(\.ability), Ability.allCases)
        let con = try XCTUnwrap(saves.first { $0.ability == .con })
        XCTAssertEqual(con.bonus, 5)
        XCTAssertTrue(con.isProficient)
        XCTAssertEqual(con.label, "CON +5")
        XCTAssertFalse(saves[0].isProficient)

        let roll = con.roll(using: .sequence([11]))
        XCTAssertEqual(roll.total, 16)
        XCTAssertEqual(con.chatText(roll, by: "Smilodon"), "🛡️ Smilodon makes a Constitution saving throw\nTotal: 16 (d20: 11 + 5)")
        let disadvantage = con.roll(mode: .disadvantage, using: .sequence([15, 4]))
        XCTAssertEqual(disadvantage.total, 9)
    }
}

final class CreatureAttackAbilityTests: XCTestCase {
    /// Str 18 (+4), Dex 12 (+1), CR 2 (proficiency +2).
    private func smilodon(actions: [CreatureFeature]) -> Creature {
        Creature(id: "custom-smilodon", name: "Smilodon", size: .large, type: .beast,
                 abilities: AbilityScores(str: 18, dex: 12, con: 16, int: 3, wis: 12, cha: 8),
                 challengeRating: 2, actions: actions)
    }

    func testAnAttackUsingAnAbilityWorksOutItsToHit() throws {
        var bite = CreatureActionRoll(kind: .attack, attackBonus: 0, attackAbility: .str, damage: "1d10 + 4", damageType: "piercing")
        let slash = CreatureActionRoll(kind: .attack, attackBonus: 0, attackAbility: .dex, damage: "1d4", damageType: "slashing")
        var creature = smilodon(actions: [CreatureFeature(name: "Bite", description: "").withRoll(bite),
                                          CreatureFeature(name: "Slash", description: "").withRoll(slash)])
            .withComputedAttackBonuses()
        XCTAssertEqual(creature.actions.map { $0.roll?.attackBonus }, [6, 3])
        XCTAssertTrue(creature.actions[0].statBlockLine.contains("+6 to hit"))
        XCTAssertEqual(creature.attackOptions.map(\.attackBonus), [6, 3])

        creature.abilities[.str] = 20
        creature.challengeRating = 5
        creature = creature.withComputedAttackBonuses()
        XCTAssertEqual(creature.actions[0].roll?.attackBonus, 8, "+5 Strength, +3 proficiency")
        XCTAssertEqual(creature.actions[1].roll?.attackBonus, 4)

        // An attack set by hand keeps its number.
        bite.attackAbility = nil
        bite.attackBonus = 9
        creature.actions[0] = creature.actions[0].withRoll(bite)
        XCTAssertEqual(creature.withComputedAttackBonuses().actions[0].roll?.attackBonus, 9)
        XCTAssertEqual(try CreatureValidator.validated(creature).actions[1].roll?.attackBonus, 4)
    }

    func testOlderAttacksGetTheAbilityTheirToHitMatches() throws {
        let old = CreatureFeature(name: "Bite", description: "",
                                  roll: CreatureActionRoll(kind: .attack, attackBonus: 6, damage: "1d10", damageType: "piercing"))
        let odd = CreatureFeature(name: "Odd", description: "",
                                  roll: CreatureActionRoll(kind: .attack, attackBonus: 11, damage: "1d4", damageType: "slashing"))
        let creature = smilodon(actions: [old, odd])
        XCTAssertEqual(creature.abilityMatching(attackBonus: 6), .str)
        XCTAssertEqual(creature.abilityMatching(attackBonus: 3), .dex)
        let inForm = creature.withActionNumbersFilledIn()
        XCTAssertEqual(inForm.actions[0].roll?.attackAbility, .str)
        XCTAssertNil(inForm.actions[1].roll?.attackAbility, "no ability makes +11, so it stays set by hand")

        let goblin = try XCTUnwrap(try SRDCreatures.load().first { $0.id == "goblin" })
        XCTAssertEqual(goblin.withActionNumbersFilledIn().actions[0].roll?.attackAbility, .dex, "a goblin's scimitar is +4 from Dex")
    }

    func testOldRollsLoadWithoutTheNewFields() throws {
        let json = #"{"name":"Bite","description":"","roll":{"kind":"attack","attackBonus":3,"damage":"1d4"}}"#
        let feature = try JSONDecoder().decode(CreatureFeature.self, from: Data(json.utf8))
        XCTAssertNil(feature.roll?.attackAbility)
        XCTAssertEqual(feature.roll?.minimumDistance, "")
        XCTAssertEqual(feature.roll?.onHit, "")

        let roll = CreatureActionRoll(kind: .attack, attackAbility: .dex, minimumDistance: "10 ft.", onHit: "It bleeds.")
        let decoded = try JSONDecoder().decode(CreatureActionRoll.self, from: JSONEncoder().encode(roll))
        XCTAssertEqual(decoded, roll)
    }

    func testNewCreaturesAndMountsStartWithAnAttackUsingStrength() {
        let custom = Creature.newCustom()
        XCTAssertEqual(custom.actions.first?.roll?.attackAbility, .str)
        XCTAssertEqual(custom.withComputedAttackBonuses().actions.first?.roll?.attackBonus, 2)
        let mount = Creature.newMount()
        XCTAssertEqual(mount.actions.first?.roll?.attackAbility, .str)
        XCTAssertEqual(mount.withComputedAttackBonuses().actions.first?.roll?.attackBonus, 5)
        XCTAssertEqual(CreatureActionRoll.starter(.attack).attackAbility, .str)
    }
}

final class CreatureAttackLineTests: XCTestCase {
    private let slashLine = "Melee Weapon Attack: +1 to hit, reach 5 ft., one target. Hit: 2 (1d4) slashing damage."

    func testAMinimumRangeShowsOnTheAttackLine() {
        var pounce = CreatureActionRoll(kind: .attack, attackBonus: 6, distance: "5 ft.", minimumDistance: "10 ft.",
                                        damage: "1d8 + 4", damageType: "slashing")
        XCTAssertEqual(pounce.statBlockText,
                       "Melee Weapon Attack: +6 to hit, reach 5 ft., min 10 ft., one target. Hit: 8 (1d8 + 4) slashing damage.")
        pounce.minimumDistance = "10"
        XCTAssertEqual(pounce.minimumDistanceText, "10 ft.", "a bare number is feet")
        pounce.minimumDistance = " "
        XCTAssertNil(pounce.minimumDistanceText)
        XCTAssertFalse(pounce.statBlockText.contains("min"), "no minimum, no change to the line")
    }

    /// Spino's Smilodon: the bleed was typed into the attack's text, and the sheet lost the attack line.
    func testTheAttackLineIsAlwaysShownWithTheEffectUnderneath() throws {
        let bleed = "Bleed: the target must succeed on a DC 15 Constitution saving throw or take 1d3 damage at the start of each of its turns."
        let roll = CreatureActionRoll(kind: .attack, attackBonus: 1, damage: "1d4", damageType: "slashing")
        let typedOver = CreatureFeature(name: "Bite", description: bleed, roll: roll)
        XCTAssertEqual(typedOver.statBlockLine, slashLine)
        XCTAssertEqual(typedOver.effectText, bleed)
        XCTAssertEqual(typedOver.displayText, slashLine + "\n" + bleed)

        let appended = CreatureFeature(name: "Bite", description: slashLine + " " + bleed, roll: roll)
        XCTAssertEqual(appended.effectText, bleed, "text added after the line is the effect")

        let plain = CreatureFeature(name: "Slash", description: slashLine, roll: roll)
        XCTAssertEqual(plain.effectText, "")
        XCTAssertEqual(plain.displayText, slashLine)

        // Opened in the form, the effect moves to its own box; saving writes the line and effect as the text.
        let moved = typedOver.withEffectInItsOwnBox()
        XCTAssertEqual(moved.roll?.onHit, bleed)
        let creature = Creature(id: "custom-s", name: "Smilodon", size: .large, type: .beast, actions: [typedOver])
        XCTAssertEqual(creature.withActionNumbersFilledIn().actions[0].roll?.onHit, bleed)
        let saved = try CreatureValidator.validated(creature.withActionNumbersFilledIn())
        XCTAssertEqual(saved.actions[0].description, slashLine + "\n" + bleed)
        XCTAssertEqual(saved.actions[0].statBlockLine, slashLine)
        XCTAssertEqual(saved.actions[0].effectText, bleed)
    }

    func testTheEffectComesWithTheRoll() throws {
        let roll = CreatureActionRoll(kind: .attack, attackBonus: 1, damage: "1d4", damageType: "slashing", onHit: "It bleeds.")
        let creature = Creature(id: "custom-s", name: "Smilodon", size: .large, type: .beast,
                                actions: [CreatureFeature(name: "Bite", description: "").withRoll(roll)])
        let bite = try XCTUnwrap(creature.attackOptions.first)
        XCTAssertEqual(bite.effect, "It bleeds.")
        let hit = bite.roll(using: .sequence([12, 3]))
        XCTAssertEqual(hit.chatText(characterName: "Smilodon"), """
            ⚔️ Smilodon attacks with Bite
            To hit: 13 (d20: 12 + 1)
            Damage: 3 slashing (1d4: [3])
            On a hit: It bleeds.
            """)
        let miss = bite.roll(using: .sequence([1]))
        XCTAssertFalse(miss.chatText(characterName: "Smilodon").contains("On a hit"), "a natural 1 misses")
    }

    func testBuiltInExtrasBecomeTheEffect() throws {
        let wolf = try XCTUnwrap(try SRDCreatures.load().first { $0.id == "wolf" })
        let bite = wolf.withActionNumbersFilledIn().actions[0]
        XCTAssertEqual(bite.statBlockLine,
                       "Melee Weapon Attack: +4 to hit, reach 5 ft., one target. Hit: 7 (2d4 + 2) piercing damage.")
        XCTAssertEqual(bite.roll?.onHit,
                       "If the target is a creature, it must succeed on a DC 11 Strength saving throw or be knocked prone.")
        XCTAssertEqual(bite.roll?.attackAbility, .dex)
        // Untouched, a built-in creature still saves as it was.
        XCTAssertEqual(wolf.withActionNumbersFilledIn().droppingUntouchedActionNumbers(original: wolf), wolf)
        XCTAssertEqual(wolf.actions[0].statBlockLine, wolf.actions[0].description, "text-only actions show their text")
    }
}

final class MountSheetTests: XCTestCase {
    func testAMountsCategoryIsMount() {
        var creature = Creature.newCustom(category: "Dinosaurs")
        XCTAssertEqual(creature.categoryTitle, "Dinosaurs")
        creature.category = nil
        XCTAssertEqual(creature.categoryTitle, "Uncategorised")
        XCTAssertEqual(Creature.newMount().categoryTitle, "Mount")
    }
}
