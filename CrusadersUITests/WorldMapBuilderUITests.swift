import XCTest

/// The DM builds a world map (background, scale, assets with names, a road), then measures a journey on it.
final class WorldMapBuilderUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication.forTesting()
    }

    func testTheDMBuildsAWorldMapAndMeasuresAJourney() {
        app.launchArguments = ["-resetCharacters", "-dmTestCampaign"]
        app.launch()
        app.buttons["home.campaigns"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Test Table")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.staticTexts["campaign.code"].waitForExistence(timeout: 5))
        let maps = app.buttons["dmLibrary.maps"]
        scrollUntilHittable(maps)
        maps.tap()
        type("The Realm", into: "maps.newTitle")
        app.buttons["maps.add"].tap()
        app.buttons.matching(identifier: "maps.row").firstMatch.tap()

        // Open the builder: a new map starts at the Kingdom scale.
        let build = app.buttons["map.build"]
        XCTAssertTrue(build.waitForExistence(timeout: 5))
        build.tap()
        let canvas = app.descendants(matching: .any)["mapBuilder.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        // Map: background and scale. A village offers buildings, not castles.
        app.buttons["mapBuilder.tool.map"].tap()
        app.buttons["mapBuilder.background.seaChart"].tap()
        let scale = app.staticTexts["mapBuilder.scale"]
        XCTAssertTrue(scale.label.contains("300 miles across"), scale.label)
        app.buttons["mapBuilder.scale.village"].tap()
        XCTAssertTrue(scale.label.contains("1 mile across"), scale.label)
        app.buttons["mapBuilder.tool.assets"].tap()
        XCTAssertTrue(app.buttons["mapBuilder.asset.blacksmith"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["mapBuilder.asset.castle"].exists)
        app.buttons["mapBuilder.tool.map"].tap()
        app.buttons["mapBuilder.scale.kingdom"].tap()
        XCTAssertTrue(scale.label.contains("300 miles across"), scale.label)

        // Assets: place a castle and name it.
        app.buttons["mapBuilder.tool.assets"].tap()
        let castle = app.buttons["mapBuilder.asset.castle"]
        XCTAssertTrue(castle.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["mapBuilder.asset.blacksmith"].exists, "no single buildings on a kingdom map")
        castle.tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4)).tap()
        let name = app.textFields["mapBuilder.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Highkeep\n")

        // Draw: a road across the map, then undo and redo it.
        app.buttons["mapBuilder.tool.draw"].tap()
        app.buttons["mapBuilder.pen.road"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.75))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.7)))
        app.buttons["mapBuilder.undo"].tap()
        app.buttons["mapBuilder.redo"].tap()
        app.buttons["mapBuilder.save"].tap()

        // Back on the map page: the castle with its name, and the road.
        let placed = app.descendants(matching: .any).matching(identifier: "map.asset").firstMatch
        XCTAssertTrue(placed.waitForExistence(timeout: 5))
        XCTAssertEqual(placed.label, "Castle: Highkeep")
        XCTAssertEqual(app.descendants(matching: .any)["map.lines"].firstMatch.label, "1 line")

        // Measure: left edge to right edge of a 300-mile map, at 3 mph with 12 hours of travel a day.
        let measure = app.buttons["map.measure"]
        scrollUntilHittable(measure)
        measure.tap()
        let measureCanvas = app.descendants(matching: .any)["measure.canvas"].firstMatch
        XCTAssertTrue(measureCanvas.waitForExistence(timeout: 5))
        measureCanvas.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        measureCanvas.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let distance = app.staticTexts["measure.distance"]
        XCTAssertTrue(distance.waitForExistence(timeout: 5))
        let miles = Int(distance.label.components(separatedBy: " ").first?.replacingOccurrences(of: ",", with: "") ?? "") ?? 0
        XCTAssertTrue((230...250).contains(miles), distance.label)
        XCTAssertTrue(app.textFields["measure.speed"].exists)
        let time = app.staticTexts["measure.time"]
        XCTAssertTrue(time.waitForExistence(timeout: 5))
        XCTAssertTrue(time.label.contains("day"), time.label)
        app.buttons["measure.done"].tap()
    }

    func testTheDMHidesPartOfAMapSendsItAndRevealsIt() {
        app.launchArguments = ["-resetCharacters", "-dmTestCampaign"]
        app.launch()
        app.buttons["home.campaigns"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Test Table")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.staticTexts["campaign.code"].waitForExistence(timeout: 5))
        let maps = app.buttons["dmLibrary.maps"]
        scrollUntilHittable(maps)
        maps.tap()
        type("Secret Isle", into: "maps.newTitle")
        app.buttons["maps.add"].tap()
        app.buttons.matching(identifier: "maps.row").firstMatch.tap()
        let build = app.buttons["map.build"]
        XCTAssertTrue(build.waitForExistence(timeout: 5))
        build.tap()
        let canvas = app.descendants(matching: .any)["mapBuilder.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        // A castle, then a hidden area dragged over the east, named for the Reveal list.
        app.buttons["mapBuilder.tool.assets"].tap()
        app.buttons["mapBuilder.asset.castle"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4)).tap()
        app.buttons["mapBuilder.tool.hide"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.2))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.8)))
        let areaName = app.textFields["mapBuilder.hiddenAreaName"]
        XCTAssertTrue(areaName.waitForExistence(timeout: 5))
        areaName.tap()
        areaName.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "Cursed Wood\n")
        app.buttons["mapBuilder.save"].tap()

        // The map page shows the hidden area and a Reveal list.
        XCTAssertTrue(app.descendants(matching: .any)["map.hiddenArea"].firstMatch.waitForExistence(timeout: 5))
        let reveal = app.buttons.matching(identifier: "map.reveal.item").firstMatch
        scrollUntilHittable(reveal)
        XCTAssertGreaterThan(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Cursed Wood")).count, 0)

        // Send it to the party chat.
        let send = app.buttons["map.send"]
        scrollUntilHittable(send)
        send.tap()
        let everyone = app.buttons["Everyone (party chat)"]
        XCTAssertTrue(everyone.waitForExistence(timeout: 5))
        everyone.tap()
        let status = app.staticTexts["map.sendStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertEqual(status.label, "Sent to the party chat.")
        XCTAssertTrue(app.staticTexts["map.sentTo"].exists)

        // Reveal everything: the list goes and the new version goes out.
        let revealAll = app.buttons["map.revealAll"]
        scrollUntilHittable(revealAll)
        revealAll.tap()
        let revealed = expectation(for: NSPredicate(format: "label == %@", "Everything is revealed."), evaluatedWith: status)
        wait(for: [revealed], timeout: 10)
        XCTAssertFalse(app.buttons["map.revealAll"].exists)
    }

    // MARK: Helpers

    private func type(_ text: String, into identifier: String) {
        let field = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), identifier)
        scrollUntilHittable(field)
        field.tap()
        field.typeText(text)
    }

    private func scrollUntilHittable(_ element: XCUIElement) {
        for _ in 0..<20 {
            guard !(element.exists && element.isHittable) else { break }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        }
    }
}
