import XCTest
@testable import CrusadersKit

/// The map builder's drawing: lines, placed assets with names, labels, the eraser, undo and how much room it takes.
final class MapDrawingTests: XCTestCase {
    private func line(_ pen: MapPen = .coast, from a: (Double, Double), to b: (Double, Double), steps: Int = 10) -> MapStroke {
        let points = (0...steps).map { i -> MapPoint in
            let t = Double(i) / Double(steps)
            return MapPoint(x: a.0 + (b.0 - a.0) * t, y: a.1 + (b.1 - a.1) * t)
        }
        return MapStroke(pen: pen, points: points)
    }

    private let castle = MapAssetSource.builtIn(.castle, style: 0)

    func testPointsStayOnTheMap() {
        let point = MapPoint(x: -0.5, y: 1.7)
        XCTAssertEqual(point.x, 0)
        XCTAssertEqual(point.y, 1)
        XCTAssertEqual(MapPoint(x: .nan, y: 0.25).x, 0.5)
    }

    func testFinishedLinesDropPointsTooCloseTogether() {
        var drawing = MapDrawing()
        // A slow finger: 1,000 points over a short line.
        drawing.addStroke(line(from: (0.1, 0.1), to: (0.3, 0.1), steps: 999))
        let kept = drawing.strokes[0].points
        XCTAssertLessThan(kept.count, 120)
        XCTAssertEqual(kept.first, MapPoint(x: 0.1, y: 0.1))
        XCTAssertEqual(kept.last?.x ?? 0, 0.3, accuracy: 0.000_001)
        // A tap with no points is ignored; a single dot is kept.
        drawing.addStroke(MapStroke(pen: .coast, points: []))
        drawing.addStroke(MapStroke(pen: .coast, points: [MapPoint(x: 0.5, y: 0.5)]))
        XCTAssertEqual(drawing.strokes.count, 2)
    }

    func testStrokesSaveCompactlyAndComeBackTheSame() throws {
        let stroke = MapStroke(pen: .river, size: .bold, points: [MapPoint(x: 0, y: 1), MapPoint(x: 0.25, y: 0.75), MapPoint(x: 1, y: 0)])
        let decoded = try JSONDecoder().decode(MapStroke.self, from: JSONEncoder().encode(stroke))
        XCTAssertEqual(decoded.id, stroke.id)
        XCTAssertEqual(decoded.pen, .river)
        XCTAssertEqual(decoded.size, .bold)
        XCTAssertEqual(decoded.points.count, 3)
        for (a, b) in zip(decoded.points, stroke.points) {
            XCTAssertEqual(a.x, b.x, accuracy: 0.000_02)
            XCTAssertEqual(a.y, b.y, accuracy: 0.000_02)
        }
        // 4 bytes a point: a 1,000-point line is a few KB, not tens of KB.
        XCTAssertLessThan(try JSONEncoder().encode(line(from: (0, 0), to: (1, 1), steps: 999)).count, 6_500)
    }

    func testTheSizeEstimateIsNeverBelowTheRealSize() throws {
        var drawing = MapDrawing()
        for i in 0..<20 {
            drawing.addStroke(line(.road, from: (0, Double(i) / 20), to: (1, Double(i) / 20), steps: 400))
        }
        for kind in MapAssetKind.allCases {
            try drawing.place(.builtIn(kind, style: 2), name: "\(kind.label) of the North", at: MapPoint(x: 0.2, y: 0.7))
        }
        try drawing.place(.custom(UUID()), at: MapPoint(x: 0.3, y: 0.3))
        try drawing.place(.label, name: "The Sea of Glass", size: .large, at: MapPoint(x: 0.2, y: 0.8))
        let real = try JSONEncoder().encode(drawing).count
        XCTAssertGreaterThanOrEqual(drawing.estimatedBytes, real)
        XCTAssertLessThan(drawing.estimatedBytes, real * 2)
    }

