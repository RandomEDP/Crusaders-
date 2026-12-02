import XCTest
@testable import CrusadersKit

/// Initiative modifiers and actions set up as buttons in the creature form, including multiattacks.
final class CreatureInitiativeTests: XCTestCase {
    private let goblin = Creature(id: "custom-goblin", name: "Goblin", size: .small, type: .humanoid, armorClass: 15,
                                  hitPoints: 7, hitDice: "", abilities: AbilityScores(str: 8, dex: 14, con: 10, int: 10, wis: 8, cha: 8))

    func testTheModifierFollowsDexterityUntilSet() {
        var creature = goblin
        XCTAssertNil(creature.initiativeModifier)
        XCTAssertEqual(creature.initiativeBonus, 2)
        XCTAssertEqual(creature.initiativeText, "+2 (Dex)")
        creature.abilities[.dex] = 18
        XCTAssertEqual(creature.initiativeBonus, 4, "still follows Dexterity")

        creature.initiativeModifier = 7
        XCTAssertEqual(creature.initiativeBonus, 7)
        XCTAssertEqual(creature.initiativeText, "+7")
        XCTAssertEqual(BattleCreature(creature).initiativeBonus, 7)
    }

    func testTheModifierIsSavedAndOldCreaturesStillLoad() throws {
        var creature = goblin
        creature.initiativeModifier = -1
        let decoded = try JSONDecoder().decode(Creature.self, from: JSONEncoder().encode(creature))
        XCTAssertEqual(decoded.initiativeModifier, -1)

        // A creature saved before modifiers existed has none, and follows Dexterity.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(goblin)) as? [String: Any])
        json["initiativeModifier"] = nil
        let old = try JSONDecoder().decode(Creature.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.initiativeModifier)
        XCTAssertEqual(old.initiativeBonus, 2)
    }

    func testTheModifierIsChecked() throws {
        var creature = goblin
        creature.initiativeModifier = 25
        XCTAssertThrowsError(try CreatureValidator.validated(creature)) {
            XCTAssertEqual($0 as? CreatureValidationError, .initiativeOutOfRange)
        }
        creature.initiativeModifier = 20
        XCTAssertEqual(try CreatureValidator.validated(creature).initiativeModifier, 20)
    }

    func testStartingAFightUsesTheModifierFromTheLibrary() throws {
        var encounter = Encounter(name: "Ambush")
        encounter.add(goblin)
        // Since being added to the fight, the creator gave the goblin +5 initiative.
        var changed = goblin
        changed.initiativeModifier = 5
        let library = CreatureCatalog(baseCreatures: [], entries: [changed])
        let start = FightStart.rolling(encounter, folderID: UUID(), playerIDs: [], library: library, roller: .sequence([10]))
        XCTAssertEqual(start.creatureInitiatives.first?.total, 15)
        XCTAssertEqual(start.creatures.first?.initiativeBonus, 5, "ties use the new modifier too")

        // Without the library, the copy in the encounter is used.
        let old = FightStart.rolling(encounter, folderID: UUID(), playerIDs: [], roller: .sequence([10]))
        XCTAssertEqual(old.creatureInitiatives.first?.total, 12)
    }

    func testCombatantsShowWhatTheyRolled() {
        let creature = Combatant(id: "a", name: "Goblin", initiative: 17, initiativeBonus: 3, initiativeNatural: 14)
        XCTAssertEqual(creature.initiativeText, "17 (d20 14 + 3)")
        let clumsy = Combatant(id: "b", name: "Ooze", initiative: 3, initiativeBonus: -2, initiativeNatural: 5)
        XCTAssertEqual(clumsy.initiativeText, "3 (d20 5 − 2)")
        XCTAssertEqual(Combatant(id: "c", name: "Aria", initiative: 12).initiativeText, "12")
        XCTAssertNil(Combatant(id: "d", name: "Bram", initiative: nil).initiativeText)
    }
}

