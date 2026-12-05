import XCTest
import UIKit
import CrusadersKit
@testable import Crusaders

/// The map builder from the app's side: saving a built map, the DM's shelf of imported assets (kept beside the
/// characters in the private iCloud without disturbing them), and checking imported pictures.
@MainActor
final class WorldMapBuilderAppTests: XCTestCase {
    private func makeModel(_ directory: CampaignDirectory, store: DungeonMasterLibraryStore? = nil) -> AppModel {
        AppModel(campaigns: CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence()),
                 chat: CampaignChat(service: InMemoryChatService()), dungeonMasterLibraryStore: store)
    }

    private func dmTable(store: DungeonMasterLibraryStore? = nil) async throws -> (dm: AppModel, code: String) {
        let dm = makeModel(InMemoryCampaignDirectory(), store: store)
        let code = try await dm.createCampaign(name: "Tomb", yourName: "Dana").joinCode
        return (dm, code)
    }

    private func picture(clearBackground: Bool, size: CGFloat = 300) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = !clearBackground
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { context in
            if !clearBackground {
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            }
            UIColor.red.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: size * 0.25, y: size * 0.25, width: size * 0.5, height: size * 0.5))
        }
        return image.pngData()!
    }

    func testOnlyPicturesWithAClearBackgroundCanBeImported() throws {
        let cutOut = try XCTUnwrap(MapAssetPicture.prepare(data: picture(clearBackground: true)))
        XCTAssertTrue(cutOut.clearBackground)
        let photo = try XCTUnwrap(MapAssetPicture.prepare(data: picture(clearBackground: false)))
        XCTAssertFalse(photo.clearBackground)
        XCTAssertNil(MapAssetPicture.prepare(data: Data("not a picture".utf8)))
    }

    func testImportedPicturesAreShrunkAndKeepTheirClearBackground() throws {
        let big = try XCTUnwrap(MapAssetPicture.prepare(data: picture(clearBackground: true, size: 2000)))
        let image = try XCTUnwrap(UIImage(data: big.png))
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height) * image.scale, CGFloat(MapAssetShelf.maxPixelSize))
        XCTAssertLessThanOrEqual(big.png.count, MapAssetShelf.maxBytes)
        XCTAssertTrue(MapAssetShelf.hasClearBackground(alpha: MapAssetPicture.alphaValues(of: image)))
    }

    func testTheDMSavesABuiltMap() async throws {
        let t = try await dmTable()
        let owner = MapOwner.dungeonMaster(code: t.code)
        let map = try t.dm.updateMaps(of: owner) { try $0.addMap(title: "The Realm") }
        var drawing = MapDrawing()
        try drawing.place(.builtIn(.castle, style: 1), name: "Highkeep", at: MapPoint(x: 0.3, y: 0.4))
        try t.dm.saveMapBuilder(owner: owner, mapID: map.id, background: .seaChart, scaleMiles: 300, drawing: drawing)
        let saved = try XCTUnwrap(t.dm.maps(of: owner).map(id: map.id))
        XCTAssertEqual(saved.background, .seaChart)
        XCTAssertEqual(saved.scaleMiles, 300)
        XCTAssertEqual(saved.drawing?.assets.first?.name, "Highkeep")
    }

    func testImportedAssetsAreKeptForEveryMapAndSurviveARelaunch() async throws {
        let setup = try CharacterPersistence.inMemory(reason: nil)
        let store = try XCTUnwrap(setup.dungeonMasterLibraryStore)
        let t = try await dmTable(store: store)
        let owner = MapOwner.dungeonMaster(code: t.code)
        let prepared = try XCTUnwrap(MapAssetPicture.prepare(data: picture(clearBackground: true)))
        let dragon = try t.dm.importMapAsset(name: "Dragon roost", picture: prepared.png,
                                             clearBackground: prepared.clearBackground, sets: [.kingdom])
        XCTAssertThrowsError(try t.dm.importMapAsset(name: "Photo", picture: prepared.png, clearBackground: false, sets: [.kingdom])) {
            XCTAssertEqual($0 as? MapAssetError, .noClearBackground)
        }

        // Place it on a map, and make sure the map library and characters still load around it.
        let map = try t.dm.updateMaps(of: owner) { try $0.addMap(title: "The Realm") }
        var drawing = MapDrawing()
        try drawing.place(.custom(dragon.id), at: MapPoint(x: 0.5, y: 0.5))
        try t.dm.saveMapBuilder(owner: owner, mapID: map.id, background: nil, scaleMiles: 50, drawing: drawing)

        let relaunched = makeModel(InMemoryCampaignDirectory(), store: store)
        XCTAssertEqual(relaunched.mapAssetShelf.assets.map(\.name), ["Dragon roost"])
        XCTAssertEqual(relaunched.dungeonMasterLibrary(code: t.code).maps.first?.drawing?.assets.count, 1)
        XCTAssertTrue(relaunched.roster.characters.isEmpty, "asset records never read as characters")

        try t.dm.editMapAsset(dragon.id, name: "Red dragon roost", sets: [.kingdom, .world])
        XCTAssertEqual(makeModel(InMemoryCampaignDirectory(), store: store).mapAssetShelf.assets.first?.name, "Red dragon roost")
    }

    func testDeletingAnImportedAssetTakesItOffTheShelfAndTheMaps() async throws {
        let setup = try CharacterPersistence.inMemory(reason: nil)
        let store = try XCTUnwrap(setup.dungeonMasterLibraryStore)
        let t = try await dmTable(store: store)
        let owner = MapOwner.dungeonMaster(code: t.code)
        let prepared = try XCTUnwrap(MapAssetPicture.prepare(data: picture(clearBackground: true)))
        let ship = try t.dm.importMapAsset(name: "Ship", picture: prepared.png, clearBackground: true, sets: [.world])
        let map = try t.dm.updateMaps(of: owner) { try $0.addMap(title: "The Coast") }
        var drawing = MapDrawing()
        try drawing.place(.custom(ship.id), at: MapPoint(x: 0.5, y: 0.5))
        try drawing.place(.builtIn(.port, style: 0), at: MapPoint(x: 0.2, y: 0.5))
        try t.dm.saveMapBuilder(owner: owner, mapID: map.id, background: nil, scaleMiles: 2_000, drawing: drawing)

        try t.dm.deleteMapAsset(ship.id)
        XCTAssertTrue(t.dm.mapAssetShelf.assets.isEmpty)
        XCTAssertEqual(t.dm.maps(of: owner).map(id: map.id)?.drawing?.assets.map(\.source), [.builtIn(.port, style: 0)])
        XCTAssertTrue(makeModel(InMemoryCampaignDirectory(), store: store).mapAssetShelf.assets.isEmpty)
    }
}
