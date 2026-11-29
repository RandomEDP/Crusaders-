import XCTest

/// The DM opens Sounds from the campaign, turns this phone into the table speaker and previews a sound.
final class TableSoundsUITests: XCTestCase {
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
    }

    func testTheDMTurnsOnTableSoundsAndPreviewsOne() {
        let sounds = app.buttons["campaign.sounds"]
        XCTAssertTrue(sounds.waitForExistence(timeout: 5))
        sounds.tap()

        let hub = app.switches["sounds.hub"]
        XCTAssertTrue(hub.waitForExistence(timeout: 5))
        // A Toggle's switch sits at its trailing edge. Start from off, whatever an earlier run left.
        if hub.value as? String == "1" { hub.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap() }
        XCTAssertEqual(hub.value as? String, "0")
        hub.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(hub.value as? String, "1")
        XCTAssertTrue(app.sliders["sounds.effectsVolume"].exists)

        let preview = app.buttons["sounds.preview.spell-ray-of-frost"]
        let list = app.collectionViews.firstMatch
        for _ in 0..<15 where !(preview.exists && preview.isHittable) {
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            start.press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        }
        XCTAssertTrue(preview.isHittable)
        preview.tap()
        XCTAssertTrue(preview.exists, "Previewing leaves the list as it was")

        // Turn it off again so later tests start quiet.
        let list2 = app.collectionViews.firstMatch
        for _ in 0..<15 where !(hub.exists && hub.isHittable) {
            let start = list2.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            start.press(forDuration: 0.05, thenDragTo: list2.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)))
        }
        hub.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(hub.value as? String, "0")
    }
}
