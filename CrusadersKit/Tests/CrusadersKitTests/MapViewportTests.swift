import XCTest
@testable import CrusadersKit

/// Zooming the map editor: the map under your fingers stays under them, the view never leaves the map, and the
/// tools (placing, painting, rubbing out, lines) land on the right spot at any zoom.
final class MapViewportTests: XCTestCase {
    private func assertPoint(_ point: MapPoint, _ x: Double, _ y: Double, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(point.x, x, accuracy: 0.000_001, file: file, line: line)
        XCTAssertEqual(point.y, y, accuracy: 0.000_001, file: file, line: line)
    }

    func testAtTheStartTheWholeMapShows() {
        let viewport = MapViewport()
        XCTAssertEqual(viewport.zoom, 1)
        XCTAssertFalse(viewport.isZoomedIn)
        XCTAssertEqual(viewport.label, "1×")
        assertPoint(viewport.mapPoint(canvasX: 0.25, canvasY: 0.75), 0.25, 0.75)
    }

    func testZoomingKeepsTheSpotUnderTheFingersStill() {
        var viewport = MapViewport()
        // Pinch out around a castle at (0.8, 0.3).
        viewport.zoom(by: 2, anchorX: 0.8, anchorY: 0.3)
        XCTAssertEqual(viewport.zoom, 2)
        assertPoint(viewport.mapPoint(canvasX: 0.8, canvasY: 0.3), 0.8, 0.3)
        // The canvas now shows half the map each way.
        assertPoint(viewport.mapPoint(canvasX: 0, canvasY: 0), 0.4, 0.15)
        // Again, around another spot.
        let before = viewport.mapPoint(canvasX: 0.5, canvasY: 0.5)
        viewport.zoom(by: 1.5, anchorX: 0.5, anchorY: 0.5)
        assertPoint(viewport.mapPoint(canvasX: 0.5, canvasY: 0.5), before.x, before.y)
    }

    func testCanvasPositionsAndMapPointsAgree() {
        var viewport = MapViewport()
        viewport.zoom(by: 3, anchorX: 0.4, anchorY: 0.6)
        let castle = MapPoint(x: 0.42, y: 0.58)
        let onCanvas = viewport.canvasPosition(of: castle)
        assertPoint(viewport.mapPoint(canvasX: onCanvas.x, canvasY: onCanvas.y), castle.x, castle.y)
    }

    func testZoomStaysBetweenTheWholeMapAndSixTimes() {
        var viewport = MapViewport()
        viewport.zoom(by: 0.2)
        XCTAssertEqual(viewport.zoom, 1)
        viewport.zoom(by: 100)
        XCTAssertEqual(viewport.zoom, MapViewport.maximumZoom)
        XCTAssertFalse(viewport.canZoomIn)
        viewport.zoom(by: .nan)
        XCTAssertEqual(viewport.zoom, MapViewport.maximumZoom)
        XCTAssertEqual(MapViewport(zoom: 0).zoom, 1)
    }

    func testTheViewNeverLeavesTheMap() {
        var viewport = MapViewport()
        viewport.zoom(by: 2, anchorX: 1, anchorY: 1)
        // Zoomed into the bottom-right corner: the corner is still the corner.
        assertPoint(viewport.mapPoint(canvasX: 1, canvasY: 1), 1, 1)
        // Sliding further right and down goes nowhere.
        viewport.pan(dx: -0.8, dy: -0.8)
        assertPoint(viewport.mapPoint(canvasX: 1, canvasY: 1), 1, 1)
        // Sliding the map right (finger moves right) shows more of the left.
        viewport.pan(dx: 0.5, dy: 0)
        assertPoint(viewport.mapPoint(canvasX: 0, canvasY: 0), 0.25, 0.5)
        viewport.pan(dx: 5, dy: 5)
        assertPoint(viewport.mapPoint(canvasX: 0, canvasY: 0), 0, 0)
        // Zoomed all the way out, nothing slides.
        var whole = MapViewport()
        whole.pan(dx: 0.3, dy: -0.3)
        assertPoint(whole.mapPoint(canvasX: 0, canvasY: 0), 0, 0)
    }

    func testZoomingOutFromACornerPullsBackOntoTheMap() {
        var viewport = MapViewport()
        viewport.zoom(by: 4, anchorX: 1, anchorY: 0)
        viewport.zoom(by: 0.5, anchorX: 0, anchorY: 1)
        XCTAssertEqual(viewport.zoom, 2)
        XCTAssertGreaterThanOrEqual(viewport.originX, 0)
        XCTAssertLessThanOrEqual(viewport.originX, 0.5)
        XCTAssertLessThanOrEqual(viewport.originY, 0.5)
        viewport.reset()
        XCTAssertEqual(viewport, MapViewport())
    }

    func testAPinchFollowsTheFingers() {
        var viewport = MapViewport()
        viewport.zoom(by: 2)
        let underFingers = viewport.mapPoint(canvasX: 0.4, canvasY: 0.4)
        // Fingers spread a little and slide right together.
        viewport.pinch(scale: 1.25, fromX: 0.4, fromY: 0.4, toX: 0.5, toY: 0.45)
        XCTAssertEqual(viewport.zoom, 2.5, accuracy: 0.000_001)
        assertPoint(viewport.mapPoint(canvasX: 0.5, canvasY: 0.45), underFingers.x, underFingers.y)
    }

    func testTheZoomBadgeReadsWell() {
        XCTAssertEqual(MapViewport(zoom: 2).label, "2×")
        XCTAssertEqual(MapViewport(zoom: 2.25).label, "2.3×")
        XCTAssertEqual(MapViewport(zoom: 1.5).label, "1.5×")
    }

