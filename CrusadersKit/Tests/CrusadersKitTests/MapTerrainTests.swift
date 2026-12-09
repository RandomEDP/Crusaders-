import XCTest
@testable import CrusadersKit

/// Terrain on world maps: speeds, painting, what assets and lines imply, saving, and the fastest route.
final class MapTerrainTests: XCTestCase {
    private func straight(_ pen: MapPen, from a: (Double, Double), to b: (Double, Double)) -> MapStroke {
        MapStroke(pen: pen, size: .medium, points: (0...20).map { i in
            let t = Double(i) / 20
            return MapPoint(x: a.0 + (b.0 - a.0) * t, y: a.1 + (b.1 - a.1) * t)
        })
    }

    /// A square map, so cells are square and miles are easy to check.
    private let square = 1.0

    func testSpeedsFollowSpinosTable() {
        XCTAssertEqual(MapTerrain.road.speedShare, 1)
        XCTAssertEqual(MapTerrain.open.speedShare, 0.75)
        XCTAssertEqual(MapTerrain.forest.speedShare, 0.5)
        XCTAssertEqual(MapTerrain.hills.speedShare, 0.5)
        XCTAssertEqual(MapTerrain.desert.speedShare, 0.5)
        XCTAssertEqual(MapTerrain.swamp.speedShare ?? 0, 1.0 / 3.0, accuracy: 0.000_001)
        XCTAssertEqual(MapTerrain.mountains.speedShare, 0.25)
        XCTAssertEqual(MapTerrain.volcanic.speedShare, 0.5, "volcanic rock is as slow as hills")
        XCTAssertTrue(MapTerrain.paintable.contains(.volcanic))
        XCTAssertNil(MapTerrain.lava.speedShare, "lava is only crossed at a bridge, like water")
        XCTAssertTrue(MapTerrain.paintable.contains(.lava))
        XCTAssertNil(MapTerrain.water.speedShare, "water is only crossed at a bridge")
        XCTAssertFalse(MapTerrain.paintable.contains(.road), "roads come from drawn roads and bridges")
        XCTAssertEqual(MapTerrain.of(.mountainRange), .mountains)
        XCTAssertEqual(MapTerrain.of(.lake), .water)
        XCTAssertEqual(MapTerrain.of(.bridge), .road)
        XCTAssertNil(MapTerrain.of(.castle))
    }

    func testTheGridFitsTheMapsShape() {
        let grid = MapTerrainGrid(aspect: 4.0 / 3.0)
        XCTAssertEqual(grid.columns, 160)
        XCTAssertEqual(grid.rows, 120)
        XCTAssertTrue(grid.isEmpty)
        XCTAssertEqual(MapTerrainGrid(aspect: 2).rows, 80)
    }

    func testPaintingARoundDabAndAStroke() {
        var grid = MapTerrainGrid(aspect: square)
        grid.paint(.forest, at: MapPoint(x: 0.5, y: 0.5), radius: 0.05, aspect: square)
        XCTAssertEqual(grid[80, 80], .forest)
        XCTAssertEqual(grid[80, 86], .forest)
        XCTAssertEqual(grid[80, 90], .open, "outside the dab")
        XCTAssertEqual(grid[86, 86], .open, "round, not square")
        grid.paint(.swamp, from: MapPoint(x: 0.1, y: 0.2), to: MapPoint(x: 0.9, y: 0.2), radius: 0.01, aspect: square)
        for column in stride(from: 16, through: 144, by: 8) {
            XCTAssertEqual(grid[column, 32], .swamp, "no gaps along a quick swipe (column \(column))")
        }
        XCTAssertFalse(grid.isEmpty)
        grid.paint(.open, at: MapPoint(x: 0.5, y: 0.5), radius: 0.2, aspect: square)
        XCTAssertEqual(grid[80, 80], .open, "painting open ground rubs terrain out")
    }

    func testBlackVolcanicGroundIsPaintedSavedAndSlowsTheParty() throws {
        var grid = MapTerrainGrid(aspect: square)
        grid.paint(.volcanic, at: MapPoint(x: 0.5, y: 0.5), radius: 0.05, aspect: square)
        XCTAssertEqual(grid[80, 80], .volcanic)
        let saved = try JSONEncoder().encode(grid)
        XCTAssertEqual(try JSONDecoder().decode(MapTerrainGrid.self, from: saved), grid)
    }

