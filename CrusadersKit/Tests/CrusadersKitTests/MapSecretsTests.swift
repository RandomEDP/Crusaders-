import XCTest
@testable import CrusadersKit

/// Parts of a map the DM hides from players, the Reveal list, and what players get to see.
final class MapSecretsTests: XCTestCase {
    private func straight(_ pen: MapPen, from a: (Double, Double), to b: (Double, Double)) -> MapStroke {
        MapStroke(pen: pen, points: (0...20).map { i in
            let t = Double(i) / 20
            return MapPoint(x: a.0 + (b.0 - a.0) * t, y: a.1 + (b.1 - a.1) * t)
        })
    }

    func testHidingAndRevealingAssetsAndLines() throws {
        var drawing = MapDrawing()
        let lair = try drawing.place(.builtIn(.cave, style: 0), name: "Dragon's lair", at: MapPoint(x: 0.7, y: 0.3))
        let keep = try drawing.place(.builtIn(.castle, style: 0), at: MapPoint(x: 0.2, y: 0.2))
        drawing.addStroke(straight(.road, from: (0.1, 0.9), to: (0.9, 0.9)))
        let road = drawing.strokes[0].id
        XCTAssertFalse(drawing.hasHiddenParts)

        drawing.setHidden(lair.id, true)
        drawing.setHidden(road, true)
        XCTAssertTrue(drawing.hasHiddenParts)
        XCTAssertEqual(drawing.hiddenItems().map(\.title), ["Cave or dungeon: Dragon's lair", "Road line"])
        XCTAssertEqual(drawing.forPlayers.assets.map(\.id), [keep.id])
        XCTAssertTrue(drawing.forPlayers.strokes.isEmpty)

        drawing.reveal(lair.id)
        XCTAssertEqual(drawing.forPlayers.assets.count, 2)
        drawing.revealAll()
        XCTAssertFalse(drawing.hasHiddenParts)
        XCTAssertEqual(drawing.forPlayers.strokes.count, 1)
    }

    func testAHiddenAreaKeepsEverythingInsideFromPlayers() throws {
        var drawing = MapDrawing()
        let town = try drawing.place(.builtIn(.town, style: 0), name: "Oakvale", at: MapPoint(x: 0.2, y: 0.5))
        try drawing.place(.builtIn(.ruins, style: 0), name: "Lost city", at: MapPoint(x: 0.7, y: 0.5))
        drawing.addStroke(straight(.road, from: (0.1, 0.5), to: (0.9, 0.5)))
        drawing.paintTerrain(.swamp, from: MapPoint(x: 0.7, y: 0.6), to: MapPoint(x: 0.7, y: 0.6), radius: 0.05, aspect: 1)
        let area = try XCTUnwrap(drawing.hideArea(named: "The Cursed Wood", from: MapPoint(x: 0.6, y: 0.3), to: MapPoint(x: 0.9, y: 0.8)))
        XCTAssertNil(drawing.hideArea(named: "Oops", from: MapPoint(x: 0.1, y: 0.1), to: MapPoint(x: 0.105, y: 0.1)), "a tap isn't an area")

        let players = drawing.forPlayers
        XCTAssertEqual(players.assets.map(\.id), [town.id])
        // The road is cut at the edge of the area: only the stretch outside is left.
        XCTAssertEqual(players.strokes.count, 1)
        XCTAssertTrue(players.strokes[0].points.allSatisfy { $0.x < 0.6 })
        XCTAssertNil(players.terrain, "the swamp inside the area isn't given away")
        XCTAssertEqual(players.hiddenAreas.count, 1)
        XCTAssertEqual(players.hiddenAreas[0].name, "", "players never see the DM's name for it")
        XCTAssertEqual(drawing.hiddenItems().first?.title, "The Cursed Wood")

        drawing.reveal(area.id)
        XCTAssertEqual(drawing.forPlayers.assets.count, 2)
        XCTAssertNotNil(drawing.forPlayers.terrain)
    }