final class CreatureActionRollTests: XCTestCase {
    func testAnAttackWritesItsStatBlockText() {
        let scimitar = CreatureActionRoll(kind: .attack, attackBonus: 4, damage: "1d6 + 2", damageType: "slashing")
        XCTAssertEqual(scimitar.statBlockText,
                       "Melee Weapon Attack: +4 to hit, reach 5 ft., one target. Hit: 5 (1d6 + 2) slashing damage.")

        let bow = CreatureActionRoll(kind: .attack, attackBonus: 4, reach: .ranged, distance: "80/320 ft.",
                                     damage: "1d6 + 2", damageType: "piercing", extraDamage: "2d6", extraDamageType: "poison")
        XCTAssertEqual(bow.statBlockText,
                       "Ranged Weapon Attack: +4 to hit, range 80/320 ft., one target. Hit: 5 (1d6 + 2) piercing damage, plus 7 (2d6) poison damage.")

        let poke = CreatureActionRoll(kind: .attack, attackBonus: 0, damage: "1", damageType: "piercing")
        XCTAssertEqual(poke.statBlockText, "Melee Weapon Attack: +0 to hit, reach 5 ft., one target. Hit: 1 piercing damage.")
    }

    func testASavingThrowWritesItsStatBlockText() {
        let breath = CreatureActionRoll(kind: .savingThrow, damage: "7d6", damageType: "fire", saveDC: 13, saveAbility: .dex)
        XCTAssertEqual(breath.statBlockText,
                       "The target must make a DC 13 Dexterity saving throw, taking 24 (7d6) fire damage on a failed save, or half as much damage on a successful one.")
        var gaze = breath
        gaze.halfOnSave = false
        gaze.saveAbility = .wis
        XCTAssertTrue(gaze.statBlockText.hasSuffix("fire damage on a failed save."))
        gaze.damage = ""
        XCTAssertEqual(gaze.statBlockText, "The target must make a DC 13 Wisdom saving throw.")
    }

    func testAMultiattackWritesWhatItUses() {
        let roll = CreatureActionRoll(kind: .multiattack, steps: [MultiattackStep(actionName: "Bite", count: 1),
                                                                 MultiattackStep(actionName: "Claw", count: 2)])
        XCTAssertEqual(roll.statBlockText, "It makes 3 attacks: Bite once and Claw twice.")
        XCTAssertEqual(CreatureActionRoll(kind: .multiattack, steps: [MultiattackStep(actionName: "Slam", count: 3)]).statBlockText,
                       "It makes 3 attacks: Slam 3 times.")
    }

    func testTheTextFollowsTheNumbersUntilTheCreatorWritesTheirOwn() {
        var action = CreatureFeature(name: "Bite", description: "")
            .withRoll(CreatureActionRoll(kind: .attack, attackBonus: 3, damage: "1d4", damageType: "piercing"))
        XCTAssertEqual(action.description, "Melee Weapon Attack: +3 to hit, reach 5 ft., one target. Hit: 2 (1d4) piercing damage.")
        XCTAssertTrue(action.textMatchesNumbers)

        var roll = action.roll!
        roll.attackBonus = 5
        action = action.withRoll(roll)
        XCTAssertTrue(action.description.contains("+5 to hit"), "rewritten while it still matched")

        action.description += " The target is knocked prone."
        XCTAssertFalse(action.textMatchesNumbers)
        roll.attackBonus = 6
        action = action.withRoll(roll)
        XCTAssertTrue(action.description.hasSuffix("knocked prone."), "the creator's text is kept")
        XCTAssertFalse(action.textMatchesNumbers)
        XCTAssertTrue(action.rewritingText().description.contains("+6 to hit"))
        XCTAssertTrue(action.rewritingText().textMatchesNumbers)

        let other = CreatureFeature(name: "Shriek", description: "It shrieks.").withRoll(.starter(.other))
        XCTAssertEqual(other.description, "It shrieks.")
        XCTAssertTrue(other.textMatchesNumbers)
        // Switching an attack to Other keeps its text for the creator to change.
        XCTAssertEqual(action.rewritingText().withRoll(.starter(.other)).description, action.rewritingText().description)
    }

