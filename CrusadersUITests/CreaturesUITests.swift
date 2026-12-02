import XCTest

/// Library > Creatures: type headers, stat blocks, and the creator adding and editing creatures.
final class CreaturesUITests: XCTestCase {
    private func launch(creator: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        if creator { app.launchArguments.append("-creatorMode") }
        app.launch()
        app.buttons["home.library"].tap()
        let creatures = app.buttons["library.creatures"]
        XCTAssertTrue(creatures.waitForExistence(timeout: 5))
        creatures.tap()
        XCTAssertTrue(app.navigationBars["Creatures"].waitForExistence(timeout: 5))
        return app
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
        let app = launch(creator: true)
        let add = app.buttons["creatures.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()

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
        XCTAssertTrue(app.navigationBars["Creatures"].exists)
        search("Ember", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ember Imp")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.navigationBars["Ember Imp"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["creature.edit"].exists)
    }

    /// Swipes the form up until `element` can be tapped.
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<15 where !(element.exists && element.isHittable) {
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
        let app = launch(creator: true)
        let add = app.buttons["creatures.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let name = app.textFields["creatureEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Quickling\n")

        // The initiative modifier sits in Details and starts at the Dexterity modifier (+0).
        let initiative = labelled("Initiative modifier: +0", in: app)
        scrollTo(initiative, in: app)
        XCTAssertTrue(app.staticTexts["Added to its initiative roll in battles. It follows the Dexterity modifier until you change it."].exists)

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
}
