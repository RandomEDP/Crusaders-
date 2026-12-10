import XCTest

/// The DM builds a world map (background, scale, assets with names, a road), then measures a journey on it.
final class WorldMapBuilderUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication.forTesting()
    }

    override func tearDown() {
        // The simulator keeps its orientation between tests.
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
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
        let everyone = app.buttons["map.send.party"]
        XCTAssertTrue(everyone.waitForExistence(timeout: 5))
        scrollUntilHittable(everyone)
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

    /// "Save to phone": the map as a picture or as a map file, then deleting it from the app to free room.
    /// (The share sheet itself is iOS's own, so the test stops at its buttons.)
    func testTheDMSavesAMapToThePhoneThenDeletesIt() {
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
        XCTAssertTrue(app.buttons["maps.openFile"].waitForExistence(timeout: 5))
        type("Keepsake", into: "maps.newTitle")
        app.buttons["maps.add"].tap()
        app.buttons.matching(identifier: "maps.row").firstMatch.tap()

        // Something to look at: a castle on parchment.
        let build = app.buttons["map.build"]
        XCTAssertTrue(build.waitForExistence(timeout: 5))
        build.tap()
        let canvas = app.descendants(matching: .any)["mapBuilder.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        app.buttons["mapBuilder.tool.assets"].tap()
        app.buttons["mapBuilder.asset.castle"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4)).tap()
        app.buttons["mapBuilder.save"].tap()

        // The map page comes back first; on a big display the button may be below the fold (lists only make
        // rows that are on screen), so scroll to it before checking it's there.
        XCTAssertTrue(app.buttons["map.build"].waitForExistence(timeout: 5))
        let save = app.buttons["map.save"]
        scrollUntilHittable(save)
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mapSave.preview"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["mapSave.picture"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["mapSave.file"].firstMatch.exists)

        let delete = app.buttons["mapSave.delete"]
        scrollUntilHittable(delete)
        delete.tap()
        let confirm = app.buttons["mapSave.confirmDelete"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["No maps yet."].waitForExistence(timeout: 10))
    }

    func testTheDMZoomsInToPlaceThingsPrecisely() {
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
        type("Fine Work", into: "maps.newTitle")
        app.buttons["maps.add"].tap()
        app.buttons.matching(identifier: "maps.row").firstMatch.tap()
        let build = app.buttons["map.build"]
        XCTAssertTrue(build.waitForExistence(timeout: 5))
        build.tap()
        let canvas = app.descendants(matching: .any)["mapBuilder.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        // The whole map shows to begin with: nothing to zoom out of.
        let level = app.buttons["mapBuilder.zoomLevel"]
        XCTAssertTrue(level.waitForExistence(timeout: 5))
        XCTAssertEqual(level.label, "Whole map showing")
        XCTAssertFalse(app.buttons["mapBuilder.zoomOut"].isEnabled)

        // Zoom in twice around the middle (1.5 × 1.5 = 2.25×), then place a castle a quarter of the way in.
        app.buttons["mapBuilder.zoomIn"].tap()
        app.buttons["mapBuilder.zoomIn"].tap()
        XCTAssertTrue(level.label.contains("2.3×"), level.label)
        app.buttons["mapBuilder.tool.assets"].tap()
        // A new map is a kingdom map, which offers volcanoes.
        XCTAssertTrue(app.buttons["mapBuilder.asset.volcano"].waitForExistence(timeout: 5))
        app.buttons["mapBuilder.asset.castle"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.25)).tap()
        XCTAssertTrue(app.textFields["mapBuilder.name"].waitForExistence(timeout: 5))

        // Back to the whole map: the castle sits where it was tapped on the zoomed map, which is
        // 0.5 - 0.5 / 2.25 + 0.25 / 2.25 ≈ 0.39 of the way across and down.
        level.tap()
        XCTAssertEqual(level.label, "Whole map showing")
        let castle = app.descendants(matching: .any).matching(identifier: "map.asset").firstMatch
        XCTAssertTrue(castle.waitForExistence(timeout: 5))
        let across = (castle.frame.midX - canvas.frame.minX) / canvas.frame.width
        let down = (castle.frame.midY - canvas.frame.minY) / canvas.frame.height
        XCTAssertEqual(across, 0.389, accuracy: 0.04)
        XCTAssertEqual(down, 0.389, accuracy: 0.04)

        // Pinch out: the map zooms in, and the pinch places nothing.
        canvas.pinch(withScale: 2.5, velocity: 2)
        let zoomed = expectation(for: NSPredicate(format: "label != %@", "Whole map showing"), evaluatedWith: level)
        wait(for: [zoomed], timeout: 5)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "map.asset").count, 1)

        // Zooming out a step at a time comes back to the whole map.
        let zoomOut = app.buttons["mapBuilder.zoomOut"]
        for _ in 0..<6 {
            guard zoomOut.isEnabled else { break }
            zoomOut.tap()
        }
        XCTAssertEqual(level.label, "Whole map showing")
        app.buttons["mapBuilder.save"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "map.asset").firstMatch.waitForExistence(timeout: 5))
    }

    func testTheMapScreensTurnSidewaysAndTheRestStaysUpright() throws {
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
        type("Wide World", into: "maps.newTitle")
        app.buttons["maps.add"].tap()
        app.buttons.matching(identifier: "maps.row").firstMatch.tap()
        let build = app.buttons["map.build"]
        XCTAssertTrue(build.waitForExistence(timeout: 5))

        // The rest of the app stays upright when the phone turns.
        let window = app.windows.firstMatch
        if window.frame.width >= window.frame.height {
            throw XCTSkip("Booted on a display that is already wide (iPhone Duo opened): nothing to turn.")
        }
        // The iPhone Duo simulator never turns its display when the device is turned (CI run 48273161270: the
        // window stayed 466 × 678), so there's nothing to check there. The iPhone 18 Pro run covers this.
        if ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.contains("Duo") == true {
            throw XCTSkip("The iPhone Duo simulator doesn't turn its display sideways.")
        }
        let uprightWidth = window.frame.width
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        XCTAssertGreaterThan(window.frame.height, window.frame.width, "the map page stays upright")
        XCUIDevice.shared.orientation = .portrait

        // The builder turns sideways: build options on the left, the map on the right, zoom still there.
        build.tap()
        let canvas = app.descendants(matching: .any)["mapBuilder.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        waitUntilSideways(window)
        let assets = app.buttons["mapBuilder.tool.assets"]
        XCTAssertTrue(assets.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(assets.frame.maxX, canvas.frame.minX + 1, "the build options sit left of the map")
        XCTAssertGreaterThan(canvas.frame.height, 200)
        let level = app.buttons["mapBuilder.zoomLevel"]
        XCTAssertEqual(level.label, "Whole map showing")
        app.buttons["mapBuilder.zoomIn"].tap()
        XCTAssertTrue(level.label.contains("1.5×"), level.label)
        assets.tap()
        app.buttons["mapBuilder.asset.castle"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.textFields["mapBuilder.name"].waitForExistence(timeout: 5))
        app.buttons["mapBuilder.save"].tap()

        // Leaving the builder turns the app back upright.
        XCTAssertTrue(build.waitForExistence(timeout: 5))
        waitUntilUpright(window)
        XCUIDevice.shared.orientation = .portrait

        // Looking at the map: turning the phone makes the map bigger.
        let full = app.buttons["map.full"]
        scrollUntilHittable(full)
        full.tap()
        let done = app.buttons["fullMap.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let image = app.descendants(matching: .any)["map.image"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        let uprightMapWidth = image.frame.width
        XCUIDevice.shared.orientation = .landscapeLeft
        waitUntilSideways(window)
        XCTAssertGreaterThan(image.frame.width, uprightMapWidth * 1.5)
        XCTAssertGreaterThan(image.frame.width, uprightWidth)
        done.tap()
        waitUntilUpright(window)
    }

    // MARK: Helpers

    private func waitUntilSideways(_ window: XCUIElement) {
        let sideways = expectation(for: NSPredicate { object, _ in
            guard let element = object as? XCUIElement else { return false }
            return element.frame.width > element.frame.height
        }, evaluatedWith: window)
        wait(for: [sideways], timeout: 10)
    }

    private func waitUntilUpright(_ window: XCUIElement) {
        let upright = expectation(for: NSPredicate { object, _ in
            guard let element = object as? XCUIElement else { return false }
            return element.frame.height > element.frame.width
        }, evaluatedWith: window)
        wait(for: [upright], timeout: 10)
    }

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
