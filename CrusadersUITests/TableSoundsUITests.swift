import XCTest

/// The DM opens Sounds & music from the campaign, turns this phone into the table speaker, plays a playlist
/// and previews a built-in sound.
final class TableSoundsUITests: XCTestCase {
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
        let table = app.buttons["campaign.table"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        table.tap()
        let setup = app.buttons["dashboard.setup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
        setup.tap()
    }

    /// Scrolls the list with short drags (a swipe flings past rows) until `element` is on screen.
    private func scrollTo(_ element: XCUIElement, up: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        // The sheet's list sits on top of the dashboard's, so it's the last one.
        let lists = app.collectionViews
        let list = lists.element(boundBy: max(0, lists.count - 1))
        let from = CGVector(dx: 0.5, dy: up ? 0.35 : 0.75), to = CGVector(dx: 0.5, dy: up ? 0.75 : 0.35)
        for _ in 0..<20 {
            guard !(element.exists && element.isHittable) else { break }
            list.coordinate(withNormalizedOffset: from).press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: to))
        }
        XCTAssertTrue(element.exists && element.isHittable, "couldn't scroll to \(element)", file: file, line: line)
    }

    func testTheDMTurnsOnTableSoundAndPlaysAPlaylist() {
        let hub = app.switches["sounds.hub"]
        XCTAssertTrue(hub.waitForExistence(timeout: 5))
        // Start from off, whatever an earlier run left.
        app.setToggle(hub, on: false)
        app.setToggle(hub, on: true)
        XCTAssertTrue(app.sliders["sounds.effectsVolume"].exists)
        XCTAssertTrue(app.sliders["sounds.musicVolume"].exists)

        let tavern = app.buttons["sounds.playlist.Tavern"]
        scrollTo(tavern)
        tavern.tap()
        let nowPlaying = app.descendants(matching: .any)["sounds.nowPlaying"]
        XCTAssertTrue(nowPlaying.waitForExistence(timeout: 5))
        // Tapping the playing playlist again stops it.
        scrollTo(tavern)
        tavern.tap()
        XCTAssertTrue(nowPlaying.waitForNonExistence(timeout: 5))

        scrollTo(hub, up: true)
        app.setToggle(hub, on: false)
    }

    func testBuiltInSoundsCanBePreviewed() {
        let builtIn = app.buttons["sounds.builtIn"]
        scrollTo(builtIn)
        builtIn.tap()
        let preview = app.buttons["sounds.preview.spell-ray-of-frost"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        scrollTo(preview)
        preview.tap()
        XCTAssertTrue(preview.exists, "Previewing leaves the list as it was")
    }

    func testANewPlaylistGetsMusic() {
        let new = app.buttons["sounds.newPlaylist"]
        scrollTo(new)
        new.tap()
        let add = app.buttons["playlist.add.Forest (built in)"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        scrollTo(add)
        add.tap()
        XCTAssertTrue(app.buttons["playlist.play"].isEnabled)
    }
}
