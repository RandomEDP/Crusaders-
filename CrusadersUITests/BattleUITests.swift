import XCTest

/// The DM plans a session's fight, starts it, types in a player's initiative, runs turns, rolls a creature's
/// attack and flips between the battle and the chat.
final class BattleUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication.forTesting()
        // You're "Dana", DM of "Test Table" with one player, Sam (Thorin).
        app.launchArguments = ["-resetCharacters", "-dmTestCampaign"]
        app.launch()
        app.buttons["home.campaigns"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Test Table")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["Combat"].tap()
    }

    /// Scrolls the list with short drags (a swipe flings past rows) until `element` is on screen.
    private func scrollTo(_ element: XCUIElement, upwards: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let list = app.collectionViews.firstMatch
        let (from, to) = upwards ? (0.4, 0.75) : (0.75, 0.35)
        for _ in 0..<12 {
            guard !(element.exists && element.isHittable) else { break }
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            start.press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
        }
        XCTAssertTrue(element.exists && element.isHittable, "couldn't scroll to \(element)", file: file, line: line)
    }

    /// Scrolls `element` to the middle of the screen, clear of the floating header and the Next turn bar,
    /// which can sit over a row the list still calls hittable, then taps it.
    private func tapInMiddle(_ element: XCUIElement, upwards: Bool = false,
                             file: StaticString = #filePath, line: UInt = #line) {
        scrollTo(element, upwards: upwards, file: file, line: line)
        let screen = app.windows.firstMatch.frame
        for _ in 0..<6 {
            let middle = element.frame.midY
            if middle < screen.minY + screen.height * 0.35 {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6)))
            } else if middle > screen.minY + screen.height * 0.65 {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45)))
            } else {
                break
            }
        }
        element.tap()
    }

    private func enterName(_ name: String) {
        let field = app.textFields["nameEntry.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["nameEntry.save"].tap()
    }

    private var corner: XCUIElement { app.buttons["initiative.corner"] }

    private func waitForCorner(containing text: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        let found = expectation(for: predicate, evaluatedWith: corner)
        XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: 8), .completed,
                       "corner says \(corner.exists ? corner.label : "nothing")", file: file, line: line)
    }

    /// Battle folder "Session 1" with fight "Ambush" and one goblin, then Start fight.
    private func planAndStartAnAmbush() {
        let folders = app.buttons["combat.battleFolders"]
        scrollTo(folders)
        folders.tap()

        app.buttons["battles.newFolder"].tap()
        enterName("Session 1")
        let folder = app.buttons["battles.folder.Session 1"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.tap()

        app.buttons["battleFolder.newEncounter"].tap()
        enterName("Ambush")
        let add = app.buttons["battleFolder.addCreatures.Ambush"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()

        let search = app.searchField()
        search.tap()
        search.typeText("Goblin")
        let goblin = app.buttons["creaturePicker.creature.goblin"]
        XCTAssertTrue(goblin.waitForExistence(timeout: 5))
        goblin.tap()
        XCTAssertTrue(app.staticTexts["creaturePicker.added"].waitForExistence(timeout: 5))
        app.buttons["creaturePicker.finish"].tap()

        let creature = app.descendants(matching: .any)["battleFolder.creature"]
        XCTAssertTrue(creature.waitForExistence(timeout: 5))
        XCTAssertTrue(creature.label.contains("Goblin"), creature.label)

        let start = app.buttons["battleFolder.start.Ambush"]
        scrollTo(start)
        start.tap()
    }

    func testTheDMRunsAFightWithInitiativeInTheCorner() {
        planAndStartAnAmbush()

        // The goblin rolled; Thorin's player hasn't yet.
        XCTAssertTrue(corner.waitForExistence(timeout: 5))
        waitForCorner(containing: "Goblin (now)")
        XCTAssertTrue(corner.label.contains("Waiting for Thorin"), corner.label)

        // Sam rolled real dice and said 25: the DM types it in, and Thorin goes first.
        let typeIn = app.buttons["battle.typeInitiative.ui-test-player"]
        scrollTo(typeIn)
        typeIn.tap()
        let field = app.textFields["numberEntry.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("25")
        app.buttons["numberEntry.save"].tap()
        waitForCorner(containing: "Thorin (now)")
        XCTAssertFalse(corner.label.contains("Waiting"), corner.label)

        app.buttons["battle.nextTurn"].tap()
        waitForCorner(containing: "Goblin (now)")

        // The goblin's turn: one tap on its scimitar (no Normal / Advantage question), no target, rolled in the app.
        tapInMiddle(app.buttons["battle.attack.Scimitar"])
        let noTarget = app.buttons["battle.target.none"]
        XCTAssertTrue(noTarget.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["battle.target.Thorin"].exists, "the party is offered as targets")
        noTarget.tap()
        let inApp = app.buttons["dice.inApp"]
        XCTAssertTrue(inApp.waitForExistence(timeout: 5))
        inApp.tap()
        let roll = app.staticTexts["battle.lastRoll"]
        XCTAssertTrue(roll.waitForExistence(timeout: 5))
        XCTAssertTrue(roll.label.contains("Goblin attacks with Scimitar"), roll.label)

        // One tap over to the chat and back, with the initiative list still in the corner.
        app.buttons["Chat"].tap()
        XCTAssertTrue(app.textFields["chat.field"].waitForExistence(timeout: 5))
        XCTAssertTrue(corner.exists)
        app.buttons["Battle"].tap()
        XCTAssertTrue(app.buttons["battle.nextTurn"].waitForExistence(timeout: 5))

        // Next turn wraps to Thorin in round 2.
        app.buttons["battle.nextTurn"].tap()
        waitForCorner(containing: "round 2")
    }

    private func waitFor(_ element: XCUIElement, labelContaining text: String,
                         file: StaticString = #filePath, line: UInt = #line) {
        let found = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: 8), .completed,
                       "\(element.exists ? element.label : "nothing") doesn't say \(text)", file: file, line: line)
    }

    func testTheCreaturesDropDownChangesHPGivesStatusEffectsAndRolls() {
        planAndStartAnAmbush()
        XCTAssertTrue(corner.waitForExistence(timeout: 5))
        waitForCorner(containing: "Goblin (now)")

        // On its turn the goblin's drop-down is open under its row. −1 takes a hit point straight off.
        let hp = app.staticTexts["battle.creatureHP"]
        scrollTo(hp)
        XCTAssertTrue(hp.label.contains("7 / 7 HP"), hp.label)
        tapInMiddle(app.buttons["battle.creatureMinusOne"])
        waitFor(hp, labelContaining: "6 / 7 HP")

        // Blinded: the chip shows, and its attacks get disadvantage.
        let add = app.buttons["battle.addCondition"]
        scrollTo(add)
        add.tap()
        let blinded = app.buttons["conditionPicker.condition.Blinded"]
        XCTAssertTrue(blinded.waitForExistence(timeout: 5))
        blinded.tap()
        let chip = app.buttons["battle.condition.Blinded"]
        XCTAssertTrue(chip.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["battle.attackModeNote"].exists)

        // The switch above its actions follows the suggestion, so the attack rolls with disadvantage in one tap.
        let modes = app.segmentedControls["battle.rollMode"]
        scrollTo(modes)
        XCTAssertTrue(modes.buttons["Disadvantage"].isSelected)
        XCTAssertTrue(modes.buttons["Advantage"].exists, "advantage can still be picked")

        // At Thorin: the app doesn't know his AC (his phone never reported it), so the DM calls it.
        tapInMiddle(app.buttons["battle.attack.Scimitar"])
        let thorin = app.buttons["battle.target.Thorin"]
        XCTAssertTrue(thorin.waitForExistence(timeout: 5))
        thorin.tap()
        let inApp = app.buttons["dice.inApp"]
        XCTAssertTrue(inApp.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Goblin: Scimitar, with disadvantage"].exists)
        inApp.tap()
        let roll = app.staticTexts["battle.lastRoll"]
        let calledHit = app.buttons["battle.calledHit"]
        // A natural 20 or 1 decides it without asking.
        if calledHit.waitForExistence(timeout: 5) { calledHit.tap() }
        XCTAssertTrue(roll.waitForExistence(timeout: 5))
        XCTAssertTrue(roll.label.contains("Goblin attacks with Scimitar"), roll.label)
        XCTAssertTrue(roll.label.contains("Thorin"), roll.label)

        // Tapping the chip takes it off again.
        tapInMiddle(chip, upwards: true)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: chip)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 8), .completed)

        // Tapping the goblin's row closes its drop-down.
        tapInMiddle(app.buttons["battle.order.Goblin"], upwards: true)
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: hp)
        XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 5), .completed)
    }

    func testTheCampaignScreenHasAShortcutBackIntoTheFight() {
        planAndStartAnAmbush()
        XCTAssertTrue(corner.waitForExistence(timeout: 5))
        app.tapBack()
        app.tapBack()
        app.tapBack()

        // Back on the campaign, from the Chat tab the DM gets straight back to the fight.
        let chatTab = app.buttons["Chat"]
        XCTAssertTrue(chatTab.waitForExistence(timeout: 5))
        chatTab.tap()
        let shortcut = app.buttons["campaign.openFight"]
        XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
        shortcut.tap()
        XCTAssertTrue(corner.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["battle.nextTurn"].exists)
    }

    func testTheDMModifiesAnAmbushersHitPointsForThatFightOnly() {
        let folders = app.buttons["combat.battleFolders"]
        scrollTo(folders)
        folders.tap()
        app.buttons["battles.newFolder"].tap()
        enterName("Session 2")
        let folder = app.buttons["battles.folder.Session 2"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.tap()
        app.buttons["battleFolder.newEncounter"].tap()
        enterName("Bandits")
        let add = app.buttons["battleFolder.addCreatures.Bandits"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let search = app.searchField()
        search.tap()
        search.typeText("Goblin")
        let goblin = app.buttons["creaturePicker.creature.goblin"]
        XCTAssertTrue(goblin.waitForExistence(timeout: 5))
        goblin.tap()
        XCTAssertTrue(app.staticTexts["creaturePicker.added"].waitForExistence(timeout: 5))
        app.buttons["creaturePicker.finish"].tap()

        // The party is higher level: 10 more hit points for this goblin, in this fight only.
        let modify = app.buttons["battleFolder.modifyCreature"]
        XCTAssertTrue(modify.waitForExistence(timeout: 5))
        modify.tap()
        let plusTen = app.buttons["modifyCreature.plus10"]
        XCTAssertTrue(plusTen.waitForExistence(timeout: 5))
        plusTen.tap()
        app.buttons["modifyCreature.save"].tap()
        let creature = app.descendants(matching: .any)["battleFolder.creature"]
        waitFor(creature, labelContaining: "17 HP")
        XCTAssertTrue(creature.label.contains("Changed for this fight"), creature.label)

        let start = app.buttons["battleFolder.start.Bandits"]
        scrollTo(start)
        start.tap()
        let hp = app.staticTexts["battle.creatureHP"]
        XCTAssertTrue(hp.waitForExistence(timeout: 8))
        scrollTo(hp)
        XCTAssertTrue(hp.label.contains("17 / 17 HP"), hp.label)

        // And again mid-fight, from its drop-down.
        tapInMiddle(app.buttons["battle.modifyCreature"])
        let field = app.textFields["modifyCreature.hitPoints"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["modifyCreature.plus5"].tap()
        app.buttons["modifyCreature.save"].tap()
        waitFor(hp, labelContaining: "22 / 22 HP")
    }

    func testAlwaysRollInTheAppStopsTheDicePrompt() {
        planAndStartAnAmbush()
        XCTAssertTrue(corner.waitForExistence(timeout: 5))
        waitForCorner(containing: "Goblin (now)")

        tapInMiddle(app.buttons["battle.attack.Scimitar"])
        let noTarget = app.buttons["battle.target.none"]
        XCTAssertTrue(noTarget.waitForExistence(timeout: 5))
        noTarget.tap()
        let always = app.switches["dice.alwaysInApp"]
        XCTAssertTrue(always.waitForExistence(timeout: 5))
        app.setToggle(always, on: true)
        app.buttons["dice.inApp"].tap()
        let roll = app.staticTexts["battle.lastRoll"]
        XCTAssertTrue(roll.waitForExistence(timeout: 5))

        // The next roll goes straight into the box.
        app.buttons["battle.clearRoll"].tap()
        tapInMiddle(app.buttons["battle.attack.Scimitar"])
        XCTAssertTrue(noTarget.waitForExistence(timeout: 5))
        noTarget.tap()
        XCTAssertTrue(roll.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["dice.inApp"].exists)
    }
}
