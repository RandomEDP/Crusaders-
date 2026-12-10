import XCTest
@testable import CrusadersKit

private let towerPicture = Data(repeating: 7, count: 2_000)

private func builtMap(customAsset: UUID? = nil) -> WorldMap {
    var drawing = MapDrawing()
    drawing.assets = [
        MapPlacedAsset(source: .builtIn(.castle, style: 0), name: "Highkeep", position: MapPoint(x: 0.2, y: 0.2)),
        MapPlacedAsset(source: .builtIn(.bridge, style: 0), name: "Secret ford", position: MapPoint(x: 0.5, y: 0.5),
                       isHidden: true),
    ]
    if let customAsset {
        drawing.assets.append(MapPlacedAsset(source: .custom(customAsset), name: "Wizard tower",
                                             position: MapPoint(x: 0.7, y: 0.3)))
    }
    drawing.strokes = [MapStroke(pen: .river, points: [MapPoint(x: 0, y: 0), MapPoint(x: 1, y: 1)])]
    return WorldMap(title: "The Reach", places: [MapPlace(name: "Highkeep", kind: .settlement, x: 0.2, y: 0.2)],
                    drawing: drawing, background: .agedParchment, scaleMiles: 300, sharedTo: [.party])
}

final class MapFileTests: XCTestCase {
    func testASavedMapComesBackExactlyTheSame() throws {
        let tower = MapCustomAsset(name: "Wizard tower", picture: towerPicture)
        let unused = MapCustomAsset(name: "Unused", picture: towerPicture)
        let map = builtMap(customAsset: tower.id)
        let file = MapFile.make(from: map, shelf: MapAssetShelf(assets: [tower, unused]), campaignCode: "424242",
                                savedAt: Date(timeIntervalSince1970: 1_000))
        // Only the imported assets the map uses go in the file.
        XCTAssertEqual(file.assets, [tower])
        let read = try MapFile.decode(try file.encoded())
        XCTAssertEqual(read, file)
        XCTAssertEqual(read.map, map)
        // Hidden parts are kept: it's the DM's own copy.
        XCTAssertEqual(read.map.drawing?.assets.filter(\.isHidden).count, 1)
    }

    func testOtherFilesAreRefused() {
        XCTAssertThrowsError(try MapFile.decode(Data("not a map".utf8))) { XCTAssertEqual($0 as? MapFileError, .notAMapFile) }
        XCTAssertThrowsError(try MapFile.decode(Data("{}".utf8))) { XCTAssertEqual($0 as? MapFileError, .notAMapFile) }
    }

    func testAFileFromANewerAppAsksForAnUpdate() throws {
        var file = MapFile(map: WorldMap(title: "Later"))
        file.format = MapFile.currentFormat + 1
        XCTAssertThrowsError(try MapFile.decode(try file.encoded())) { XCTAssertEqual($0 as? MapFileError, .newerVersion) }
    }

    func testFileNamesAreSafe() {
        XCTAssertEqual(MapFile.fileName(for: "The Reach"), "The Reach.crusadersmap")
        XCTAssertEqual(MapFile.fileName(for: "North/South: Part 2?"), "North-South- Part 2-.crusadersmap")
        XCTAssertEqual(MapFile.fileName(for: "   "), "Map.crusadersmap")
    }

    func testOpeningAMapKeepsItsIDSoPlayersCopiesStillUpdate() throws {
        let map = builtMap()
        var book = WorldMapBook()
        let added = try book.addSaved(map, keepSharing: true, keepSource: false)
        XCTAssertEqual(added.id, map.id)
        XCTAssertEqual(added.sharedTo, [.party])
        XCTAssertEqual(added.drawing, map.drawing)
        XCTAssertEqual(added.places, map.places)
        XCTAssertEqual(book.maps.count, 1)
    }

    func testOpeningItTwiceMakesASecondCopy() throws {
        let map = builtMap()
        var book = WorldMapBook()
        try book.addSaved(map, keepSharing: true)
        let second = try book.addSaved(map, keepSharing: true)
        XCTAssertNotEqual(second.id, map.id)
        XCTAssertEqual(second.sharedTo, [], "Only the original follows the chats it was sent to")
        XCTAssertEqual(book.maps.count, 2)
    }

    func testOpeningInAnotherCampaignForgetsItsChats() throws {
        var book = WorldMapBook()
        let added = try book.addSaved(builtMap(), keepSharing: false)
        XCTAssertEqual(added.sharedTo, [])
    }

    func testAPlayersCopyOfADMMapKeepsFollowingTheDMOnce() throws {
        let source = SharedMapSource(mapID: UUID(), version: Date(timeIntervalSince1970: 5))
        let copy = WorldMap(title: "From the DM", picture: Data(repeating: 1, count: 1_000), sharedFrom: source)
        var book = WorldMapBook(pictureAllowance: MapPictureLimits.totalBytes)
        let first = try book.addSaved(copy, keepSharing: false)
        XCTAssertEqual(first.sharedFrom, source)
        let second = try book.addSaved(copy, keepSharing: false)
        XCTAssertNil(second.sharedFrom)
        // In the DM's library it's their own map.
        var dmBook = WorldMapBook()
        XCTAssertNil(try dmBook.addSaved(copy, keepSharing: false, keepSource: false).sharedFrom)
    }

    func testACharactersMapRoomStillCounts() throws {
        let big = WorldMap(title: "Huge", picture: Data(repeating: 1, count: 150_000))
        var book = WorldMapBook(pictureAllowance: 200_000)
        try book.addSaved(big, keepSharing: false)
        XCTAssertThrowsError(try book.addSaved(big, keepSharing: false)) {
            XCTAssertEqual($0 as? CampaignLibraryError, .mapPicturesFull)
        }
        XCTAssertEqual(book.maps.count, 1)
    }

    func testABlankTitleBecomesMap() throws {
        var book = WorldMapBook()
        XCTAssertEqual(try book.addSaved(WorldMap(title: "  "), keepSharing: false).title, "Map")
    }

    func testImportedAssetsGoBackOnTheShelf() throws {
        let tower = MapCustomAsset(name: "Wizard tower", picture: towerPicture)
        let file = MapFile.make(from: builtMap(customAsset: tower.id), shelf: MapAssetShelf(assets: [tower]),
                                campaignCode: nil)
        var shelf = MapAssetShelf()
        XCTAssertEqual(shelf.missing(from: file), [tower])
        XCTAssertEqual(try shelf.addAssets(from: file), [tower])
        XCTAssertEqual(shelf.asset(id: tower.id), tower)
        // Opening it again adds nothing.
        XCTAssertEqual(try shelf.addAssets(from: file), [])
        XCTAssertEqual(shelf.assets.count, 1)
    }

    func testAFullShelfRefusesTheMapsAssets() throws {
        let tower = MapCustomAsset(name: "Wizard tower", picture: towerPicture)
        let file = MapFile.make(from: builtMap(customAsset: tower.id), shelf: MapAssetShelf(assets: [tower]),
                                campaignCode: nil)
        let full = (0..<MapAssetShelf.maxAssets).map { MapCustomAsset(name: "Asset \($0)", picture: towerPicture) }
        var shelf = MapAssetShelf(assets: full)
        XCTAssertThrowsError(try shelf.addAssets(from: file)) {
            XCTAssertEqual($0 as? MapFileError, .shelfFull(needed: 1, limit: MapAssetShelf.maxAssets))
        }
        XCTAssertEqual(shelf.assets.count, MapAssetShelf.maxAssets)
    }
}