    func testSetUpActionsBecomeButtons() throws {
        let scimitar = CreatureFeature(name: "Scimitar", description: "Swings.",
                                       roll: CreatureActionRoll(kind: .attack, attackBonus: 4, damage: "1d6 + 2", damageType: "slashing",
                                                                extraDamage: "1d4", extraDamageType: "fire"))
        let breath = CreatureFeature(name: "Breath", description: "Breathes.",
                                     roll: CreatureActionRoll(kind: .savingThrow, damage: "2d6", damageType: "cold", saveDC: 12, saveAbility: .con))
        let scare = CreatureFeature(name: "Scare", description: "Boo.",
                                    roll: CreatureActionRoll(kind: .savingThrow, damage: "", saveDC: 10, saveAbility: .wis))
        let multi = CreatureFeature(name: "Multiattack", description: "",
                                    roll: CreatureActionRoll(kind: .multiattack, steps: [MultiattackStep(actionName: "Scimitar", count: 2)]))
        let creature = Creature(id: "custom-x", name: "X", size: .medium, type: .humanoid, actions: [multi, scimitar, breath, scare])

        let options = creature.attackOptions
        XCTAssertEqual(options.map(\.name), ["Scimitar", "Breath"], "multiattacks and saves with nothing to roll aren't buttons")
        XCTAssertEqual(options[0].attackBonus, 4)
        XCTAssertEqual(options[0].damage, DamageDice(terms: [.init(count: 1, sides: 6), .init(count: 1, sides: 4)], bonus: 2))
        XCTAssertEqual(options[0].damageType, "slashing + fire")
        XCTAssertNil(options[1].attackBonus)
        XCTAssertEqual(options[1].saveText, "DC 12 Constitution")
        XCTAssertEqual(options[1].notes, ["Half damage on a successful save"])

        let multiattack = try XCTUnwrap(creature.multiattacks.first)
        XCTAssertEqual(multiattack.attacks.map(\.name), ["Scimitar", "Scimitar"])
        XCTAssertEqual(multiattack.summary, "Scimitar × 2")
    }

    func testAMultiattackRollsEveryAttackWithItsOwnMode() {
        let bite = AttackOption(id: "b", name: "Bite", attackBonus: 5, damage: DamageDice(count: 1, sides: 8), damageType: "piercing")
        let claw = AttackOption(id: "c", name: "Claw", attackBonus: 5, damage: DamageDice(count: 1, sides: 4), damageType: "slashing")
        let multi = CreatureMultiattack(id: "m", name: "Multiattack", attacks: [bite, claw, claw])
        XCTAssertEqual(multi.summary, "Bite, Claw × 2")
        // Bite with advantage (2 d20s), then two normal claws.
        let results = multi.roll(modes: [.advantage, .normal, .normal], using: .sequence([4, 15, 6, 12, 3, 2, 1]))
        XCTAssertEqual(results.map(\.attack.name), ["Bite", "Claw", "Claw"])
        XCTAssertEqual(results[0].toHit?.total, 20, "advantage keeps the 15")
        XCTAssertEqual(results[0].damage?.total, 6)
        XCTAssertEqual(results[1].toHit?.total, 17)
        XCTAssertEqual(results[1].damage?.total, 3)
        XCTAssertEqual(results[2].toHit?.total, 7)
        let text = CreatureMultiattack.chatText(results, characterName: "Wolf 1")
        XCTAssertTrue(text.hasPrefix("⚔️ Wolf 1 uses Multiattack\n\n⚔️ Wolf 1 attacks with Bite"), text)
        XCTAssertEqual(text.components(separatedBy: "attacks with").count, 4)
    }