    func testAssetsCanBeNamedOrLeftUnnamedButLabelsNeedText() throws {
        var drawing = MapDrawing()
        let keep = try drawing.place(castle, name: "  Highkeep ", at: MapPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(keep.name, "Highkeep")
        let trees = try drawing.place(.builtIn(.forest, style: 0), at: MapPoint(x: 0.2, y: 0.2))
        XCTAssertEqual(trees.name, "", "a name is optional")
        XCTAssertThrowsError(try drawing.place(.label, name: "   ", at: MapPoint(x: 0.5, y: 0.5))) {
            XCTAssertEqual($0 as? MapDrawingError, .emptyLabel)
        }
        XCTAssertThrowsError(try drawing.place(castle, name: String(repeating: "a", count: 61), at: MapPoint(x: 0, y: 0))) {
            XCTAssertEqual($0 as? MapDrawingError, .labelTooLong(limit: 60))
        }

        try drawing.edit(trees.id, name: "Mirkwood", size: .large)
        XCTAssertEqual(drawing.asset(id: trees.id)?.name, "Mirkwood")
        XCTAssertEqual(drawing.asset(id: trees.id)?.size, .large)
        try drawing.edit(keep.id, name: "", size: .small)
        XCTAssertEqual(drawing.asset(id: keep.id)?.name, "", "a blank name takes the name off")
        XCTAssertThrowsError(try drawing.edit(UUID(), name: "x", size: .small)) {
            XCTAssertEqual($0 as? MapDrawingError, .itemNotFound)
        }
    }

    func testStylesStayWithinWhatTheAssetHas() throws {
        var drawing = MapDrawing()
        let keep = try drawing.place(.builtIn(.castle, style: 7), at: MapPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(keep.source, .builtIn(.castle, style: 2))
        try drawing.edit(keep.id, name: "", size: .medium, style: 1)
        XCTAssertEqual(drawing.asset(id: keep.id)?.source, .builtIn(.castle, style: 1))
        let well = try drawing.place(.builtIn(.well, style: 2), at: MapPoint(x: 0.1, y: 0.1))
        XCTAssertEqual(well.source, .builtIn(.well, style: 0), "the well has one style")
    }

    func testAssetsCanBeMovedAndPickedByTapping() throws {
        var drawing = MapDrawing()
        let keep = try drawing.place(castle, at: MapPoint(x: 0.2, y: 0.2))
        let label = try drawing.place(.label, name: "Northreach", at: MapPoint(x: 0.8, y: 0.8))
        XCTAssertEqual(drawing.item(near: MapPoint(x: 0.21, y: 0.2)), keep.id)
        XCTAssertEqual(drawing.item(near: MapPoint(x: 0.79, y: 0.81)), label.id)
        XCTAssertNil(drawing.item(near: MapPoint(x: 0.5, y: 0.5)))

        drawing.moveItem(keep.id, to: MapPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(drawing.asset(id: keep.id)?.position, MapPoint(x: 0.5, y: 0.5))
        drawing.removeItem(keep.id)
        XCTAssertEqual(drawing.assets.map(\.id), [label.id])
    }

    func testTheEraserTakesAwayWhateverItTouches() throws {
        var drawing = MapDrawing()
        drawing.addStroke(line(from: (0.1, 0.5), to: (0.9, 0.5)))
        drawing.addStroke(line(.river, from: (0.5, 0.1), to: (0.5, 0.3)))
        try drawing.place(.builtIn(.mountains, style: 0), at: MapPoint(x: 0.2, y: 0.9))
        try drawing.place(.label, name: "Here", at: MapPoint(x: 0.9, y: 0.9))

        // Rubbing the middle of the first line, between its points, erases it but not the river above.
        XCTAssertTrue(drawing.erase(near: MapPoint(x: 0.53, y: 0.51), radius: 0.02))
        XCTAssertEqual(drawing.strokes.map(\.pen), [.river])
        XCTAssertFalse(drawing.erase(near: MapPoint(x: 0.6, y: 0.65), radius: 0.02))
        drawing.erase(near: MapPoint(x: 0.21, y: 0.9), radius: 0.02)
        drawing.erase(near: MapPoint(x: 0.9, y: 0.9), radius: 0.02)
        XCTAssertTrue(drawing.assets.isEmpty)
    }

    func testDeletingAnImportedAssetTakesItOffTheMaps() throws {
        let imported = UUID()
        var book = WorldMapBook()
        let map = try book.addMap(title: "Realm")
        var drawing = MapDrawing()
        try drawing.place(.custom(imported), at: MapPoint(x: 0.5, y: 0.5))
        try drawing.place(.custom(imported), at: MapPoint(x: 0.6, y: 0.5))
        try drawing.place(castle, at: MapPoint(x: 0.1, y: 0.1))
        try book.setDrawing(drawing, ofMap: map.id)
        book.removeCustomAsset(imported)
        XCTAssertEqual(book.map(id: map.id)?.drawing?.assets.map(\.source), [castle])
    }

    // MARK: Undo

    func testUndoAndRedoStepThroughChanges() throws {
        var session = MapDrawingSession()
        XCTAssertFalse(session.canUndo)
        session.change { $0.addStroke(line(from: (0, 0), to: (1, 1))) }
        try session.change { try $0.place(.builtIn(.forest, style: 0), at: MapPoint(x: 0.5, y: 0.5)) }
        // Erasing nothing isn't a step.
        session.change { $0.erase(near: MapPoint(x: 0.9, y: 0.1), radius: 0.01) }
        XCTAssertEqual(session.drawing.assets.count, 1)

        session.undo()
        XCTAssertTrue(session.drawing.assets.isEmpty)
        XCTAssertEqual(session.drawing.strokes.count, 1)
        XCTAssertTrue(session.canRedo)
        session.redo()
        XCTAssertEqual(session.drawing.assets.count, 1)
        session.undo()
        session.undo()
        XCTAssertTrue(session.drawing.isEmpty)
        XCTAssertFalse(session.canUndo)

        // A new change after undo clears redo.
        session.redo()
        try session.change { try $0.place(.builtIn(.port, style: 0), at: MapPoint(x: 0.1, y: 0.1)) }
        XCTAssertFalse(session.canRedo)

        // A failed change changes nothing.
        XCTAssertThrowsError(try session.change { try $0.place(.label, name: "", at: MapPoint(x: 0, y: 0)) })
        XCTAssertFalse(session.drawing.assets.contains(where: \.isLabel))
    }

    func testOneDragIsOneUndoStep() throws {
        var session = MapDrawingSession()
        let keep = try session.change { try $0.place(castle, at: MapPoint(x: 0.1, y: 0.1)) }
        for step in 1...10 {
            session.liveChange { $0.moveItem(keep.id, to: MapPoint(x: 0.1 + Double(step) * 0.05, y: 0.1)) }
        }
        XCTAssertEqual(session.drawing.asset(id: keep.id)?.position.x ?? 0, 0.6, accuracy: 0.000_001)
        session.endLiveChange()
        session.undo()
        XCTAssertEqual(session.drawing.asset(id: keep.id)?.position, MapPoint(x: 0.1, y: 0.1))
        session.undo()
        XCTAssertTrue(session.drawing.isEmpty)
        // A drag that changes nothing isn't a step.
        session.liveChange { $0.erase(near: MapPoint(x: 0.5, y: 0.5), radius: 0.01) }
        session.endLiveChange()
        XCTAssertFalse(session.canUndo)
    }

    func testUndoGoesBackAtMostFiftySteps() throws {
        var session = MapDrawingSession()
        for i in 0..<60 {
            try session.change { try $0.place(.builtIn(.town, style: 0), at: MapPoint(x: Double(i) / 60, y: 0.5)) }
        }
        for _ in 0..<60 { session.undo() }
        XCTAssertEqual(session.drawing.assets.count, 10)
    }

    // MARK: On a map

    func testTheBuilderSavesBackgroundScaleAndDrawingTogether() throws {
        var book = WorldMapBook()
        let map = try book.addMap(title: "The Realm")
        XCTAssertFalse(book.map(id: map.id)!.hasArtwork)
        XCTAssertNil(book.map(id: map.id)?.scaleMiles)
        var drawing = MapDrawing()
        try drawing.place(.builtIn(.mountains, style: 0), name: "Greyspine", at: MapPoint(x: 0.3, y: 0.3))
        try book.saveBuilder(ofMap: map.id, background: .seaChart, scaleMiles: 50_000, drawing: drawing)
        let saved = try XCTUnwrap(book.map(id: map.id))
        XCTAssertEqual(saved.drawing, drawing)
        XCTAssertEqual(saved.background, .seaChart)
        XCTAssertEqual(saved.scaleMiles, 8_000, "kept within a whole world")
        XCTAssertTrue(saved.hasArtwork)
        XCTAssertEqual(saved.assetSet, .world)

        try book.setDrawing(MapDrawing(), ofMap: map.id)
        XCTAssertNil(book.map(id: map.id)?.drawing, "an empty drawing is removed")
        XCTAssertThrowsError(try book.saveBuilder(ofMap: UUID(), background: nil, scaleMiles: 5, drawing: drawing)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .mapNotFound)
        }
    }

    func testAHugeDrawingIsRefusedAndNothingIsSaved() throws {
        var book = WorldMapBook()
        let map = try book.addMap(title: "Too much")
        var drawing = MapDrawing()
        for i in 0..<60 {
            drawing.strokes.append(line(from: (0, Double(i) / 60), to: (1, Double(i) / 60), steps: 1000))
        }
        XCTAssertGreaterThan(drawing.estimatedBytes, MapDrawingLimits.maxBytes)
        XCTAssertThrowsError(try book.saveBuilder(ofMap: map.id, background: .parchment, scaleMiles: 5, drawing: drawing)) {
            XCTAssertEqual($0 as? MapDrawingError, .drawingTooBig)
        }
        XCTAssertNil(book.map(id: map.id)?.drawing)
        XCTAssertNil(book.map(id: map.id)?.background, "the background and scale wait for the drawing")
        XCTAssertNil(book.map(id: map.id)?.scaleMiles)
    }

    func testACharactersDrawingsShareTheRoomWithTheirMapPictures() throws {
        var library = CampaignLibrary()
        let a = try library.addMap(title: "A")
        let b = try library.addMap(title: "B")
        try library.setPicture(Data(count: 200_000), ofMap: a.id)
        try library.setPicture(Data(count: 200_000), ofMap: b.id)
        var drawing = MapDrawing()
        for i in 0..<12 {
            drawing.strokes.append(line(from: (0, Double(i) / 12), to: (1, Double(i) / 12), steps: 1000))
        }
        XCTAssertGreaterThan(drawing.estimatedBytes, 50_000)
        XCTAssertThrowsError(try library.setDrawing(drawing, ofMap: a.id)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .mapPicturesFull)
        }
        try library.setPicture(nil, ofMap: b.id)
        try library.setDrawing(drawing, ofMap: a.id)
        XCTAssertEqual(library.mapPictureBytes, 200_000 + drawing.estimatedBytes)
        XCTAssertThrowsError(try library.setPicture(Data(count: 200_000), ofMap: b.id)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .mapPicturesFull)
        }
    }

