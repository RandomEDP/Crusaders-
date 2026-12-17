import XCTest

/// NPCs: the creator makes one in Library > Custom creatures (its own NPCs section), the DM adds it to a fight on
/// the players' side and hands it to a player, and the DM writes NPCs on the Narrative page of their DM library.
final class NPCUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication.forTesting()
        // You're "Dana", DM of "Test Table" with one player, Sam (Thorin), and the Library's creator.
        app.launchArguments = ["-resetCharacters", "-dmTestCampaign", "-creatorMode"]
        app.launch()
    }

    func testTheCreatorMakesAnNPCAndTheDMBringsThemIntoAFightOnThePlayersSide() {
        makeNPCInLibrary("Sir Bram")

        openTestTable()
        app.buttons["Combat"].tap()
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

        // A goblin to fight...
        let addCreatures = app.buttons["battleFolder.addCreatures.Ambush"]
        XCTAssertTrue(addCreatures.waitForExistence(timeout: 5))
        addCreatures.tap()
        let search = app.searchField()
        search.tap()
        search.typeText("Goblin")
        let goblin = app.buttons["creaturePicker.creature.goblin"]
        XCTAssertTrue(goblin.waitForExistence(timeout: 5))
        goblin.tap()
        XCTAssertTrue(app.staticTexts["creaturePicker.added"].waitForExistence(timeout: 5))
        app.buttons["creaturePicker.finish"].tap()

        // ...and Sir Bram on the players' side, picked from the NPCs at the top of the list.
        let addAllies = app.buttons["battleFolder.addAllies.Ambush"]
        scrollTo(addAllies)
        addAllies.tap()
        let bram = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                                                    "creaturePicker.creature.custom-", "Sir Bram")).firstMatch
        XCTAssertTrue(bram.waitForExistence(timeout: 5))
        bram.tap()
        XCTAssertTrue(app.staticTexts["creaturePicker.added"].waitForExistence(timeout: 5))
        app.buttons["creaturePicker.finish"].tap()
        let ally = app.descendants(matching: .any)["battleFolder.ally"]
        XCTAssertTrue(ally.waitForExistence(timeout: 5))
        XCTAssertTrue(ally.label.contains("Sir Bram"), ally.label)

        let start = app.buttons["battleFolder.start.Ambush"]
        scrollTo(start)
        start.tap()

        // In the fight the DM runs Sir Bram, then hands him to Thorin. Whoever's turn it is starts open, so
        // Sir Bram's drop-down may need opening (rows below the screen aren't there until scrolled to).
        XCTAssertTrue(app.buttons["initiative.corner"].waitForExistence(timeout: 8))
        let row = app.buttons["battle.order.Sir Bram"]
        let controller = app.staticTexts["battle.allyController"]
        if !controller.waitForExistence(timeout: 2) {
            // The goblin went first, so its long drop-down is open above Sir Bram. Close it first: opening Sir Bram
            // while it's open collapses it, the list jumps past Sir Bram's rows, and rows off screen don't exist.
            let goblinRow = app.buttons["battle.order.Goblin"]
            if goblinRow.exists { tapInMiddle(goblinRow) }
            tapInMiddle(row)
        }
        XCTAssertTrue(controller.waitForExistence(timeout: 5))
        XCTAssertTrue(controller.label.contains("You run"), controller.label)
        // In the middle of the screen, clear of the Next turn bar, which a tap near the bottom can hit instead.
        tapInMiddle(app.buttons["battle.giveAlly.Thorin"])
        let takeBack = app.buttons["battle.takeBackAlly"]
        XCTAssertTrue(takeBack.waitForExistence(timeout: 8))
        XCTAssertTrue(controller.label.contains("Thorin runs"), controller.label)
    }

    func testTheDMBringsAnNPCIntoAFightAgainstTheParty() {
        makeNPCInLibrary("Black Knight")

        openTestTable()
        app.buttons["Combat"].tap()
        let folders = app.buttons["combat.battleFolders"]
        scrollTo(folders)
        folders.tap()
        app.buttons["battles.newFolder"].tap()
        enterName("Session 1")
        let folder = app.buttons["battles.folder.Session 1"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.tap()
        app.buttons["battleFolder.newEncounter"].tap()
        enterName("Duel")

        // Add creatures or NPCs: the NPCs are listed first, so the Black Knight is there without searching.
        let addCreatures = app.buttons["battleFolder.addCreatures.Duel"]
        XCTAssertTrue(addCreatures.waitForExistence(timeout: 5))
        addCreatures.tap()
        XCTAssertTrue(app.staticTexts["NPCs"].waitForExistence(timeout: 5))
        let knight = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                                                      "creaturePicker.creature.custom-", "Black Knight")).firstMatch
        XCTAssertTrue(knight.waitForExistence(timeout: 5))
        knight.tap()
        XCTAssertTrue(app.staticTexts["creaturePicker.added"].waitForExistence(timeout: 5))
        app.buttons["creaturePicker.finish"].tap()

        // He's on the enemies' side, not the players'.
        let enemy = app.descendants(matching: .any)["battleFolder.creature"]
        XCTAssertTrue(enemy.waitForExistence(timeout: 5))
        XCTAssertTrue(enemy.label.contains("Black Knight"), enemy.label)
        XCTAssertFalse(app.descendants(matching: .any)["battleFolder.ally"].exists)

        // With only him to fight, the fight starts and the DM runs him (no hand-over to a player).
        let start = app.buttons["battleFolder.start.Duel"]
        scrollTo(start)
        start.tap()
        XCTAssertTrue(app.buttons["initiative.corner"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["battle.order.Black Knight"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["battle.allyController"].exists)
    }

    func testTheDMWritesAnNPCOnTheNarrativePage() {
        openTestTable()
        XCTAssertTrue(app.staticTexts["campaign.code"].waitForExistence(timeout: 5))
        let narrative = app.buttons["dmLibrary.narrative"]
        scrollTo(narrative)
        narrative.tap()

        let add = app.buttons["narrative.addNPC"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        type("Mira", into: "npc.name")
        type("Innkeeper at the Stag", into: "npc.role")
        app.buttons["npc.save"].tap()
        let row = app.descendants(matching: .any)["narrative.npc.Mira"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Innkeeper at the Stag")).firstMatch.exists)
        XCTAssertTrue(app.buttons["narrative.addLibraryNPC"].exists)
    }

    // MARK: Helpers

    /// Library > Custom creatures > New NPC: an NPC called `name`, listed under NPCs.
    private func makeNPCInLibrary(_ name: String) {
        app.buttons["home.library"].tap()
        let custom = app.buttons["library.customCreatures"]
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        custom.tap()
        let add = app.buttons["customCreatures.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let newNPC = app.buttons["New NPC"]
        XCTAssertTrue(newNPC.waitForExistence(timeout: 5))
        newNPC.tap()

        let field = app.textFields["creatureEditor.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["creatureEditor.save"].tap()
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: field)
        wait(for: [closed], timeout: 5)

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["NPCs"].exists)
    }

    private func openTestTable() {
        let campaigns = app.buttons["home.campaigns"]
        for _ in 0..<4 {
            guard !(campaigns.exists && campaigns.isHittable) else { break }
            app.tapBack()
        }
        campaigns.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Test Table")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
    }

    private func enterName(_ name: String) {
        let field = app.textFields["nameEntry.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["nameEntry.save"].tap()
    }

    private func type(_ text: String, into identifier: String) {
        let field = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), identifier)
        field.tap()
        field.typeText(text)
    }

    /// Scrolls `element` to the middle of the screen, clear of the battle page's floating header and Next turn
    /// bar, which can sit over a row the list still calls hittable, then taps it.
    private func tapInMiddle(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        scrollTo(element, file: file, line: line)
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

    /// Scrolls the list with short drags (a swipe flings past rows) until `element` is on screen.
    private func scrollTo(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<20 {
            guard !(element.exists && element.isHittable) else { break }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        }
        XCTAssertTrue(element.exists && element.isHittable, "couldn't scroll to \(element)", file: file, line: line)
    }
}