    func testALineThroughAnAreaKeepsBothEnds() {
        var drawing = MapDrawing()
        drawing.addStroke(straight(.river, from: (0, 0.5), to: (1, 0.5)))
        drawing.hideArea(named: "", from: MapPoint(x: 0.4, y: 0), to: MapPoint(x: 0.6, y: 1))
        XCTAssertEqual(drawing.hiddenAreas.first?.name, "Hidden area 1")
        let pieces = drawing.forPlayers.strokes
        XCTAssertEqual(pieces.count, 2)
        XCTAssertEqual(Set(pieces.map(\.id)).count, 2)
    }

    func testHiddenRoutesArentUsedForPlayers() throws {
        var drawing = MapDrawing()
        drawing.addStroke(straight(.river, from: (0.5, 0), to: (0.5, 1)))
        let bridge = try drawing.place(.builtIn(.bridge, style: 0), size: .small, at: MapPoint(x: 0.5, y: 0.5))
        drawing.setHidden(bridge.id, true)
        let start = MapPoint(x: 0.2, y: 0.5), end = MapPoint(x: 0.8, y: 0.5)
        XCTAssertNotNil(MapTerrainMap(drawing: drawing, aspect: 1).route(from: start, to: end, mapMiles: 100, mph: 3),
                        "the DM knows the bridge")
        XCTAssertNil(MapTerrainMap(drawing: drawing.forPlayers, aspect: 1).route(from: start, to: end, mapMiles: 100, mph: 3),
                     "the players don't")
    }

    func testHiddenPartsSaveAndOlderMapsLoad() throws {
        var drawing = MapDrawing()
        let keep = try drawing.place(.builtIn(.castle, style: 0), at: MapPoint(x: 0.2, y: 0.2))
        drawing.addStroke(straight(.border, from: (0, 0), to: (1, 1)))
        drawing.setHidden(keep.id, true)
        drawing.setHidden(drawing.strokes[0].id, true)
        drawing.hideArea(named: "North", from: MapPoint(x: 0, y: 0), to: MapPoint(x: 0.5, y: 0.5))
        // Saved points are rounded to the nearest 1/65535, so compare what one save gives with what two saves give.
        let decoded = try JSONDecoder().decode(MapDrawing.self, from: JSONEncoder().encode(drawing))
        XCTAssertEqual(try JSONDecoder().decode(MapDrawing.self, from: JSONEncoder().encode(decoded)), decoded)
        XCTAssertEqual(decoded.assets, drawing.assets)
        XCTAssertEqual(decoded.hiddenAreas, drawing.hiddenAreas)
        XCTAssertEqual(decoded.strokes.map(\.isHidden), [true])
        XCTAssertGreaterThanOrEqual(drawing.estimatedBytes, try JSONEncoder().encode(drawing).count)

        // Saved before hiding existed: nothing is hidden.
        let old = #"{"strokes":[],"assets":[{"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","source":{"label":{}},"name":"Kept","size":"medium","position":{"x":0.5,"y":0.5}}]}"#
        let loaded = try JSONDecoder().decode(MapDrawing.self, from: Data(old.utf8))
        XCTAssertEqual(loaded.assets.first?.isHidden, false)
        XCTAssertTrue(loaded.hiddenAreas.isEmpty)
        // Nothing hidden: no extra keys are written, so older versions read it the same.
        let plain = String(decoding: try JSONEncoder().encode(loaded), as: UTF8.self)
        XCTAssertFalse(plain.contains("hidden"))
    }

    func testHidingIsUndoable() throws {
        var session = MapDrawingSession()
        let keep = try session.change { try $0.place(.builtIn(.castle, style: 0), at: MapPoint(x: 0.2, y: 0.2)) }
        session.change { $0.setHidden(keep.id, true) }
        session.change { $0.hideArea(named: "West", from: MapPoint(x: 0, y: 0), to: MapPoint(x: 0.3, y: 0.3)) }
        XCTAssertEqual(session.drawing.hiddenItems().count, 2)
        session.undo()
        session.undo()
        XCTAssertFalse(session.drawing.hasHiddenParts)
    }
}