    func testSetUpActionsAreSavedAndChecked() throws {
        let attack = CreatureFeature(name: " Bite ", description: "",
                                     roll: CreatureActionRoll(kind: .attack, damage: " 1d6 ", damageType: " Piercing "))
        var creature = Creature(id: "custom-x", name: "X", size: .medium, type: .beast, actions: [attack])
        let saved = try CreatureValidator.validated(creature)
        XCTAssertEqual(saved.actions[0].roll?.damage, "1d6")
        XCTAssertEqual(saved.actions[0].roll?.damageType, "piercing")
        let decoded = try JSONDecoder().decode(Creature.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(decoded.actions, saved.actions)

        creature.actions[0].roll?.damage = "lots"
        XCTAssertThrowsError(try CreatureValidator.validated(creature)) {
            XCTAssertEqual($0 as? CreatureValidationError, .unreadableDamage(action: "Bite"))
        }
        creature.actions[0].roll?.damage = "1d6"
        creature.actions[0].roll?.attackBonus = 40
        XCTAssertThrowsError(try CreatureValidator.validated(creature)) {
            XCTAssertEqual($0 as? CreatureValidationError, .actionNumbersOutOfRange(action: "Bite"))
        }
        creature.actions[0].roll?.attackBonus = 4

        creature.actions.append(CreatureFeature(name: "Multiattack", description: "", roll: .starter(.multiattack)))
        XCTAssertThrowsError(try CreatureValidator.validated(creature)) {
            XCTAssertEqual($0 as? CreatureValidationError, .emptyMultiattack(action: "Multiattack"))
        }
        creature.actions[1].roll?.steps = [MultiattackStep(actionName: "Tail", count: 2)]
        XCTAssertThrowsError(try CreatureValidator.validated(creature)) {
            XCTAssertEqual($0 as? CreatureValidationError, .unknownMultiattackAction(action: "Multiattack", uses: "Tail"))
        }
        creature.actions[1].roll?.steps = [MultiattackStep(actionName: "bite", count: 2), MultiattackStep(actionName: "Bite", count: 0)]
        XCTAssertEqual(try CreatureValidator.validated(creature).actions[1].roll?.steps.count, 1, "unused steps are dropped")

        let errors: [CreatureValidationError] = [.initiativeOutOfRange, .unreadableDamage(action: "A"),
                                                 .actionNumbersOutOfRange(action: "A"), .emptyMultiattack(action: "A"),
                                                 .unknownMultiattackAction(action: "A", uses: "B")]
        XCTAssertTrue(errors.allSatisfy { !($0.errorDescription ?? "").isEmpty })
    }

    func testOldActionsWithoutNumbersStillLoad() throws {
        let json = #"{"name":"Bite","description":"Melee Weapon Attack: +4 to hit, reach 5 ft., one target. Hit: 5 (1d6 + 2) piercing damage."}"#
        let feature = try JSONDecoder().decode(CreatureFeature.self, from: Data(json.utf8))
        XCTAssertNil(feature.roll)
        // A roll saved by a later version with fields this one doesn't know, or missing some, still loads.
        let partial = #"{"name":"Bite","description":"","roll":{"kind":"attack","attackBonus":3,"damage":"1d4","newThing":1}}"#
        let later = try JSONDecoder().decode(CreatureFeature.self, from: Data(partial.utf8))
        XCTAssertEqual(later.roll?.attackBonus, 3)
        XCTAssertEqual(later.roll?.reach, .melee)
        XCTAssertEqual(later.roll?.saveDC, 12)
    }

    func testANewCreatureStartsWithAClubButton() throws {
        let creature = Creature.newCustom()
        XCTAssertEqual(creature.actions.first?.description,
                       "Melee Weapon Attack: +2 to hit, reach 5 ft., one target. Hit: 2 (1d4) bludgeoning damage.")
        XCTAssertEqual(creature.attackOptions.first?.attackBonus, 2)
    }
}

final class BuiltInActionReadingTests: XCTestCase {
    private let names = ["Multiattack", "Bite", "Claw", "Tail", "Scimitar", "Dagger", "Tentacle", "Chains", "Hooves", "Pike"]

    private func steps(_ text: String, _ names: [String]? = nil) -> [String]? {
        CreatureActionRoll.multiattackSteps(in: text, actionNames: names ?? self.names)?.map { "\($0.actionName) \($0.count)" }
    }

    func testReadsMultiattackText() {
        XCTAssertEqual(steps("The dragon can use its Frightful Presence. It then makes three attacks: one with its bite and two with its claws."),
                       ["Bite 1", "Claw 2"])
        XCTAssertEqual(steps("The aboleth makes three tentacle attacks."), ["Tentacle 3"])
        XCTAssertEqual(steps("The devil makes two attacks with its chains."), ["Chains 2"])
        XCTAssertEqual(steps("The captain makes three melee attacks: two with its scimitar and one with its dagger. Or the captain makes two ranged attacks with its daggers."),
                       ["Scimitar 2", "Dagger 1"])
        XCTAssertEqual(steps("The centaur makes two attacks: one with its pike and one with its hooves or two with its longbow."),
                       ["Pike 1", "Hooves 1"])
        XCTAssertEqual(steps("The chimera makes three attacks: one with its bite, one with its tail, and one with its claws."),
                       ["Bite 1", "Tail 1", "Claw 1"])
    }

    func testMultiattackTextThatDoesntMatchIsLeftAlone() {
        XCTAssertNil(steps("The armor makes two melee attacks."), "doesn't say which attacks")
        XCTAssertNil(steps("The behir makes two attacks: one with its bite and one to constrict."), "the counts don't add up")
        XCTAssertNil(steps("The golem makes two slam attacks."), "no Slam action")
        XCTAssertNil(steps("It roars."))
    }