    func testTheDMsMapsEachHaveTheirOwnRoom() throws {
        var library = DungeonMasterLibrary()
        let map = try library.changeMaps { try $0.addMap(title: "The Realm") }
        try library.changeMaps { try $0.setPicture(Data(count: MapPictureLimits.maxBytes), ofMap: map.id) }
        var drawing = MapDrawing()
        for i in 0..<20 {
            drawing.strokes.append(line(from: (0, Double(i) / 20), to: (1, Double(i) / 20), steps: 1000))
        }
        // Two more maps with full pictures: more than a character could hold, but the DM has no shared cap.
        for title in ["The Coast", "The Underdark"] {
            let other = try library.changeMaps { try $0.addMap(title: title) }
            try library.changeMaps { try $0.setPicture(Data(count: MapPictureLimits.maxBytes), ofMap: other.id) }
        }
        try library.changeMaps { try $0.setDrawing(drawing, ofMap: map.id) }
        XCTAssertGreaterThan(library.mapBook.pictureBytes, MapPictureLimits.totalBytes)
        XCTAssertEqual(library.maps[0].drawing?.strokes.count, 20)
    }

    func testMapsSavedBeforeTheBuilderStillLoadAndBuiltMapsSurviveSaving() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"Old map","places":[]}"#
        let map = try JSONDecoder().decode(WorldMap.self, from: Data(old.utf8))
        XCTAssertEqual(map.title, "Old map")
        XCTAssertNil(map.drawing)
        XCTAssertNil(map.background)
        XCTAssertNil(map.scaleMiles)

        var built = map
        var drawing = MapDrawing()
        drawing.addStroke(line(.border, from: (0.1, 0.1), to: (0.9, 0.9)))
        try drawing.place(.builtIn(.house, style: 2), name: "Mayor's house", size: .large, at: MapPoint(x: 0.4, y: 0.6))
        try drawing.place(.custom(UUID()), name: "Dragon roost", at: MapPoint(x: 0.6, y: 0.6))
        try drawing.place(.label, name: "Old Town", at: MapPoint(x: 0.4, y: 0.7))
        built.drawing = drawing
        built.background = .agedParchment
        built.scaleMiles = 1.5
        let decoded = try JSONDecoder().decode(WorldMap.self, from: JSONEncoder().encode(built))
        XCTAssertEqual(decoded.drawing?.assets, drawing.assets)
        XCTAssertEqual(decoded.drawing?.strokes.first?.pen, .border)
        XCTAssertEqual(decoded.background, .agedParchment)
        XCTAssertEqual(decoded.scaleMiles, 1.5)
    }

    func testThingsANewerAppAddsAreSkippedNotFatal() throws {
        let json = #"""
        {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"From the future","places":[],"background":"glowingRunes",
         "drawing":{"strokes":[],"assets":[
           {"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","source":{"builtIn":{"_0":"dragonLair","style":0}},
            "name":"","size":"medium","position":{"x":0.5,"y":0.5}},
           {"id":"8F9619FF-8B86-D011-B42D-00C04FC964FF","source":{"label":{}},
            "name":"Kept","size":"medium","position":{"x":0.5,"y":0.5}}]}}
        """#
        let map = try JSONDecoder().decode(WorldMap.self, from: Data(json.utf8))
        XCTAssertNil(map.background)
        XCTAssertEqual(map.drawing?.assets.map(\.name), ["Kept"])
    }
}
