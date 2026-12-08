import XCTest

/// End-to-end play-throughs: one long, realistic run per role, the way a person uses the app on the night,
/// going from screen to screen without relaunching. Each feature also has its own shorter UI test; these
/// catch the seams between them (a roll made from a sheet opened inside a campaign landing in that
/// campaign's chat, a creature made in the Library turning up in a fight, and so on).
///
/// Only one phone can be simulated, so the player plays the sample campaign and the DM plays "Test Table"
/// (`-dmTestCampaign`). The two-phone version of the same evening is `PlaySessionTests` in the unit tests.
final class PlayThroughUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication.forTesting()
    }

    // MARK: - The player's evening

    func testAPlayersEvening() {
        app.launchArguments = ["-resetCharacters", "-inMemoryCampaigns"]
        app.launch()

        // Make a character and level them up to 2.
        app.buttons["home.characters"].tap()
        XCTAssertTrue(app.navigationBars["Characters"].waitForExistence(timeout: 10))
        app.buttons["characters.add"].tap()
        type("Mira", into: app.textFields["newCharacter.name"])
        app.buttons["newCharacter.create"].tap()
        let row = button(labelBeginningWith: "Mira")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.navigationBars["Mira"].waitForExistence(timeout: 5))
        app.buttons["sheet.addXP"].tap()
        type("300", into: app.textFields["xp.amount"])
        app.buttons["xp.submit"].tap()
        XCTAssertTrue(app.staticTexts["levelUp.title"].waitForExistence(timeout: 10))
        app.buttons["levelUp.done"].tap()
        XCTAssertTrue(app.staticTexts["Level 2 Human Fighter"].waitForExistence(timeout: 5))

        // Join the sample campaign with her.
        goHome()
        app.buttons["home.campaigns"].tap()
        XCTAssertTrue(app.navigationBars["Campaigns"].waitForExistence(timeout: 5))
        app.buttons["campaigns.add"].tap()
        tap(app.buttons["Join campaign"])
        type("123456", into: app.textFields["campaignForm.field"])
        type("Sam", into: app.textFields["campaignForm.yourName"])
        let character = app.buttons["campaignForm.character"].firstMatch
        XCTAssertTrue(character.waitForExistence(timeout: 5))
        XCTAssertTrue(character.label.hasPrefix("Mira"), character.label)
        app.buttons["campaignForm.submit"].tap()

        let campaign = button(labelBeginningWith: "The Sunken Citadel")
        XCTAssertTrue(campaign.waitForExistence(timeout: 10))
        XCTAssertTrue(campaign.label.contains("Player"), campaign.label)
        campaign.tap()

        // Party: the DM, the other player and Mira, at the level she is now.
        XCTAssertTrue(app.staticTexts["Sample DM"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(labelContaining: "Mira, Level 2").exists, "the party shows the character's current level")

        // Inventory: nothing yet. Open her sheet from here and attack with real dice.
        tap(app.buttons["Inventory"])
        XCTAssertTrue(app.staticTexts["No items yet."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["inventory.add"].exists, "only the DM adds items")
        tap(app.buttons["inventory.sheet"])
        XCTAssertTrue(app.navigationBars["Mira"].waitForExistence(timeout: 5))
        let attack = app.buttons["attack.roll.Unarmed strike"]
        scrollTo(attack)
        attack.tap()
        tap(app.buttons["Roll"])
        tap(app.buttons["dice.atTable"])
        let instruction = app.staticTexts["dice.instruction"]
        XCTAssertTrue(instruction.waitForExistence(timeout: 5))
        XCTAssertTrue(instruction.label.hasPrefix("Roll 1d20"), instruction.label)
        type("14", into: app.textFields["dice.entry.0"])
        app.buttons["dice.next"].tap()
        let message = app.staticTexts["dialog.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(message.label.contains("Mira attacks with Unarmed strike"), message.label)
        XCTAssertTrue(message.label.contains("Rolled at the table"), message.label)
        XCTAssertTrue(app.staticTexts["Posted in The Sunken Citadel"].exists, "a sheet opened from a campaign posts there")
        app.buttons["dialog.done"].tap()

        // Chat: the roll is in the party chat, under the DM's welcome. Mira says hello.
        app.tapBack()
        tap(app.buttons["Chat"])
        tap(app.buttons["chat.channel.party"])
        XCTAssertTrue(element(labelContaining: "Welcome to the Sunken Citadel").waitForExistence(timeout: 5))
        XCTAssertTrue(element(labelContaining: "Mira attacks with Unarmed strike").waitForExistence(timeout: 5))
        sendChat("Ready when you are!")
        XCTAssertTrue(app.staticTexts["Ready when you are!"].waitForExistence(timeout: 5))
        app.tapBack()

        // Her private chat with the DM says who can read it.
        let whisper = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.channel.whisper-")).firstMatch
        XCTAssertTrue(whisper.waitForExistence(timeout: 5))
        whisper.tap()
        XCTAssertTrue(element(labelContaining: "Only you and the Dungeon Master can read this").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chat.narrate"].exists, "only the DM narrates")
        app.tapBack()

        // Combat: her own hit points and AC; no DM controls.
        tap(app.buttons["Combat"])
        XCTAssertTrue(app.staticTexts["combat.round"].waitForExistence(timeout: 5))
        let hp = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "combat.hp.")).firstMatch
        XCTAssertTrue(hp.waitForExistence(timeout: 5))
        XCTAssertTrue(hp.label.contains("HP · AC"), hp.label)
        XCTAssertFalse(app.buttons["combat.nextRound"].exists)
        XCTAssertFalse(app.buttons["combat.battleFolders"].exists)
    }

    // MARK: - The DM's evening

    func testADungeonMastersEvening() {
        // You're Dana, DM of "Test Table" with one player, Sam (Thorin), and you can add Library creatures.
        app.launchArguments = ["-resetCharacters", "-dmTestCampaign", "-creatorMode"]
        app.launch()

        // Before the session: add a homebrew creature to the Library.
        app.buttons["home.library"].tap()
        tap(app.buttons["library.customCreatures"])
        XCTAssertTrue(app.navigationBars["Custom creatures"].waitForExistence(timeout: 5))
        tap(app.buttons["customCreatures.add"])
        tap(app.buttons["New creature"])
        type("Ember Imp", into: app.textFields["creatureEditor.name"])
        app.buttons["creatureEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["Custom creatures"].waitForExistence(timeout: 5))
        goHome()

        // Open the campaign.
        app.buttons["home.campaigns"].tap()
        let campaign = button(labelBeginningWith: "Test Table")
        XCTAssertTrue(campaign.waitForExistence(timeout: 5))
        campaign.tap()
        XCTAssertTrue(element(labelContaining: "Thorin, Level 1").waitForExistence(timeout: 5))

        // Inventory: give Thorin a potion and 5 gold.
        tap(app.buttons["Inventory"])
        tap(app.buttons["inventory.add"])
        let search = app.searchField()
        search.tap()
        search.typeText("Potion of healing")
        tap(app.buttons["itemPicker.item.potion-of-healing"])
        XCTAssertTrue(app.staticTexts["inventory.item.potion-of-healing"].waitForExistence(timeout: 5))
        tap(app.buttons["inventory.giveCoins.ui-test-player"])
        type("5", into: app.textFields["coins.amount"])
        app.buttons["coins.apply"].tap()
        // The purse is a Label, so its icon and text can both carry the identifier.
        let purse = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "inventory.purse.ui-test-player", "5 gp"))
            .firstMatch
        XCTAssertTrue(purse.waitForExistence(timeout: 5), "Thorin's purse should show 5 gp")

        // Combat: a trap hits Thorin for 7.
        tap(app.buttons["Combat"])
        let damage = app.buttons["combat.damage.ui-test-player"]
        scrollTo(damage)
        damage.tap()
        type("7", into: app.textFields["combat.amount"])
        app.buttons["combat.apply"].tap()
        XCTAssertTrue(app.staticTexts["7 damage taken"].waitForExistence(timeout: 5))

        // Thorin drinks the potion; Sam rolled 2d4 at the table and got 5, so 7 back.
        // On a short screen the tabs scrolled away with the party list, so bring them back first.
        let inventoryTab = app.buttons["Inventory"]
        if !(inventoryTab.exists && inventoryTab.isHittable) { scrollTo(inventoryTab, upwards: true) }
        tap(inventoryTab)
        tap(app.buttons["inventory.use.potion-of-healing"])
        tap(app.buttons["dice.atTable"])
        let instruction = app.staticTexts["dice.instruction"]
        XCTAssertTrue(instruction.waitForExistence(timeout: 5))
        XCTAssertTrue(instruction.label.hasPrefix("Roll 2d4"), instruction.label)
        type("5", into: app.textFields["dice.entry.0"])
        app.buttons["dice.next"].tap()
        let drunk = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                              object: app.staticTexts["inventory.item.potion-of-healing"])
        XCTAssertEqual(XCTWaiter().wait(for: [drunk], timeout: 5), .completed, "the potion is used up")
        tap(app.buttons["Combat"])
        // The DM's rest buttons above can push Thorin's row below the fold on a short screen, and rows off screen
        // don't exist until scrolled to.
        let healed = app.staticTexts["No damage taken"]
        if !healed.waitForExistence(timeout: 5) { scrollTo(healed) }
        XCTAssertTrue(healed.exists, "healed back to full")

        // Plan the fight: a goblin and the homebrew imp.
        let folders = app.buttons["combat.battleFolders"]
        scrollTo(folders, upwards: true)
        folders.tap()
        tap(app.buttons["battles.newFolder"])
        enterName("Session 1")
        tap(app.buttons["battles.folder.Session 1"])
        tap(app.buttons["battleFolder.newEncounter"])
        enterName("Ambush")
        tap(app.buttons["battleFolder.addCreatures.Ambush"])
        for (query, id) in [("Goblin", "creaturePicker.creature.goblin"), ("Ember", nil)] {
            let field = app.searchField()
            field.tap()
            clear(field)
            field.typeText(query)
            let creature = id.map { app.buttons[$0] }
                ?? app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                    "creaturePicker.creature.", "Ember Imp")).firstMatch
            tap(creature)
            let added = app.staticTexts["creaturePicker.added"]
            XCTAssertTrue(added.waitForExistence(timeout: 5))
            XCTAssertTrue(waitFor(added, labelContaining: query), added.label)
        }
        app.buttons["creaturePicker.finish"].tap()
        let creatures = app.descendants(matching: .any).matching(identifier: "battleFolder.creature")
        XCTAssertTrue(creatures.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(creatures.count, 2)

        // Start it. The creatures roll; Sam says he rolled 25 and the DM types it in.
        let start = app.buttons["battleFolder.start.Ambush"]
        scrollTo(start)
        start.tap()
        let corner = app.buttons["initiative.corner"]
        XCTAssertTrue(corner.waitForExistence(timeout: 5))
        XCTAssertTrue(waitFor(corner, labelContaining: "Waiting for Thorin"), corner.label)
        let typeIn = app.buttons["battle.typeInitiative.ui-test-player"]
        scrollTo(typeIn)
        typeIn.tap()
        type("25", into: app.textFields["numberEntry.field"])
        app.buttons["numberEntry.save"].tap()
        XCTAssertTrue(waitFor(corner, labelContaining: "Thorin (now)"), corner.label)

        // Thorin's turn ends and a creature's begins. The DM knocks it down, the turn moves to the other
        // creature still standing, and the DM knocks that one down too.
        app.buttons["battle.nextTurn"].tap()
        XCTAssertTrue(waitFor(corner, labelNotContaining: "Thorin (now)"), corner.label)
        for _ in 0..<2 {
            let hurt = app.buttons["battle.creatureDamage"]
            scrollTo(hurt)
            hurt.tap()
            let field = app.textFields["numberEntry.field"]
            type("99", into: field)
            app.buttons["numberEntry.save"].tap()
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: field)
            XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 5), .completed)
            // The corner only lists those still standing, so wait for the one just hit to leave it.
            let fewer = NSPredicate(format: "NOT (label CONTAINS %@ AND label CONTAINS %@)", "Goblin", "Ember Imp")
            XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: fewer, object: corner)], timeout: 8),
                           .completed, corner.label)
        }
        let experience = app.staticTexts["battle.experience"]
        scrollTo(experience, upwards: true)
        XCTAssertTrue(experience.label.contains("XP to share"), experience.label)

        // End the fight; the folder stays for next time.
        let end = app.buttons["battle.end"]
        scrollTo(end)
        // Bring the button to the middle of the screen: the battle screen's header floats over the top of the list,
        // and on iPhone Duo the bottom edge (near the hinge) doesn't take taps reliably.
        let screen = app.windows.firstMatch.frame
        for _ in 0..<4 {
            let middle = end.frame.midY
            if middle < screen.minY + screen.height * 0.35 {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6)))
            } else if middle > screen.minY + screen.height * 0.7 {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4)))
            } else {
                break
            }
        }
        end.tap()
        let confirmEnd = app.buttons["battle.confirmEnd"]
        if !confirmEnd.waitForExistence(timeout: 5) {
            // Leave what's on screen in the log, to see why the dialog didn't show.
            print("END FIGHT DEBUG frame=\(end.frame) window=\(screen)\n\(app.debugDescription)")
            end.tap()
        }
        tap(confirmEnd)
        XCTAssertTrue(app.staticTexts["battle.none"].waitForExistence(timeout: 5))

        // Back in the campaign, the DM narrates to Sam alone.
        // The battle screen has its own Battle / Chat switch, so go back until the campaign's tabs show.
        let combatTab = app.buttons["Combat"]
        for _ in 0..<4 {
            guard !(combatTab.exists && combatTab.isHittable) else { break }
            app.tapBack()
        }
        tap(app.buttons["Chat"])
        tap(app.buttons["chat.channel.whisper-ui-test-player"])
        tap(app.buttons["chat.narrate"])
        sendChat("The imp's ashes whisper your name.")
        XCTAssertTrue(app.staticTexts["chat.narration"].waitForExistence(timeout: 5))
    }

    // MARK: - Helpers

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "missing \(element)", file: file, line: line)
        if !element.isHittable { scrollTo(element, file: file, line: line) }
        element.tap()
    }

    private func type(_ text: String, into field: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(field.waitForExistence(timeout: 5), "missing \(field)", file: file, line: line)
        field.tap()
        // A sheet can still be sliding in on a slow simulator, so make sure the field has the keyboard.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 3) { field.tap() }
        field.typeText(text)
    }

    private func clear(_ field: XCUIElement) {
        guard let current = field.value as? String, !current.isEmpty, current != field.placeholderValue else { return }
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
    }

    private func enterName(_ name: String) {
        type(name, into: app.textFields["nameEntry.field"])
        app.buttons["nameEntry.save"].tap()
    }

    private func sendChat(_ text: String) {
        type(text, into: app.textFields["chat.field"])
        app.buttons["chat.send"].tap()
    }

    /// Back to the home screen (on a big display, home is a sidebar that's always showing).
    private func goHome() {
        let home = app.buttons["home.campaigns"]
        for _ in 0..<5 {
            guard !(home.exists && home.isHittable) else { break }
            app.tapBack()
        }
        XCTAssertTrue(home.waitForExistence(timeout: 5))
    }

    /// Short drags rather than swipes, so the list has stopped moving when the element is tapped.
    private func scrollTo(_ element: XCUIElement, upwards: Bool = false,
                          file: StaticString = #filePath, line: UInt = #line) {
        let (start, end): (CGFloat, CGFloat) = upwards ? (0.35, 0.7) : (0.75, 0.4)
        for _ in 0..<20 {
            guard !(element.exists && element.isHittable) else { break }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: end)))
        }
        XCTAssertTrue(element.exists && element.isHittable, "couldn't scroll to \(element)", file: file, line: line)
    }

    private func waitFor(_ element: XCUIElement, labelContaining text: String) -> Bool {
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)
        return XCTWaiter().wait(for: [found], timeout: 8) == .completed
    }

    private func waitFor(_ element: XCUIElement, labelNotContaining text: String) -> Bool {
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "NOT (label CONTAINS %@)", text), object: element)
        return XCTWaiter().wait(for: [found], timeout: 8) == .completed
    }

    private func button(labelBeginningWith text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    private func element(labelContaining text: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }
}