    func testBuiltInCreaturesGetMultiattackButtons() throws {
        let creatures = try SRDCreatures.load()
        let red = try XCTUnwrap(creatures.first { $0.id == "adult-red-dragon" })
        XCTAssertEqual(red.multiattacks.first?.summary, "Bite, Claw × 2")
        let withButtons = creatures.filter { !$0.multiattacks.isEmpty }
        XCTAssertGreaterThan(withButtons.count, 80, "most SRD multiattacks are read")
        let goblin = try XCTUnwrap(creatures.first { $0.id == "goblin" })
        XCTAssertEqual(goblin.multiattacks, [])
        XCTAssertEqual(goblin.initiativeBonus, 2)
    }

    func testBuiltInActionsFillInTheForm() throws {
        let creatures = try SRDCreatures.load()
        let goblin = try XCTUnwrap(creatures.first { $0.id == "goblin" })
        let names = goblin.actions.map(\.name)
        let scimitar = CreatureActionRoll(reading: goblin.actions[0], actionNames: names)
        XCTAssertEqual(scimitar.kind, .attack)
        XCTAssertEqual(scimitar.attackBonus, 4)
        XCTAssertEqual(scimitar.reach, .melee)
        XCTAssertEqual(scimitar.distance, "5 ft.")
        XCTAssertEqual(scimitar.target, "one target")
        XCTAssertEqual(scimitar.damage, "1d6 + 2")
        XCTAssertEqual(scimitar.damageType, "slashing")
        XCTAssertEqual(scimitar.statBlockText, goblin.actions[0].description, "the goblin's scimitar reads back the same")

        let bow = CreatureActionRoll(reading: goblin.actions[1], actionNames: names)
        XCTAssertEqual(bow.reach, .ranged)
        XCTAssertEqual(bow.distance, "80/320 ft.")

        let red = try XCTUnwrap(creatures.first { $0.id == "adult-red-dragon" })
        let redNames = red.actions.map(\.name)
        let breath = try XCTUnwrap(red.actions.first { $0.name.hasPrefix("Fire Breath") })
        let fire = CreatureActionRoll(reading: breath, actionNames: redNames)
        XCTAssertEqual(fire.kind, .savingThrow)
        XCTAssertEqual(fire.saveDC, 21)
        XCTAssertEqual(fire.saveAbility, .dex)
        XCTAssertTrue(fire.halfOnSave)
        XCTAssertEqual(fire.damage, "18d6")
        let multi = CreatureActionRoll(reading: red.actions[0], actionNames: redNames)
        XCTAssertEqual(multi.kind, .multiattack)
        XCTAssertEqual(multi.steps.map(\.actionName), ["Bite", "Claw"])
        let presence = try XCTUnwrap(red.actions.first { $0.name == "Frightful Presence" })
        XCTAssertEqual(CreatureActionRoll(reading: presence, actionNames: redNames).kind, .other)

        // Every built-in creature can be opened in the form and saved, and saving it untouched changes nothing.
        for creature in creatures {
            let inForm = creature.withActionNumbersFilledIn()
            XCTAssertNoThrow(try CreatureValidator.validated(inForm), creature.name)
            XCTAssertEqual(inForm.droppingUntouchedActionNumbers(original: creature), creature, creature.name)
            XCTAssertEqual(inForm.attackOptions.map(\.name), creature.attackOptions.map(\.name), creature.name)
        }
    }

    func testChangingOneBuiltInActionKeepsOnlyThatOnesNumbers() throws {
        let goblin = try XCTUnwrap(try SRDCreatures.load().first { $0.id == "goblin" })
        var inForm = goblin.withActionNumbersFilledIn()
        var roll = try XCTUnwrap(inForm.actions[0].roll)
        roll.attackBonus = 6
        inForm.actions[0] = inForm.actions[0].withRoll(roll)
        let saved = inForm.droppingUntouchedActionNumbers(original: goblin)
        XCTAssertEqual(saved.actions[0].roll?.attackBonus, 6)
        XCTAssertTrue(saved.actions[0].description.contains("+6 to hit"), "its text matched, so it was rewritten")
        XCTAssertNil(saved.actions[1].roll, "the shortbow is untouched")
        XCTAssertEqual(saved.attackOptions.first?.attackBonus, 6)
        XCTAssertNil(goblin.droppingUntouchedActionNumbers(original: nil).actions[0].roll)
    }
}
