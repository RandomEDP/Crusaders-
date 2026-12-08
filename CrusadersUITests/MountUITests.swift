import XCTest

/// The creator makes a mount in Library > Custom creatures, then as DM gives it to the group from the Mounts tab, adds XP to fill its gauge, hands control to a player and
/// takes it back.
final class MountUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication.forTesting()
        // You're "Dana", DM of "Test Table" with one player, Sam (Thorin), and the Library's creator.
        app.launchArguments = ["-resetCharacters", "-dmTestCampaign", "-creatorMode"]
        app.launch()
    }

    /// Library > Custom creatures > New mount: a mount called `name` with the default levels.
    private func makeMountInLibrary(_ name: String) {
        app.buttons["home.library"].tap()
        let custom = app.buttons["library.customCreatures"]
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        custom.tap()
        let add = app.buttons["customCreatures.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let newMount = app.buttons["New mount"]
        XCTAssertTrue(newMount.waitForExistence(timeout: 5))
        newMount.tap()

        let field = app.textFields["creatureEditor.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["creatureEditor.save"].tap()
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: field)
        wait(for: [closed], timeout: 5)

        // It's listed under Mounts, not in a category.
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Mounts"].exists)
    }

    private func openTestTableMounts() {
        let campaigns = app.buttons["home.campaigns"]
        for _ in 0..<4 {
            guard !(campaigns.exists && campaigns.isHittable) else { break }
            app.tapBack()
        }
        campaigns.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Test Table")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["Mounts"].tap()
    }

    /// Scrolls the list with short drags (a swipe flings past rows) until `element` is on screen.
    private func scrollTo(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let list = app.collectionViews.firstMatch
        for _ in 0..<12 {
            guard !(element.exists && element.isHittable) else { break }
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            start.press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        }
        XCTAssertTrue(element.exists && element.isHittable, "couldn't scroll to \(element)", file: file, line: line)
    }

    private func waitForLabel(_ element: XCUIElement, containing text: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        let found = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: 8), .completed,
                       "label is \(element.exists ? element.label : "missing")", file: file, line: line)
    }

    func testTheDMGivesAMountAddsXPAndHandsOverControl() {
        makeMountInLibrary("Bramble")
        openTestTableMounts()
        XCTAssertTrue(app.staticTexts["mounts.none"].waitForExistence(timeout: 5))
        app.buttons["mounts.give"].tap()

        // Only the mounts from Library > Custom creatures > Mounts are offered.
        let choice = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "giveMount.creature.")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        XCTAssertTrue(choice.label.hasPrefix("Bramble"), choice.label)
        choice.tap()
        let save = app.buttons["mountForm.save"]
        scrollTo(save)
        save.tap()

        let row = app.buttons["mounts.row.Bramble"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("The DM controls it"), row.label)
        row.tap()

        let hp = app.staticTexts["mount.hp"]
        XCTAssertTrue(hp.waitForExistence(timeout: 5))
        XCTAssertEqual(hp.label, "13 / 13 HP")

        // XP fills the gauge toward level 3.
        let addXP = app.buttons["mount.addXP"]
        scrollTo(addXP)
        addXP.tap()
        let field = app.textFields["numberEntry.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("400")
        app.buttons["numberEntry.save"].tap()
        waitForLabel(app.staticTexts["mount.xp"], containing: "400 / 900 XP to level 3")

        // Hand control to Thorin, then take it back.
        let giveControl = app.buttons["mount.giveControl.Thorin"]
        scrollTo(giveControl)
        giveControl.tap()
        let takeBack = app.buttons["mount.takeBackControl"]
        XCTAssertTrue(takeBack.waitForExistence(timeout: 5))
        scrollTo(takeBack)
        takeBack.tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: takeBack)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed)

        // Back on the Mounts tab the row shows the level.
        app.tapBack()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Level 2 Bramble"), row.label)
    }

    /// A mount's trait with limited uses: the creator switches them on and sets the number in the form, and the
    /// mount's page counts the uses down. The DM can give one back.
    func testAMountTraitCountsItsUsesPerLongRest() {
        app.buttons["home.library"].tap()
        let custom = app.buttons["library.customCreatures"]
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        custom.tap()
        let add = app.buttons["customCreatures.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let newMount = app.buttons["New mount"]
        XCTAssertTrue(newMount.waitForExistence(timeout: 5))
        newMount.tap()

        let name = app.textFields["creatureEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Thunder\n")
        let newTrait = app.buttons["creatureEditor.traits.new"]
        scrollTo(newTrait)
        newTrait.tap()
        let traitName = app.textFields["creatureEditor.traits.0.name"]
        scrollTo(traitName)
        traitName.tap()
        traitName.typeText("Stampede")
        app.buttons["keyboard.done"].tap()
        // Limited uses: switch it on (1 use), then up to 2. A long rest gives back all of them unless set lower.
        let limited = app.switches["creatureEditor.traits.0.uses.limited"]
        scrollTo(limited)
        app.setToggle(limited, on: true)
        let increment = app.buttons["creatureEditor.traits.0.uses.count-Increment"]
        scrollTo(increment)
        increment.tap()
        XCTAssertTrue(app.staticTexts["Uses: 2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Shows as (2/Long Rest)"].exists)
        app.buttons["creatureEditor.save"].tap()
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: name)
        wait(for: [closed], timeout: 5)

        openTestTableMounts()
        app.buttons["mounts.give"].tap()
        let choice = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "giveMount.creature.")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
        let save = app.buttons["mountForm.save"]
        scrollTo(save)
        save.tap()
        let row = app.buttons["mounts.row.Thunder"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()

        // The uses section is below the fold, and the list only makes rows once they're scrolled to.
        XCTAssertTrue(app.staticTexts["mount.hp"].waitForExistence(timeout: 5))
        let use = app.buttons["mount.use.Stampede"]
        scrollTo(use)
        let left = app.staticTexts["mount.usesLeft.Stampede"]
        XCTAssertEqual(left.label, "2 of 2 left")
        use.tap()
        waitForLabel(left, containing: "1 of 2 left")
        use.tap()
        waitForLabel(left, containing: "0 of 2 left")
        let usedUp = expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: use)
        XCTAssertEqual(XCTWaiter.wait(for: [usedUp], timeout: 8), .completed)

        // The DM gives one back.
        app.buttons["mount.giveBackUse.Stampede"].tap()
        waitForLabel(left, containing: "1 of 2 left")
    }
}
