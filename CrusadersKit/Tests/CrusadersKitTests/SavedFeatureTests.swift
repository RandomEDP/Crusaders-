import XCTest
@testable import CrusadersKit

/// The "List" picker in the creature and mount form: traits, actions and reactions already written on the
/// creator's own creatures, searched by name and added to the creature being made.
final class SavedFeatureTests: XCTestCase {
    private let srdGoblin = Creature(id: "goblin", name: "Goblin", size: .small, type: .humanoid,
                                     traits: [CreatureFeature(name: "Nimble Escape", description: "Disengage or Hide as a bonus action.")],
                                     reactions: [CreatureFeature(name: "Parry", description: "Adds 2 to its AC.")])

    /// Leaving `actions` out keeps the Club every new creature starts with.
    private func custom(_ name: String, traits: [CreatureFeature] = [], actions: [CreatureFeature]? = nil,
                        reactions: [CreatureFeature] = [], mount: Bool = false) -> Creature {
        var creature = Creature.newCustom(id: "custom-" + name.lowercased())
        creature.name = name
        creature.traits = traits
        if let actions { creature.actions = actions }
        creature.reactions = reactions
        if mount { creature.mount = .default }
        return creature
    }

    private let packTactics = CreatureFeature(name: "Pack Tactics", description: "Advantage when an ally is within 5 ft.")
    private let keenSmell = CreatureFeature(name: "Keen Smell", description: "Advantage on smell checks.")

    private var bite: CreatureFeature {
        CreatureFeature(name: "Bite", description: "").withRoll(
            CreatureActionRoll(kind: .attack, attackBonus: 4, attackAbility: .str, damage: "1d8 + 2", damageType: "piercing"))
    }

    private func catalog(_ creatures: [Creature]) -> CreatureCatalog {
        CreatureCatalog(baseCreatures: [srdGoblin], entries: creatures)
    }

    // MARK: What the list offers

    func testListOffersFeaturesFromTheCreatorsCreaturesAndMountsOnly() {
        let raptor = custom("Raptor", traits: [packTactics], reactions: [CreatureFeature(name: "Dodge", description: "Steps aside.")])
        let horse = custom("Warhorse", traits: [keenSmell], mount: true)
        // An edited SRD creature is not one the creator made, so its traits aren't offered.
        var editedGoblin = srdGoblin
        editedGoblin.traits.append(CreatureFeature(name: "Sneaky", description: "Hides well."))
        let catalog = catalog([raptor, horse, editedGoblin])

        XCTAssertEqual(catalog.savedFeatures(.trait).map(\.name), ["Keen Smell", "Pack Tactics"])
        XCTAssertEqual(catalog.savedFeatures(.reaction).map(\.name), ["Dodge"])
        XCTAssertEqual(catalog.savedFeatures(.action).map(\.name), ["Club"], "each new creature starts with a Club")
    }

    func testTheSameFeatureOnTwoCreaturesIsListedOnce() {
        let raptor = custom("Raptor", traits: [packTactics])
        let wolf = custom("Wolf", traits: [CreatureFeature(name: " pack tactics ", description: packTactics.description)])
        XCTAssertEqual(catalog([raptor, wolf]).savedFeatures(.trait).count, 1)
    }

    func testSameNameWithDifferentTextIsListedOnceWithTheFullestText() {
        let raptor = custom("Raptor", traits: [packTactics])
        let wolf = custom("Wolf", traits: [CreatureFeature(name: "Pack Tactics", description: "Short.")])
        let listed = catalog([raptor, wolf]).savedFeatures(.trait)
        XCTAssertEqual(listed.map(\.name), ["Pack Tactics"])
        XCTAssertEqual(listed.first?.description, packTactics.description)
    }

