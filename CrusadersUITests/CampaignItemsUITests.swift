import XCTest

/// The DM makes items for their campaign (simple ones, and copies of Library items) and gives them to a character.
final class CampaignItemsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // You're "Dana", DM of "Test Table" with one player, Sam (Thorin).
        app.launchArguments = ["-resetCharacters", "-dmTestCampaign"]
        app.launch()
        app.buttons["home.campaigns"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Test Table")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["Inventory"].tap()
    }

    /// Scrolls the list with short drags (a swipe flings past rows) until `element` is on screen.
    private func scrollTo(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let list = app.collectionViews.firstMatch
        for _ in 0..<12 where !(element.exists && element.isHittable) {
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            start.press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        }
        XCTAssertTrue(element.exists && element.isHittable, "couldn't scroll to \(element)", file: file, line: line)
    }

    private func openNewItemMenu() {
        let new = app.buttons["campaignItems.new"]
        scrollTo(new)
        new.tap()
    }

    /// A button in the New item menu, found by its identifier or, failing that, its title.
    private func menuButton(_ id: String, title: String) -> XCUIElement {
        let byID = app.buttons[id]
        return byID.waitForExistence(timeout: 3) ? byID : app.buttons[title]
    }

    func testDMMakesAScorpionClawAndGivesItToThorin() {
        openNewItemMenu()
        let simple = menuButton("campaignItems.newSimple", title: "Simple item (name, description, value)")
        XCTAssertTrue(simple.waitForExistence(timeout: 5))
        simple.tap()

        let name = app.textFields["simpleItem.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Scorpion claw")
        // A multi-line text field can show up as a text view.
        let description = app.descendants(matching: .any)["simpleItem.description"]
        description.tap()
        description.typeText("A hard and tough material for armour and weapons.")
        let amount = app.textFields["simpleItem.amount"]
        amount.tap()
        amount.typeText("3")
        app.buttons["simpleItem.save"].tap()

        // It's listed with the campaign's items, valued in silver (the coin picker starts on Silver).
        let listed = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Scorpion claw")).firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 5))
        XCTAssertTrue(listed.label.contains("3 sp"), listed.label)

        // The DM gives it to Thorin from Add item, where the campaign's own items come first.
        let add = app.buttons["inventory.add"]
        scrollTo(add)
        add.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Scorpion")
        let pick = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "itemPicker.item.custom-")).firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 5))
        pick.tap()

        XCTAssertTrue(app.staticTexts["Scorpion claw ×1"].waitForExistence(timeout: 5))
        let detail = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "inventory.detail.custom-")).firstMatch
        XCTAssertTrue(detail.exists)
    }

    func testDMCopiesALongswordIntoANewWeapon() {
        openNewItemMenu()
        let copy = menuButton("campaignItems.copy", title: "Copy an existing item")
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Longsword")
        let longsword = app.buttons["templatePicker.item.longsword"]
        XCTAssertTrue(longsword.waitForExistence(timeout: 5))
        longsword.tap()

        let name = app.textFields["campaignItemEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Longsword (copy)")
        name.tap()
        name.press(forDuration: 1.2)
        let selectAll = app.menuItems["Select All"]
        if selectAll.waitForExistence(timeout: 2) { selectAll.tap() }
        name.typeText("Dragonbone Blade")
        app.buttons["campaignItemEditor.save"].tap()

        let listed = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Dragonbone Blade")).firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 5))
        XCTAssertTrue(listed.label.contains("1d8 slashing"), listed.label)
    }
}