    // MARK: Tools at any zoom

    func testPlacingWhileZoomedLandsWhereYouTapped() throws {
        var viewport = MapViewport()
        viewport.zoom(by: 4, anchorX: 0.25, anchorY: 0.25)
        var drawing = MapDrawing()
        // Tap the middle of the canvas.
        let spot = viewport.mapPoint(canvasX: 0.5, canvasY: 0.5)
        let castle = try drawing.place(.builtIn(.castle, style: 0), at: spot)
        let shown = viewport.canvasPosition(of: castle.position)
        XCTAssertEqual(shown.x, 0.5, accuracy: 0.000_001)
        XCTAssertEqual(shown.y, 0.5, accuracy: 0.000_001)
        // At 4× the canvas middle is a quarter of the way across from the top-left of the zoomed window.
        XCTAssertEqual(castle.position.x, 0.25 + (0.5 - 0.25) / 4, accuracy: 0.000_001)
    }

    func testToolsKeepAFingertipsReachOnScreen() {
        var viewport = MapViewport()
        XCTAssertEqual(viewport.mapReach(0.03), 0.03, accuracy: 0.000_001)
        viewport.zoom(by: 3)
        XCTAssertEqual(viewport.mapReach(0.03), 0.01, accuracy: 0.000_001)
    }

    func testTheEraserOnlyTakesWhatIsUnderTheFingerWhenZoomedIn() throws {
        func rubOut(at zoom: Double) throws -> (castle: Bool, tower: Bool) {
            var drawing = MapDrawing()
            let castle = try drawing.place(.builtIn(.castle, style: 0), size: .small, at: MapPoint(x: 0.5, y: 0.5))
            // 0.04 of the map away: under the finger at 1×, a long way off at 6×.
            let tower = try drawing.place(.builtIn(.tower, style: 0), size: .small, at: MapPoint(x: 0.54, y: 0.5))
            drawing.erase(near: MapPoint(x: 0.5, y: 0.5), radius: MapViewport(zoom: zoom).mapReach(0.025))
            return (drawing.asset(id: castle.id) == nil, drawing.asset(id: tower.id) == nil)
        }
        let whole = try rubOut(at: 1)
        XCTAssertTrue(whole.castle)
        XCTAssertTrue(whole.tower)
        let zoomed = try rubOut(at: 6)
        XCTAssertTrue(zoomed.castle)
        XCTAssertFalse(zoomed.tower)
    }

    func testTheBrushPaintsFinerWhenZoomedInButAlwaysPaints() {
        var viewport = MapViewport()
        XCTAssertEqual(viewport.brushRadius(0.03), 0.03, accuracy: 0.000_001)
        viewport.zoom(by: 2)
        XCTAssertEqual(viewport.brushRadius(0.03), 0.015, accuracy: 0.000_001)
        viewport.zoom(by: 100)
        XCTAssertEqual(viewport.brushRadius(0.015), MapViewport.smallestBrush, accuracy: 0.000_001)

        // The smallest brush still paints the cell it lands in, wherever it lands.
        let aspect = 1.5
        for spot in [MapPoint(x: 0.5, y: 0.5), MapPoint(x: 0.123, y: 0.877), MapPoint(x: 0.0031, y: 0.9999)] {
            var drawing = MapDrawing()
            drawing.paintTerrain(.forest, from: spot, to: spot, radius: viewport.brushRadius(0.015), aspect: aspect)
            let grid = drawing.terrain
            XCTAssertNotNil(grid, "\(spot)")
            if let grid {
                let cell = grid.cell(at: spot)
                XCTAssertEqual(grid[cell.column, cell.row], .forest, "\(spot)")
            }
        }
    }

    func testLinesDrawnZoomedInKeepTheirDetail() {
        // A wiggly line 0.01 of the map long, with points 0.0005 apart: lost at 1×, kept at 6×.
        let points = (0...20).map { MapPoint(x: 0.5 + Double($0) * 0.0005, y: 0.5 + ($0 % 2 == 0 ? 0 : 0.0004)) }
        let stroke = MapStroke(pen: .coast, points: points)
        var whole = MapDrawing()
        whole.addStroke(stroke, pointSpacing: MapViewport().pointSpacing)
        var zoomed = MapDrawing()
        zoomed.addStroke(stroke, pointSpacing: MapViewport(zoom: 6).pointSpacing)
        XCTAssertLessThan(whole.strokes[0].points.count, 8)
        XCTAssertEqual(zoomed.strokes[0].points.count, points.count)
    }

    func testCancellingADragLeavesTheDrawingAsItWas() throws {
        var session = MapDrawingSession()
        try session.change { _ = try $0.place(.builtIn(.castle, style: 0), at: MapPoint(x: 0.5, y: 0.5)) }
        let before = session.drawing
        // A finger starts painting, then a second finger lands: the paint so far is taken back.
        session.liveChange { $0.paintTerrain(.forest, from: MapPoint(x: 0.1, y: 0.1), to: MapPoint(x: 0.3, y: 0.1),
                                             radius: 0.03, aspect: 1.5) }
        XCTAssertNotEqual(session.drawing, before)
        session.cancelLiveChange()
        XCTAssertEqual(session.drawing, before)
        // Nothing new to undo: undo takes back the castle.
        session.undo()
        XCTAssertTrue(session.drawing.assets.isEmpty)
        // Cancelling with no drag going is harmless.
        session.cancelLiveChange()
        XCTAssertTrue(session.drawing.assets.isEmpty)
    }
}