    func testTerrainSavesSmallAndComesBackTheSame() throws {
        var grid = MapTerrainGrid(aspect: 4.0 / 3.0)
        grid.paint(.mountains, at: MapPoint(x: 0.3, y: 0.3), radius: 0.08, aspect: 4.0 / 3.0)
        grid.paint(.water, from: MapPoint(x: 0, y: 0.9), to: MapPoint(x: 1, y: 0.9), radius: 0.05, aspect: 4.0 / 3.0)
        let data = try JSONEncoder().encode(grid)
        XCTAssertLessThan(data.count, 4_000, "19,200 cells, mostly open, in a few KB")
        XCTAssertGreaterThanOrEqual(grid.estimatedBytes, data.count)
        let decoded = try JSONDecoder().decode(MapTerrainGrid.self, from: data)
        XCTAssertEqual(decoded, grid)
        // Damaged data still loads, as open ground.
        let short = try JSONDecoder().decode(MapTerrainGrid.self, from: Data(#"{"columns":4,"rows":2,"runs":"AwY="}"#.utf8))
        XCTAssertEqual(short.cells, [.mountains, .mountains, .mountains, .open, .open, .open, .open, .open])
    }

    func testPaintedTerrainIsPartOfTheDrawingWithUndo() throws {
        var session = MapDrawingSession()
        session.liveChange {
            $0.paintTerrain(.forest, from: MapPoint(x: 0.4, y: 0.5), to: MapPoint(x: 0.6, y: 0.5), radius: 0.05, aspect: 4.0 / 3.0)
        }
        session.liveChange {
            $0.paintTerrain(.forest, from: MapPoint(x: 0.6, y: 0.5), to: MapPoint(x: 0.6, y: 0.7), radius: 0.05, aspect: 4.0 / 3.0)
        }
        session.endLiveChange()
        XCTAssertFalse(session.drawing.isEmpty, "a drawing with only terrain still counts")
        XCTAssertEqual(session.drawing.terrain?.rows, 120)

        var book = WorldMapBook()
        let map = try book.addMap(title: "Realm")
        try book.saveBuilder(ofMap: map.id, background: .parchment, scaleMiles: 300, drawing: session.drawing)
        XCTAssertEqual(book.map(id: map.id)?.drawing?.terrain, session.drawing.terrain)
        XCTAssertGreaterThan(book.map(id: map.id)?.artworkBytes ?? 0, 0)
        let saved = try JSONDecoder().decode(WorldMap.self, from: JSONEncoder().encode(try XCTUnwrap(book.map(id: map.id))))
        XCTAssertEqual(saved.drawing?.terrain, session.drawing.terrain)

        session.undo()
        XCTAssertTrue(session.drawing.isEmpty, "one brush stroke is one undo step")
        // Rubbing everything back to open ground leaves no terrain to save.
        var drawing = MapDrawing()
        drawing.paintTerrain(.swamp, from: MapPoint(x: 0.5, y: 0.5), to: MapPoint(x: 0.5, y: 0.5), radius: 0.05, aspect: 1)
        drawing.paintTerrain(.open, from: MapPoint(x: 0.5, y: 0.5), to: MapPoint(x: 0.5, y: 0.5), radius: 0.2, aspect: 1)
        XCTAssertNil(drawing.terrain)
    }

    func testWhatTheDrawingImpliesAndWhatWins() throws {
        var drawing = MapDrawing()
        try drawing.place(.builtIn(.mountains, style: 0), size: .large, at: MapPoint(x: 0.2, y: 0.2))
        drawing.addStroke(straight(.road, from: (0, 0.5), to: (1, 0.5)))
        drawing.addStroke(straight(.river, from: (0.5, 0), to: (0.5, 1)))
        try drawing.place(.builtIn(.bridge, style: 0), size: .small, at: MapPoint(x: 0.5, y: 0.5))
        var painted = MapTerrainGrid(aspect: square)
        painted.paint(.swamp, at: MapPoint(x: 0.2, y: 0.2), radius: 0.1, aspect: square)
        drawing.terrain = painted
        let terrain = MapTerrainMap(drawing: drawing, aspect: square).grid
        XCTAssertEqual(terrain[32, 32], .mountains, "an asset's ground beats painted ground")
        XCTAssertEqual(terrain[32, 46], .swamp, "painted ground outside the mountains")
        XCTAssertEqual(terrain[20, 80], .road)
        XCTAssertEqual(terrain[80, 20], .water)
        XCTAssertEqual(terrain[80, 80], .road, "the bridge carries the road over the river")
        XCTAssertEqual(terrain[80, 120], .water)
    }

    func testRiversHaveNoGapsEvenOnTheDiagonal() {
        let cells = MapTerrainMap.cellsAlong([MapPoint(x: 0.1, y: 0.1), MapPoint(x: 0.9, y: 0.7)], columns: 160, rows: 160)
        for (a, b) in zip(cells, cells.dropFirst()) {
            XCTAssertEqual(abs(a.0 - b.0) + abs(a.1 - b.1), 1, "each cell touches the next along a side")
        }
        XCTAssertEqual(cells.first?.0, 16)
        XCTAssertEqual(cells.last?.0, 144)
    }

    // MARK: Routes

    func testOnOpenGroundTheRouteIsAboutTheStraightLine() throws {
        let terrain = MapTerrainMap(drawing: nil, aspect: square)
        let route = try XCTUnwrap(terrain.route(from: MapPoint(x: 0.1, y: 0.5), to: MapPoint(x: 0.9, y: 0.5),
                                                mapMiles: 100, mph: 3))
        XCTAssertEqual(route.miles, 80, accuracy: 1)
        // 80 miles at 3 mph x 75% on open ground is about 35.6 hours, so 36: 3 days of 12 hours.
        XCTAssertEqual(route.hours, 80 / 2.25, accuracy: 0.5)
        XCTAssertEqual(route.travelTime.description, "3 days")
        XCTAssertEqual(route.points.first, MapPoint(x: 0.1, y: 0.5))
        XCTAssertEqual(route.points.last, MapPoint(x: 0.9, y: 0.5))
    }

    func testRoadsAreFasterAndWorthADetour() throws {
        var drawing = MapDrawing()
        // A road a little to the south of the straight line.
        drawing.addStroke(straight(.road, from: (0.1, 0.55), to: (0.9, 0.55)))
        let terrain = MapTerrainMap(drawing: drawing, aspect: square)
        let route = try XCTUnwrap(terrain.route(from: MapPoint(x: 0.1, y: 0.5), to: MapPoint(x: 0.9, y: 0.5),
                                                mapMiles: 100, mph: 3))
        let open = try XCTUnwrap(MapTerrainMap(drawing: nil, aspect: square)
            .route(from: MapPoint(x: 0.1, y: 0.5), to: MapPoint(x: 0.9, y: 0.5), mapMiles: 100, mph: 3))
        XCTAssertGreaterThan(route.miles, open.miles, "it goes out of its way")
        XCTAssertLessThan(route.hours, open.hours, "but gets there sooner")
        XCTAssertTrue(route.points.contains { abs($0.y - 0.55) < 0.01 }, "along the road")
    }

    func testMountainsAreGoneRoundWhenThatIsQuicker() throws {
        var painted = MapTerrainGrid(aspect: square)
        // A mountain wall across the middle with a pass at the top.
        painted.paint(.mountains, from: MapPoint(x: 0.5, y: 0.25), to: MapPoint(x: 0.5, y: 1), radius: 0.04, aspect: square)
        let terrain = MapTerrainMap(drawing: MapDrawing(terrain: painted), aspect: square)
        let route = try XCTUnwrap(terrain.route(from: MapPoint(x: 0.3, y: 0.3), to: MapPoint(x: 0.7, y: 0.3),
                                                mapMiles: 100, mph: 3))
        XCTAssertTrue(route.points.contains { $0.y < 0.22 }, "over the pass, round the mountains")
        // Straight through the mountains would be 8 miles at a quarter speed: the pass is quicker.
        let through = MapTerrainMap(drawing: MapDrawing(terrain: painted), aspect: square)
            .route(from: MapPoint(x: 0.3, y: 0.8), to: MapPoint(x: 0.7, y: 0.8), mapMiles: 100, mph: 3)
        XCTAssertNotNil(through)
    }

    func testRiversAreOnlyCrossedAtABridge() throws {
        var drawing = MapDrawing()
        drawing.addStroke(straight(.river, from: (0.5, 0), to: (0.5, 1)))
        let noBridge = MapTerrainMap(drawing: drawing, aspect: square)
        XCTAssertNil(noBridge.route(from: MapPoint(x: 0.2, y: 0.5), to: MapPoint(x: 0.8, y: 0.5), mapMiles: 100, mph: 3),
                     "no way across")
        try drawing.place(.builtIn(.bridge, style: 0), size: .small, at: MapPoint(x: 0.5, y: 0.9))
        let withBridge = MapTerrainMap(drawing: drawing, aspect: square)
        let route = try XCTUnwrap(withBridge.route(from: MapPoint(x: 0.2, y: 0.5), to: MapPoint(x: 0.8, y: 0.5),
                                                   mapMiles: 100, mph: 3))
        XCTAssertTrue(route.points.contains { abs($0.x - 0.5) < 0.02 && $0.y > 0.85 }, "by way of the bridge")
        XCTAssertGreaterThan(route.miles, 60)
    }

    func testALavaFlowIsOnlyCrossedAtABridge() throws {
        var drawing = MapDrawing()
        drawing.paintTerrain(.lava, from: MapPoint(x: 0.5, y: 0), to: MapPoint(x: 0.5, y: 1), radius: 0.03, aspect: square)
        let noBridge = MapTerrainMap(drawing: drawing, aspect: square)
        XCTAssertNil(noBridge.route(from: MapPoint(x: 0.2, y: 0.5), to: MapPoint(x: 0.8, y: 0.5), mapMiles: 100, mph: 3),
                     "no walking across lava")
        try drawing.place(.builtIn(.bridge, style: 0), size: .medium, at: MapPoint(x: 0.5, y: 0.9))
        let withBridge = MapTerrainMap(drawing: drawing, aspect: square)
        XCTAssertNotNil(withBridge.route(from: MapPoint(x: 0.2, y: 0.5), to: MapPoint(x: 0.8, y: 0.5), mapMiles: 100, mph: 3))
    }

    // MARK: Sea travel

    /// A strait down the middle of the map (x 0.46 to 0.54), with a dock on each shore.
    private func strait(docks: Bool = true, dockSize: MapItemSize = .medium, bridge: Bool = false) throws -> MapDrawing {
        var drawing = MapDrawing()
        drawing.paintTerrain(.water, from: MapPoint(x: 0.5, y: 0), to: MapPoint(x: 0.5, y: 1), radius: 0.04, aspect: square)
        if docks {
            try drawing.place(.builtIn(.dock, style: 0), size: dockSize, at: MapPoint(x: 0.44, y: 0.5))
            try drawing.place(.builtIn(.dock, style: 0), size: dockSize, at: MapPoint(x: 0.56, y: 0.5))
        }
        if bridge { try drawing.place(.builtIn(.bridge, style: 0), size: .large, at: MapPoint(x: 0.5, y: 0.9)) }
        return drawing
    }

    func testAShipSailsFromDockToDock() throws {
        XCTAssertNil(MapTerrainMap(drawing: try strait(docks: false), aspect: square)
            .route(from: MapPoint(x: 0.2, y: 0.5), to: MapPoint(x: 0.8, y: 0.5), mapMiles: 100, mph: 3),
                     "no docks, no bridge: no way over")
        let terrain = MapTerrainMap(drawing: try strait(), aspect: square)
        XCTAssertFalse(terrain.docks.isEmpty)
        let route = try XCTUnwrap(terrain.route(from: MapPoint(x: 0.2, y: 0.5), to: MapPoint(x: 0.8, y: 0.5),
                                                mapMiles: 100, mph: 3))
        XCTAssertTrue(route.goesBySea)
        XCTAssertEqual(route.seaLegs.count, 1)
        XCTAssertGreaterThan(route.seaMiles, 7, "at least across the water")
        XCTAssertLessThan(route.seaMiles, route.miles)
        XCTAssertEqual(route.points.first, MapPoint(x: 0.2, y: 0.5))
        XCTAssertEqual(route.points.last, MapPoint(x: 0.8, y: 0.5))
    }

    func testTheShipSailsAtAMedievalShipsSpeed() throws {
        XCTAssertEqual(MapRoute.shipMph, 4)
        let terrain = MapTerrainMap(drawing: try strait(), aspect: square)
        // Dock to dock, 12 miles: about 3 hours under sail whatever the party's own speed.
        let walking = try XCTUnwrap(terrain.route(from: MapPoint(x: 0.44, y: 0.5), to: MapPoint(x: 0.56, y: 0.5),
                                                  mapMiles: 100, mph: 3))
        XCTAssertEqual(walking.seaMiles, 12, accuracy: 1)
        XCTAssertEqual(walking.hours, walking.seaMiles / MapRoute.shipMph, accuracy: 0.01)
        let riding = try XCTUnwrap(terrain.route(from: MapPoint(x: 0.44, y: 0.5), to: MapPoint(x: 0.56, y: 0.5),
                                                 mapMiles: 100, mph: 5))
        XCTAssertEqual(riding.hours, walking.hours, accuracy: 0.01)
    }

    func testOneDockAloneIsNoWayOver() throws {
        var drawing = try strait(docks: false)
        try drawing.place(.builtIn(.dock, style: 0), size: .medium, at: MapPoint(x: 0.44, y: 0.5))
        XCTAssertNil(MapTerrainMap(drawing: drawing, aspect: square)
            .route(from: MapPoint(x: 0.2, y: 0.5), to: MapPoint(x: 0.8, y: 0.5), mapMiles: 100, mph: 3),
                     "a ship can only put the party ashore at another dock")
    }

    func testTheShipIsTakenOnlyWhenItIsQuicker() throws {
        // Small docks that stop at the shore, so the whole 8 miles of water is sailed (2 hours).
        let terrain = MapTerrainMap(drawing: try strait(dockSize: .small, bridge: true), aspect: square)
        // On foot the long walk round by the bridge is far slower than sailing across.
        let walking = try XCTUnwrap(terrain.route(from: MapPoint(x: 0.2, y: 0.5), to: MapPoint(x: 0.8, y: 0.5),
                                                  mapMiles: 100, mph: 3))
        XCTAssertTrue(walking.goesBySea)
        // A very fast flyer (60 mph) gets round by the bridge (about 100 miles, under 2 hours) sooner than
        // riding to the docks and sailing across (about 3 hours).
        let galloping = try XCTUnwrap(terrain.route(from: MapPoint(x: 0.2, y: 0.5), to: MapPoint(x: 0.8, y: 0.5),
                                                    mapMiles: 100, mph: 60))
        XCTAssertFalse(galloping.goesBySea)
        XCTAssertTrue(galloping.points.contains { $0.y > 0.85 }, "by way of the bridge")
    }

    func testADiagonalRiverCantBeSlippedThrough() {
        var drawing = MapDrawing()
        drawing.addStroke(straight(.river, from: (0, 0), to: (1, 1)))
        let terrain = MapTerrainMap(drawing: drawing, aspect: square)
        XCTAssertNil(terrain.route(from: MapPoint(x: 0.8, y: 0.2), to: MapPoint(x: 0.2, y: 0.8), mapMiles: 100, mph: 3))
    }

    func testFasterPartiesGetThereSooner() throws {
        let terrain = MapTerrainMap(drawing: nil, aspect: square)
        let walk = try XCTUnwrap(terrain.route(from: MapPoint(x: 0.1, y: 0.1), to: MapPoint(x: 0.9, y: 0.9), mapMiles: 300, mph: 3))
        let carriage = try XCTUnwrap(terrain.route(from: MapPoint(x: 0.1, y: 0.1), to: MapPoint(x: 0.9, y: 0.9), mapMiles: 300, mph: 6))
        XCTAssertEqual(carriage.hours * 2, walk.hours, accuracy: 0.01)
        XCTAssertEqual(walk.miles, carriage.miles, accuracy: 0.01)
        XCTAssertNil(terrain.route(from: MapPoint(x: 0.1, y: 0.1), to: MapPoint(x: 0.9, y: 0.9), mapMiles: 300, mph: 0))
    }

    func testTheSameSpotIsNoJourney() throws {
        let terrain = MapTerrainMap(drawing: nil, aspect: square)
        let route = try XCTUnwrap(terrain.route(from: MapPoint(x: 0.5, y: 0.5), to: MapPoint(x: 0.501, y: 0.5), mapMiles: 100, mph: 3))
        XCTAssertEqual(route.miles, 0)
        XCTAssertEqual(route.travelTime.description, "Under an hour")
    }

    func testAWholeMapRouteIsQuick() {
        var painted = MapTerrainGrid(aspect: 4.0 / 3.0)
        for i in 0..<12 {
            painted.paint(MapTerrain.paintable[i % 6 + 1], at: MapPoint(x: Double(i) / 12, y: 0.5), radius: 0.06, aspect: 4.0 / 3.0)
        }
        let terrain = MapTerrainMap(drawing: MapDrawing(terrain: painted), aspect: 4.0 / 3.0)
        measure {
            _ = terrain.route(from: MapPoint(x: 0.01, y: 0.01), to: MapPoint(x: 0.99, y: 0.99), mapMiles: 2_000, mph: 3)
        }
    }
}