    /// Spino's list showed "Battle Trained" three times and both "Mounted combat" and "Mounted Combat".
    func testNamesDifferingOnlyInCaseOrSpacingAreListedOnce() {
        let horse = custom("Warhorse", traits: [CreatureFeature(name: "Battle Trained", description: "Doesn't panic in a fight."),
                                                CreatureFeature(name: "Mounted combat", description: "Rider gets advantage.")], mount: true)
        let pony = custom("Pony", traits: [CreatureFeature(name: "Battle  Trained", description: "Won't bolt."),
                                           CreatureFeature(name: "Mounted Combat", description: "Rider gets advantage on melee attacks.")], mount: true)
        let camel = custom("Camel", traits: [CreatureFeature(name: "battle trained ", description: "Steady when swords are out.")], mount: true)
        let listed = catalog([horse, pony, camel]).savedFeatures(.trait)
        XCTAssertEqual(listed.count, 2)
        XCTAssertEqual(listed.map { $0.name.lowercased() }, ["battle trained", "mounted combat"])
        XCTAssertEqual(listed.last?.description, "Rider gets advantage on melee attacks.")
    }

    func testWhichDuplicateIsKeptDoesNotDependOnLoadOrder() {
        let one = custom("One", traits: [CreatureFeature(name: "Keen Smell", description: "Smells AAA.")])
        let two = custom("Two", traits: [CreatureFeature(name: "keen smell", description: "Smells BBB.")])
        XCTAssertEqual(catalog([one, two]).savedFeatures(.trait), catalog([two, one]).savedFeatures(.trait))
    }

    func testAnActionWithItsRollSetUpBeatsATextOnlyOneOfTheSameName() {
        let plain = CreatureFeature(name: "Bite", description: "")
        let first = custom("First", actions: [plain])
        let second = custom("Second", actions: [bite])
        let actions = catalog([first, second]).savedFeatures(.action)
        XCTAssertEqual(actions.map(\.name), ["Bite"])
        XCTAssertNotNil(actions.first?.roll)
    }

    func testSameNameInTraitsAndReactionsStaysInEach() {
        let raptor = custom("Raptor", traits: [CreatureFeature(name: "Dodge", description: "Hard to hit.")],
                            reactions: [CreatureFeature(name: "Dodge", description: "Steps aside.")])
        XCTAssertEqual(catalog([raptor]).savedFeatures(.trait).map(\.name), ["Dodge"])
        XCTAssertEqual(catalog([raptor]).savedFeatures(.reaction).map(\.name), ["Dodge"])
    }

    func testNamelessFeaturesAreLeftOutAndNamesAreTidied() {
        let raptor = custom("Raptor", traits: [CreatureFeature(name: "   ", description: "Half written."),
                                               CreatureFeature(name: "  Keen Smell ", description: "Smells.")])
        XCTAssertEqual(catalog([raptor]).savedFeatures(.trait).map(\.name), ["Keen Smell"])
    }

    func testListIsAlphabetical() {
        let raptor = custom("Raptor", traits: [packTactics, CreatureFeature(name: "amphibious", description: "Breathes water."), keenSmell])
        XCTAssertEqual(catalog([raptor]).savedFeatures(.trait).map(\.name), ["amphibious", "Keen Smell", "Pack Tactics"])
    }

    func testListIsEmptyBeforeTheCreatorMakesAnything() {
        XCTAssertTrue(catalog([]).savedFeatures(.trait).isEmpty)
        XCTAssertTrue(catalog([]).savedFeatures(.reaction).isEmpty)
        XCTAssertTrue(catalog([]).savedFeatures(.action).isEmpty)
    }

    func testActionsKeepTheirRollAndNonAttackActionsAreListedToo() {
        let carrion = CreatureFeature(name: "Carrion Consumption", description: "It eats and regains 2d6 hit points.")
        let raptor = custom("Raptor", actions: [bite, carrion])
        let actions = catalog([raptor]).savedFeatures(.action)
        XCTAssertEqual(actions.map(\.name), ["Bite", "Carrion Consumption"])
        XCTAssertEqual(actions.first?.roll?.damage, "1d8 + 2")
        XCTAssertNil(actions[1].roll)
    }

    // MARK: Search

    func testSearchMatchesNamesWhateverTheCase() {
        let features = [keenSmell, packTactics]
        XCTAssertEqual(SavedFeatures.filter(features, query: "PACK").map(\.name), ["Pack Tactics"])
        XCTAssertEqual(SavedFeatures.filter(features, query: "  ").map(\.name), ["Keen Smell", "Pack Tactics"])
        XCTAssertEqual(SavedFeatures.filter(features, query: "smell").map(\.name), ["Keen Smell"])
        XCTAssertTrue(SavedFeatures.filter(features, query: "zzz").isEmpty)
    }

