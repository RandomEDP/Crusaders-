import XCTest

/// Library > Creatures and Custom creatures: type headers, stat blocks, the creator adding and editing creatures,
/// and the creator's own categories.
final class CreaturesUITests: XCTestCase {
    private func launch(creator: Bool, custom: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication.forTesting()
        if creator { app.launchArguments.append("-creatorMode") }
        app.launch()
        app.buttons["home.library"].tap()
        let creatures = app.buttons[custom ? "library.customCreatures" : "library.creatures"]
        XCTAssertTrue(creatures.waitForExistence(timeout: 5))
        creatures.tap()
        XCTAssertTrue(app.navigationBars[custom ? "Custom creatures" : "Creatures"].waitForExistence(timeout: 5))
        return app
    }

    /// Opens the + menu on Custom creatures and picks "New creature" or "New category".
    private func addFromMenu(_ choice: String, in app: XCUIApplication) {
        let add = app.buttons["customCreatures.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let item = app.buttons[choice]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
    }

    /// Types a category name into the name sheet and saves it.
    private func enterCategoryName(_ name: String, in app: XCUIApplication) {
        let field = app.textFields["nameEntry.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["nameEntry.save"].tap()
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: field)
        wait(for: [closed], timeout: 5)
    }

    private func search(_ text: String, in app: XCUIApplication) {
        let field = app.searchField()
        field.tap()
        field.typeText(text)
    }

    func testHeadersStartCollapsedAndExpandOnTap() {
        let app = launch(creator: false)
        XCTAssertTrue(app.buttons["creatures.header.aberration"].exists)
        XCTAssertFalse(app.buttons["creature.aboleth"].exists)

        app.buttons["creatures.header.aberration"].tap()
        XCTAssertTrue(app.buttons["creature.aboleth"].waitForExistence(timeout: 5))
    }

    func testPlayerSeesStatBlockButCannotAddOrEdit() {
        let app = launch(creator: false)
        XCTAssertFalse(app.buttons["creatures.add"].exists)
        search("Owlbear", in: app)
        let owlbear = app.buttons["creature.owlbear"]
        XCTAssertTrue(owlbear.waitForExistence(timeout: 5))
        owlbear.tap()

        XCTAssertTrue(app.navigationBars["Owlbear"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["creature.detail.ac"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["creature.detail.hp"].exists)
        XCTAssertFalse(app.buttons["creature.edit"].exists)
    }

    func testCreatorAddsANewCreature() {
        let app = launch(creator: true, custom: true)
        addFromMenu("New creature", in: app)

        let name = app.textFields["creatureEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Ember Imp")
        // The defence fields keep their labels once filled in, and hit points are one flat number.
        XCTAssertTrue(app.staticTexts["Hit points"].exists)
        XCTAssertTrue(app.textFields["creatureEditor.hp"].exists)
        XCTAssertFalse(app.textFields["Hit dice"].exists)
        app.buttons["creatureEditor.save"].tap()

        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: name)
        wait(for: [closed], timeout: 5)
        XCTAssertTrue(app.navigationBars["Custom creatures"].exists)
        search("Ember", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ember Imp")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.navigationBars["Ember Imp"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["creature.edit"].exists)
    }

    /// Swipes the form up until `element` can be tapped.
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<15 {
            guard !(element.exists && element.isHittable) else { break }
            let list = app.collectionViews.firstMatch
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        }
        XCTAssertTrue(element.exists && element.isHittable, "couldn't scroll to \(element)", file: file, line: line)
    }

    /// Whatever element shows `text` (a stepper's label may be on the stepper or on its own text).
    private func labelled(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    func testCreatorFormHasTheInitiativeModifierAndAttackFields() {
        let app = launch(creator: true, custom: true)
        addFromMenu("New creature", in: app)
        let name = app.textFields["creatureEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Quickling\n")

        // The initiative modifier sits in Details and starts at the Dexterity modifier (+0).
        let initiative = labelled("Initiative modifier: +0", in: app)
        scrollTo(initiative, in: app)
        // The list builds rows as they scroll in, so bring the explanation under it on screen too.
        scrollTo(app.staticTexts["Added to its initiative roll in battles. It follows the Dexterity modifier until you change it."], in: app)

        // The starting Club is set up as an attack, with its to-hit bonus and damage as fields.
        let toHit = labelled("To hit: +2", in: app)
        scrollTo(toHit, in: app)
        let damage = app.textFields["creatureEditor.actions.0.damage"]
        scrollTo(damage, in: app)
        XCTAssertEqual(damage.value as? String, "1d4")
        app.buttons["creatureEditor.save"].tap()

        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: name)
        wait(for: [closed], timeout: 5)
        search("Quickling", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Quickling")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let shown = app.descendants(matching: .any)["creature.detail.initiative"]
        XCTAssertTrue(shown.waitForExistence(timeout: 5))
        XCTAssertTrue(shown.label.contains("+0 (Dex)") || (shown.value as? String)?.contains("+0 (Dex)") == true, shown.label)
    }

    /// An attack's damage type is a drop-down of the 13 5e damage types instead of typed text.
    func testCreatorPicksAnAttacksDamageTypeFromADropDown() {
        let app = launch(creator: true, custom: true)
        addFromMenu("New creature", in: app)
        let name = app.textFields["creatureEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Ember Imp\n")

        // The starting Club deals bludgeoning damage; the type is picked, not typed.
        scrollTo(labelled("To hit: +2", in: app), in: app)
        let type = app.buttons["creatureEditor.actions.0.damageType"]
        scrollTo(type, in: app)
        XCTAssertFalse(app.textFields["creatureEditor.actions.0.damageType"].exists)
        XCTAssertTrue(type.label.contains("Bludgeoning") || (type.value as? String)?.contains("Bludgeoning") == true, type.label)
        type.tap()
        let fire = app.buttons["Fire"]
        // A tap that lands while the list is still gliding from the scroll only stops it: tap again.
        if !fire.waitForExistence(timeout: 3) { type.tap() }
        XCTAssertTrue(fire.waitForExistence(timeout: 5))
        // The menu scrolls once it's longer than the screen, so check names near the top: a 5e type and one of
        // Crusaders' own.
        XCTAssertTrue(app.buttons["Acid"].exists)
        XCTAssertTrue(app.buttons["Aqua"].exists)
        fire.tap()
        app.buttons["creatureEditor.save"].tap()

        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: name)
        wait(for: [closed], timeout: 5)
        search("Ember Imp", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ember Imp")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let line = labelled("fire damage", in: app)
        scrollTo(line, in: app)
    }

    /// The small corrections: Done above the keyboard, save proficiency boxes, a minimum range and an on-hit effect
    /// that shows under the attack line instead of replacing it.
    func testCreatorTicksASaveAndGivesAnAttackAMinimumRangeAndAnEffect() {
        let app = launch(creator: true, custom: true)
        addFromMenu("New creature", in: app)
        let name = app.textFields["creatureEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Smilodon")

        // Done above the keyboard puts it away.
        let done = app.buttons["keyboard.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        let keyboardGone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.keyboards.firstMatch)
        wait(for: [keyboardGone], timeout: 5)

        // Constitution 10 (+0) with its box ticked saves at +2.
        let conBox = app.buttons["creatureEditor.saveProficiency.con"]
        scrollTo(conBox, in: app)
        conBox.tap()
        XCTAssertTrue(labelled("Save +2 (proficient)", in: app).waitForExistence(timeout: 5))

        // The Club uses Strength: +0 and proficiency +2.
        scrollTo(labelled("To hit: +2", in: app), in: app)
        let minimum = app.textFields["creatureEditor.actions.0.minimumDistance"]
        scrollTo(minimum, in: app)
        minimum.tap()
        minimum.typeText("10")
        app.buttons["keyboard.done"].tap()
        let closedAgain = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.keyboards.firstMatch)
        wait(for: [closedAgain], timeout: 5)
        let onHit = app.descendants(matching: .any)["creatureEditor.actions.0.onHit"]
        scrollTo(onHit, in: app)
        onHit.tap()
        onHit.typeText("The target bleeds.")
        app.buttons["creatureEditor.save"].tap()

        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: name)
        wait(for: [closed], timeout: 5)
        search("Smilodon", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Smilodon")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.navigationBars["Smilodon"].waitForExistence(timeout: 5))
        let saves = app.descendants(matching: .any)["creature.detail.saves"]
        XCTAssertTrue(saves.waitForExistence(timeout: 5))
        XCTAssertTrue(saves.label.contains("Con +2") || (saves.value as? String)?.contains("Con +2") == true, saves.label)
        // The attack line is still there, with the effect underneath.
        let line = labelled("+2 to hit, reach 5 ft., min 10 ft.", in: app)
        scrollTo(line, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["creature.detail.effect.Club"].exists)
    }

    /// Adding a trait offers New (write it) or List (pick one already written on another creature). The list has
    /// a search at the top, and each row shows the name, a + to add it and an arrow that opens its description.
    func testCreatorPicksATraitFromTheListOfOnesAlreadyWritten() {
        let app = launch(creator: true, custom: true)
        addFromMenu("New creature", in: app)
        let name = app.textFields["creatureEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Raptor\n")

        // New writes a trait as before.
        let newTrait = app.buttons["creatureEditor.traits.new"]
        scrollTo(newTrait, in: app)
        newTrait.tap()
        let traitName = app.textFields["creatureEditor.traits.0.name"]
        scrollTo(traitName, in: app)
        traitName.tap()
        traitName.typeText("Pack Tactics")
        let traitText = app.descendants(matching: .any)["creatureEditor.traits.0.description"]
        traitText.tap()
        traitText.typeText("Advantage when an ally is within 5 ft.")
        app.buttons["keyboard.done"].tap()
        app.buttons["creatureEditor.save"].tap()
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: name)
        wait(for: [closed], timeout: 5)

        // A second creature picks it from the list.
        addFromMenu("New creature", in: app)
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let list = app.buttons["creatureEditor.traits.list"]
        scrollTo(list, in: app)
        list.tap()
        let search = app.textFields["featurePicker.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("pack")
        let expand = app.buttons["featurePicker.expand.Pack Tactics"]
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["featurePicker.description.Pack Tactics"].exists)
        expand.tap()
        XCTAssertTrue(app.staticTexts["Advantage when an ally is within 5 ft."].waitForExistence(timeout: 5))

        // A search that matches nothing says so.
        search.tap()
        search.typeText("zzz")
        XCTAssertTrue(app.descendants(matching: .any)["featurePicker.noMatches"].waitForExistence(timeout: 5))
        app.buttons["featurePicker.clear"].tap()

        let add = app.buttons["featurePicker.add.Pack Tactics"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertEqual(add.label, "Pack Tactics added")
        app.buttons["featurePicker.done"].tap()

        let picked = app.textFields["creatureEditor.traits.0.name"]
        XCTAssertTrue(picked.waitForExistence(timeout: 5))
        XCTAssertEqual(picked.value as? String, "Pack Tactics")

        // Nobody has written a reaction yet, so that list says how to start one.
        let reactions = app.buttons["creatureEditor.reactions.list"]
        scrollTo(reactions, in: app)
        reactions.tap()
        XCTAssertTrue(app.descendants(matching: .any)["featurePicker.empty"].waitForExistence(timeout: 5))
        app.buttons["featurePicker.done"].tap()
    }

    func testCreatorRenamesAnSRDCreature() {
        let app = launch(creator: true)
        search("Goblin", in: app)
        let goblin = app.buttons["creature.goblin"]
        XCTAssertTrue(goblin.waitForExistence(timeout: 5))
        goblin.tap()

        let edit = app.buttons["creature.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        let name = app.textFields["creatureEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        name.typeText(" Chief")
        app.buttons["creatureEditor.save"].tap()

        XCTAssertTrue(app.navigationBars["Goblin Chief"].waitForExistence(timeout: 5))
    }

    // MARK: Custom creatures

    func testCreaturesListHasNoAddButtonAndCustomCreaturesSitBelowIt() {
        continueAfterFailure = false
        let app = XCUIApplication.forTesting()
        app.launchArguments.append("-creatorMode")
        app.launch()
        app.buttons["home.library"].tap()
        let creatures = app.buttons["library.creatures"]
        let custom = app.buttons["library.customCreatures"]
        XCTAssertTrue(creatures.waitForExistence(timeout: 5))
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(custom.frame.minY, creatures.frame.minY)

        creatures.tap()
        XCTAssertTrue(app.navigationBars["Creatures"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["creatures.add"].exists)
    }

    func testPlayerSeesCustomCreaturesReadOnly() {
        let app = launch(creator: false, custom: true)
        XCTAssertFalse(app.buttons["customCreatures.add"].exists)
        XCTAssertTrue(app.staticTexts["No custom creatures yet"].waitForExistence(timeout: 5))
    }

    func testCreatorMakesACategoryAndAddsACreatureToIt() {
        let app = launch(creator: true, custom: true)
        addFromMenu("New category", in: app)
        enterCategoryName("Dinosaurs", in: app)

        // The new, empty category shows open, with a button to add a creature straight into it.
        let header = app.buttons["customCreatures.header.Dinosaurs"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        let addHere = app.buttons["customCreatures.addTo.Dinosaurs"]
        XCTAssertTrue(addHere.waitForExistence(timeout: 5))
        addHere.tap()

        let name = app.textFields["creatureEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Raptor")
        app.buttons["creatureEditor.save"].tap()
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: name)
        wait(for: [closed], timeout: 5)

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Raptor")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let category = app.descendants(matching: .any)["creature.detail.category"]
        XCTAssertTrue(category.waitForExistence(timeout: 5))
        XCTAssertTrue(category.label.contains("Dinosaurs") || (category.value as? String)?.contains("Dinosaurs") == true,
                      category.label)
    }

    func testCreatorRenamesAndDeletesACategory() {
        let app = launch(creator: true, custom: true)
        addFromMenu("New category", in: app)
        enterCategoryName("Dinos", in: app)

        // A new category opens straight away, with its rename and delete buttons inside.
        let header = app.buttons["customCreatures.header.Dinos"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        let rename = app.buttons["customCreatures.rename.Dinos"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.tap()
        let field = app.textFields["nameEntry.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("aurs")
        app.buttons["nameEntry.save"].tap()

        let renamed = app.buttons["customCreatures.header.Dinosaurs"]
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["customCreatures.header.Dinos"].exists)

        // Renaming keeps it open.
        let delete = app.buttons["customCreatures.delete.Dinosaurs"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let confirm = app.buttons["customCreatures.confirmDelete"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: renamed)
        wait(for: [gone], timeout: 5)
    }
}
