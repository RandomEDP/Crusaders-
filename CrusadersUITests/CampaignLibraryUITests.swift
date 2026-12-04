import XCTest

/// The campaign library in a character's profile (maps, creatures, characters, notes) and the DM's "New session".
final class CampaignLibraryUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication.forTesting()
    }

    func testTheDMStartsANewSessionFromTheChat() {
        app.launchArguments = ["-resetCharacters", "-dmTestCampaign"]
        app.launch()
        app.buttons["home.campaigns"].tap()
        let row = campaignRow(named: "Test Table")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let chatTab = app.buttons["Chat"]
        XCTAssertTrue(chatTab.waitForExistence(timeout: 5))
        chatTab.tap()
        let party = app.buttons["chat.channel.party"]
        XCTAssertTrue(party.waitForExistence(timeout: 5))
        party.tap()

        let session = app.descendants(matching: .any)["chat.session"].firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 5))
        XCTAssertTrue(session.label.contains("Session 1"), session.label)
        sendChat("The party rests at the inn.")
        XCTAssertTrue(app.staticTexts["The party rests at the inn."].waitForExistence(timeout: 5))

        app.buttons["chat.newSession"].tap()
        let start = app.buttons["dialog.startSession"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()

        let divider = app.descendants(matching: .any)["chat.sessionDivider"].firstMatch
        XCTAssertTrue(divider.waitForExistence(timeout: 5))
        XCTAssertTrue(divider.label.contains("Session 2"), divider.label)
        let updated = NSPredicate(format: "label CONTAINS %@", "Session 2")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: updated, object: session)], timeout: 5), .completed)
    }

    func testAPlayerKeepsMapsCreaturesAndNotesInTheirCampaignLibrary() {
        app.launchArguments = ["-resetCharacters", "-inMemoryCampaigns"]
        app.launch()
        createCharacter(named: "Thalia")

        // Outside a campaign the character sheet has no campaign library.
        characterRow(named: "Thalia").tap()
        XCTAssertTrue(app.navigationBars["Thalia"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["library.notes"].exists)
        goHome()

        joinSampleCampaign()
        // Players never see the DM library.
        XCTAssertTrue(app.buttons["Inventory"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["dmLibrary.sessions"].exists)
        app.buttons["Inventory"].tap()
        let sheetLink = app.buttons["inventory.sheet"]
        XCTAssertTrue(sheetLink.waitForExistence(timeout: 5))
        sheetLink.tap()

        // Notes: the allowance shows and goes down as words are written.
        let notes = app.buttons["library.notes"]
        scrollUntilHittable(notes)
        notes.tap()
        let wordsLeft = app.descendants(matching: .any)["library.wordsLeft"].firstMatch
        XCTAssertTrue(wordsLeft.waitForExistence(timeout: 5))
        XCTAssertTrue(wordsLeft.label.contains("Session 1"), wordsLeft.label)
        let before = wordsLeft.label
        app.buttons["library.add"].tap()
        type("The duke has a twin sister", into: "libraryEditor.text")
        app.buttons["libraryEditor.save"].tap()
        XCTAssertTrue(element(labelContaining: "The duke has a twin sister").waitForExistence(timeout: 5))
        XCTAssertNotEqual(wordsLeft.label, before)
        app.tapBack()

        // Creatures start empty and are titled by the creature's name.
        let creatures = app.buttons["library.creatures"]
        scrollUntilHittable(creatures)
        creatures.tap()
        XCTAssertTrue(element(labelContaining: "No creatures yet").waitForExistence(timeout: 5))
        app.buttons["library.add"].tap()
        type("Owlbear", into: "libraryEditor.title")
        type("Feathered bear. Do not hug.", into: "libraryEditor.text")
        app.buttons["libraryEditor.save"].tap()
        XCTAssertTrue(element(labelContaining: "Owlbear").waitForExistence(timeout: 5))
        app.tapBack()

        // Maps: more than one, each with kingdoms and settlements.
        let maps = app.buttons["library.maps"]
        scrollUntilHittable(maps)
        maps.tap()
        for title in ["The North", "The Southern Isles"] {
            type(title, into: "maps.newTitle")
            app.buttons["maps.add"].tap()
            XCTAssertTrue(element(labelContaining: title).waitForExistence(timeout: 5))
        }
        XCTAssertEqual(app.buttons.matching(identifier: "maps.row").count, 2)
        app.buttons.matching(identifier: "maps.row").firstMatch.tap()
        let addKingdom = app.buttons["map.add.kingdom"]
        scrollUntilHittable(addKingdom)
        addKingdom.tap()
        type("Varrow", into: "place.name")
        app.buttons["place.save"].tap()
        XCTAssertTrue(element(labelContaining: "Varrow").waitForExistence(timeout: 5))
    }

    func testTheDMKeepsMapsSessionPagesANarrativeAndPlayerNotes() {
        app.launchArguments = ["-resetCharacters", "-dmTestCampaign"]
        app.launch()
        app.buttons["home.campaigns"].tap()
        let row = campaignRow(named: "Test Table")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()

        // Sessions: open the current one and write a notes page in it.
        // The DM library sits below the party list, so it may need scrolling to before it's on screen.
        XCTAssertTrue(app.staticTexts["campaign.code"].waitForExistence(timeout: 5))
        let sessions = app.buttons["dmLibrary.sessions"]
        scrollUntilHittable(sessions)
        XCTAssertTrue(sessions.waitForExistence(timeout: 5))
        sessions.tap()
        XCTAssertTrue(app.buttons["dmSessions.session.2"].waitForExistence(timeout: 5), "the next session is there to plan")
        app.buttons["dmSessions.session.1"].tap()
        app.buttons["dmSession.addPage"].tap()
        type("Prep", into: "dmPage.title")
        type("Goblins wait in the cave", into: "dmPage.text")
        app.buttons["dmPage.save"].tap()
        XCTAssertTrue(element(labelContaining: "Goblins wait in the cave").waitForExistence(timeout: 5))
        app.buttons["dmSession.addPage"].tap()
        type("What happened", into: "dmPage.title")
        type("They fled", into: "dmPage.text")
        app.buttons["dmPage.save"].tap()
        XCTAssertTrue(element(labelContaining: "What happened").waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "dmSession.page").count, 2)
        app.tapBack()
        XCTAssertTrue(element(labelContaining: "2 pages").waitForExistence(timeout: 5))
        app.tapBack()

        // Narrative: a plot thread planned for the next session shows on that session's page.
        let narrative = app.buttons["dmLibrary.narrative"]
        scrollUntilHittable(narrative)
        narrative.tap()
        app.buttons["narrative.addThread"].tap()
        type("The duke's twin", into: "thread.title")
        // With the keyboard still up, the first tap can go to closing the keyboard instead of
        // opening the menu, so tap again until the menu is open.
        let sessionTwo = app.buttons["Session 2"]
        for _ in 0..<3 {
            app.buttons["thread.session"].tap()
            guard !sessionTwo.waitForExistence(timeout: 3) else { break }
        }
        XCTAssertTrue(sessionTwo.waitForExistence(timeout: 2))
        sessionTwo.tap()
        app.buttons["thread.save"].tap()
        XCTAssertTrue(element(labelContaining: "The duke's twin").waitForExistence(timeout: 5))
        app.tapBack()
        scrollUntilHittable(sessions)
        sessions.tap()
        app.buttons["dmSessions.session.2"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["dmSession.thread"].firstMatch.waitForExistence(timeout: 5))
        app.tapBack()
        app.tapBack()

        // Players: a private note about Sam.
        let players = app.buttons["dmLibrary.players"]
        scrollUntilHittable(players)
        players.tap()
        app.buttons["dmPlayers.player.ui-test-player"].tap()
        app.buttons["dmPlayer.addNote"].tap()
        type("Looking for his brother", into: "dmPage.text")
        app.buttons["dmPage.save"].tap()
        XCTAssertTrue(element(labelContaining: "Looking for his brother").waitForExistence(timeout: 5))
        app.tapBack()
        XCTAssertTrue(element(labelContaining: "1 note").waitForExistence(timeout: 5))
        app.tapBack()

        // Maps: the same map screens as a character's library.
        let maps = app.buttons["dmLibrary.maps"]
        scrollUntilHittable(maps)
        maps.tap()
        type("The Realm", into: "maps.newTitle")
        app.buttons["maps.add"].tap()
        XCTAssertTrue(element(labelContaining: "The Realm").waitForExistence(timeout: 5))
        app.buttons.matching(identifier: "maps.row").firstMatch.tap()
        let addSettlement = app.buttons["map.add.settlement"]
        scrollUntilHittable(addSettlement)
        addSettlement.tap()
        type("Oakvale", into: "place.name")
        app.buttons["place.save"].tap()
        XCTAssertTrue(element(labelContaining: "Oakvale").waitForExistence(timeout: 5))
    }

    // MARK: Helpers

    private func joinSampleCampaign() {
        app.buttons["home.campaigns"].tap()
        XCTAssertTrue(app.navigationBars["Campaigns"].waitForExistence(timeout: 5))
        app.buttons["campaigns.add"].tap()
        let join = app.buttons["Join campaign"]
        XCTAssertTrue(join.waitForExistence(timeout: 5))
        join.tap()
        type("123456", into: "campaignForm.field")
        type("Aria", into: "campaignForm.yourName")
        app.buttons["campaignForm.submit"].tap()
        let row = campaignRow(named: "The Sunken Citadel")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
    }

    private func createCharacter(named name: String) {
        app.buttons["home.characters"].tap()
        XCTAssertTrue(app.navigationBars["Characters"].waitForExistence(timeout: 5))
        app.buttons["characters.add"].tap()
        type(name, into: "newCharacter.name")
        app.buttons["newCharacter.create"].tap()
        XCTAssertTrue(characterRow(named: name).waitForExistence(timeout: 5))
    }

    private func goHome() {
        let campaigns = app.buttons["home.campaigns"]
        for _ in 0..<4 {
            guard !(campaigns.exists && campaigns.isHittable) else { break }
            app.tapBack()
        }
        XCTAssertTrue(campaigns.waitForExistence(timeout: 5))
    }

    private func sendChat(_ text: String) {
        type(text, into: "chat.field")
        app.buttons["chat.send"].tap()
    }

    /// Text fields and growing (multi-line) text fields both.
    private func type(_ text: String, into identifier: String) {
        let field = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), identifier)
        scrollUntilHittable(field)
        field.tap()
        field.typeText(text)
    }

    private func scrollUntilHittable(_ element: XCUIElement) {
        // Short drags rather than swipes, so the list doesn't fling past the row.
        for _ in 0..<20 {
            guard !(element.exists && element.isHittable) else { break }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        }
    }

    private func element(labelContaining text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func characterRow(named name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    private func campaignRow(named name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }
}