    func testSearchDoesNotLookInDescriptions() {
        XCTAssertTrue(SavedFeatures.filter([packTactics], query: "ally").isEmpty)
    }

    // MARK: Adding one

    func testAddingATraitPutsItAtTheEnd() {
        let creature = custom("Alpha", traits: [keenSmell])
        let updated = SavedFeatures.adding(packTactics, as: .trait, to: creature)
        XCTAssertEqual(updated.traits.map(\.name), ["Keen Smell", "Pack Tactics"])
        XCTAssertEqual(updated.traits.last?.description, packTactics.description)
        XCTAssertTrue(SavedFeatures.creature(updated, has: packTactics, as: .trait))
        XCTAssertFalse(SavedFeatures.creature(updated, has: packTactics, as: .reaction))
    }

    func testAddingAReactionPutsItInReactions() {
        let parry = CreatureFeature(name: "Parry", description: "Adds 2 to its AC.")
        let updated = SavedFeatures.adding(parry, as: .reaction, to: custom("Alpha"))
        XCTAssertEqual(updated.reactions.map(\.name), ["Parry"])
        XCTAssertTrue(updated.traits.isEmpty)
    }

    func testAddingAnAttackWorksItsToHitOutFromThisCreature() {
        var strong = custom("Alpha")
        strong.abilities[.str] = 18 // +4, proficiency +2
        let updated = SavedFeatures.adding(bite, as: .action, to: strong)
        let added = updated.actions.last
        XCTAssertEqual(added?.name, "Bite")
        XCTAssertEqual(added?.roll?.attackBonus, 6)
        XCTAssertEqual(added?.roll?.damage, "1d8 + 2")
        XCTAssertTrue(added?.description.contains("+6 to hit") ?? false, added?.description ?? "")
    }

    func testAnAttackWithAToHitSetByHandKeepsIt() {
        var roll = bite.roll!
        roll.attackAbility = nil
        roll.attackBonus = 9
        let updated = SavedFeatures.adding(bite.withRoll(roll), as: .action, to: custom("Alpha"))
        XCTAssertEqual(updated.actions.last?.roll?.attackBonus, 9)
    }

    func testACreatureWithTheNameInAnyCaseAlreadyHasIt() {
        let creature = custom("Alpha", traits: [CreatureFeature(name: "pack  tactics", description: "Other words.")])
        XCTAssertTrue(SavedFeatures.creature(creature, has: packTactics, as: .trait))
    }

    func testAnAddedAttackCountsAsAddedEvenAfterItsToHitChanged() {
        var strong = custom("Alpha")
        strong.abilities[.str] = 18
        let updated = SavedFeatures.adding(bite, as: .action, to: strong)
        // The line now says +6 rather than +4, but it's the same name, so the row still shows as added.
        XCTAssertTrue(SavedFeatures.creature(updated, has: bite, as: .action))
        XCTAssertTrue(SavedFeatures.creature(updated, has: updated.actions.last!, as: .action))
    }

    // MARK: Descriptions

    func testDescriptionShowsTheAttackLineAndItsEffect() {
        var roll = bite.roll!
        roll.onHit = "The target is knocked prone."
        let text = bite.withRoll(roll).pickerDescription
        XCTAssertTrue(text.contains("Melee Weapon Attack"), text)
        XCTAssertTrue(text.hasSuffix("The target is knocked prone."), text)
        XCTAssertEqual(packTactics.pickerDescription, packTactics.description)
        XCTAssertEqual(CreatureFeature(name: "Odd", description: " ").pickerDescription, "No description written.")
    }

    func testKindsNameTheirPartOfTheStatBlock() {
        let creature = custom("Alpha", traits: [keenSmell], reactions: [packTactics])
        XCTAssertEqual(CreatureFeatureKind.trait.features(of: creature), [keenSmell])
        XCTAssertEqual(CreatureFeatureKind.reaction.features(of: creature), [packTactics])
        XCTAssertEqual(CreatureFeatureKind.action.features(of: creature).map(\.name), ["Club"])
        XCTAssertEqual(CreatureFeatureKind.allCases.map(\.pluralTitle), ["Traits", "Actions", "Bonus actions", "Reactions"])
    }
}
