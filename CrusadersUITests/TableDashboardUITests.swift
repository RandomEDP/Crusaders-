import XCTest

/// The DM's table dashboard: cut scenes set the music and lights in one tap, and new ones are made in place.
/// Lights are the app's stand-in Home in UI tests (no HomeKit on the simulator).
final class TableDashboardUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication.forTesting()
        // You're "Dana", DM of "Test Table" with one player, Sam (Thorin).
        app.launchArguments = ["-resetCharacters", "-dmTestCampaign", "-previewHomeLights"]
        app.launch()
        app.buttons["home.campaigns"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Test Table")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let table = app.buttons["campaign.table"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        table.tap()
    }

    private func scrollTo(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let list = app.collectionViews.firstMatch
        for _ in 0..<20 {
            guard !(element.exists && element.isHittable) else { break }
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        }
        XCTAssertTrue(element.exists && element.isHittable, "couldn't scroll to \(element)", file: file, line: line)
    }

    func testTappingACutSceneSetsTheRoom() {
        let tavern = app.buttons["dashboard.scene.Tavern"]
        XCTAssertTrue(tavern.waitForExistence(timeout: 5))
        tavern.tap()
        XCTAssertEqual(tavern.value as? String, "On")
        scrollTo(app.buttons["dashboard.stop"])
        app.buttons["dashboard.stop"].tap()
    }

    func testTheDMMakesACutScene() {
        let new = app.buttons["dashboard.newScene"]
        scrollTo(new)
        new.tap()
        let name = app.textFields["cutScene.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(" Crypt")
        app.buttons["cutScene.save"].tap()
        let scene = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "dashboard.scene.New scene Crypt")).firstMatch
        XCTAssertTrue(scene.waitForExistence(timeout: 5))
    }

    func testRoomLightsCanBeChosen() {
        let lights = app.buttons["dashboard.roomLights"]
        scrollTo(lights)
        lights.tap()
        let lamp = app.buttons["roomLights.lamp"]
        XCTAssertTrue(lamp.waitForExistence(timeout: 5))
        lamp.tap()
    }
}
