import XCTest

/// Layout checks that hold on every iPhone, and on iPhone Duo folded or opened. CI runs them on
/// "iPhone 18 Pro" and "iPhone Duo". Folding can't be scripted in XCUITest, so the Duo run covers
/// whichever display the simulator boots on; the manual fold checklist covers the rest.
final class AdaptiveLayoutUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication.forTesting()
    }

    private func launch(_ arguments: [String]) {
        app.launchArguments = arguments
        app.launch()
    }

    /// The same check as "type half a message, fold, unfold": leaving the chat throws its screen away,
    /// just like a re-layout does, and the half-typed text must still be there when it comes back.
    func testHalfTypedChatMessageSurvivesTheScreenBeingRebuilt() {
        launch(["-resetCharacters", "-dmTestCampaign"])
        openTestCampaign()
        app.buttons["Chat"].tap()
        let party = app.buttons["chat.channel.party"]
        XCTAssertTrue(party.waitForExistence(timeout: 5))
        party.tap()

        let field = app.textFields["chat.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("I creep towards the")
        app.tapBack()
        XCTAssertTrue(party.waitForExistence(timeout: 5))

        party.tap()
        let again = app.textFields["chat.field"]
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        XCTAssertEqual(again.value as? String, "I creep towards the")
    }

    func testCampaignTabIsRememberedWhenTheScreenIsRebuilt() {
        launch(["-resetCharacters", "-dmTestCampaign"])
        openTestCampaign()
        app.buttons["Combat"].tap()
        XCTAssertTrue(app.staticTexts["combat.round"].waitForExistence(timeout: 5))
        app.tapBack()

        let row = campaignRow(named: "Test Table")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.staticTexts["combat.round"].waitForExistence(timeout: 5), "should reopen on Combat")
    }

    /// One column on a phone-sized display; on a big display both halves show and can be used.
    func testCharacterSheetShowsBothColumnsOnABigDisplay() {
        launch(["-resetCharacters", "-inMemoryCampaigns"])
        app.buttons["home.characters"].tap()
        XCTAssertTrue(app.navigationBars["Characters"].waitForExistence(timeout: 5))
        app.buttons["characters.add"].tap()
        let name = app.textFields["newCharacter.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        // The sheet can still be sliding in on a slow simulator, so make sure the field has the keyboard.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 3) { name.tap() }
        name.typeText("Dara")
        app.buttons["newCharacter.create"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Dara")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.navigationBars["Dara"].waitForExistence(timeout: 5))

        let stats = app.descendants(matching: .any)["sheet.column.stats"]
        let actions = app.descendants(matching: .any)["sheet.column.actions"]
        let single = app.descendants(matching: .any)["sheet.singleColumn"]
        XCTAssertTrue(single.exists || stats.exists, "the sheet should show")
        if stats.exists {
            XCTAssertTrue(actions.exists, "a big display shows both halves")
            XCTAssertFalse(single.exists)
            XCTAssertGreaterThan(stats.frame.width, 280, "each half should be wide enough to read")
            XCTAssertGreaterThan(actions.frame.width, 280, "each half should be wide enough to read")
            XCTAssertFalse(stats.frame.intersects(actions.frame), "the halves shouldn't overlap")
        }
        XCTAssertTrue(app.staticTexts["sheet.summary"].exists)
    }

    /// A big display shows the party chat beside the campaign; a phone-sized one doesn't.
    func testCampaignShowsPartyChatBesideItOnABigDisplay() {
        launch(["-resetCharacters", "-dmTestCampaign"])
        openTestCampaign()
        let side = app.descendants(matching: .any)["campaign.sideChat"]
        if side.waitForExistence(timeout: 2) {
            XCTAssertTrue(app.buttons["campaign.tabs"].exists || app.segmentedControls["campaign.tabs"].exists)
            XCTAssertTrue(side.textFields["chat.field"].exists, "the side chat has its own composer")
        } else {
            XCTAssertTrue(app.segmentedControls["campaign.tabs"].exists)
        }
    }

    /// Bars only go vertical on iPhone Duo for items with both an icon and a title. The title must be
    /// there for every toolbar button (it's what VoiceOver and the vertical bar's overflow use).
    func testToolbarButtonsHaveTitles() {
        launch(["-resetCharacters", "-inMemoryCampaigns"])
        app.buttons["home.characters"].tap()
        XCTAssertEqual(app.buttons["characters.add"].label, "New character")
        XCTAssertEqual(app.buttons["characters.import"].label, "Import from D&D Beyond")
        app.buttons["characters.add"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["newCharacter.create"].exists)
        XCTAssertEqual(app.buttons["newCharacter.create"].label, "Create")
    }

    private func openTestCampaign() {
        app.buttons["home.campaigns"].tap()
        let row = campaignRow(named: "Test Table")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.buttons["Chat"].waitForExistence(timeout: 5))
    }

    private func campaignRow(named name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }
}
