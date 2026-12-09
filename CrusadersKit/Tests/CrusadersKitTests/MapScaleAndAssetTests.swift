import XCTest
@testable import CrusadersKit

/// World map scale (presets and slider), measuring, travel time, and which assets each scale offers.
final class MapScaleTests: XCTestCase {
    func testPresetsGoFromAVillageToTheWholeWorld() {
        XCTAssertEqual(MapScalePreset.allCases.map(\.miles), [1, 5, 50, 300, 2_000, 8_000])
        XCTAssertEqual(MapScalePreset.allCases.map(\.label), ["Village", "Town", "Region", "Kingdom", "Continent", "World"])
        XCTAssertEqual(MapScale.defaultMiles, 300)
    }

    func testTheSliderReachesEveryPresetAndAnythingBetween() {
        XCTAssertEqual(MapScale.miles(forSlider: 0), 1, accuracy: 0.000_1)
        XCTAssertEqual(MapScale.miles(forSlider: 1), 8_000, accuracy: 0.01)
        XCTAssertEqual(MapScale.miles(forSlider: -3), 1, accuracy: 0.000_1)
        XCTAssertEqual(MapScale.miles(forSlider: .nan), 1, accuracy: 0.000_1)
        for preset in MapScalePreset.allCases {
            let position = MapScale.sliderPosition(forMiles: preset.miles)
            XCTAssertEqual(MapScale.miles(forSlider: position), preset.miles, accuracy: preset.miles * 0.000_1)
        }
        // In proportion: halfway along is about 89 miles (the square root of 8,000), not 4,000.
        XCTAssertEqual(MapScale.miles(forSlider: 0.5), 89.44, accuracy: 0.01)
        XCTAssertEqual(MapScale.clamp(0.1), 1)
        XCTAssertEqual(MapScale.clamp(100_000), 8_000)
    }

    func testACustomScaleOffersTheNearestPresetsAssets() {
        XCTAssertEqual(MapScale.nearestPreset(1.5), .village)
        XCTAssertEqual(MapScale.nearestPreset(14), .town, "14 is nearer 5 than 50 in proportion")
        XCTAssertEqual(MapScale.nearestPreset(17), .region)
        XCTAssertEqual(MapScale.nearestPreset(1_000), .continent)
        XCTAssertEqual(MapScale.assetSet(forMiles: 3), .town)
        XCTAssertEqual(MapScale.assetSet(forMiles: 120), .kingdom)
        XCTAssertEqual(MapScale.assetSet(forMiles: 5_000), .world)
        XCTAssertEqual(MapScale.describe(300), "300 miles across")
        XCTAssertEqual(MapScale.describe(2.5), "2.5 miles across")
    }

    func testDistanceComesFromTheScaleAndTheMapsShape() {
        let left = MapPoint(x: 0, y: 0.5)
        let right = MapPoint(x: 1, y: 0.5)
        XCTAssertEqual(MapDistance.miles(from: left, to: right, mapMiles: 300, aspect: 4.0 / 3.0), 300, accuracy: 0.001)
        // Top to bottom of a 4:3 map 300 miles wide is 225 miles.
        let top = MapPoint(x: 0.5, y: 0)
        let bottom = MapPoint(x: 0.5, y: 1)
        XCTAssertEqual(MapDistance.miles(from: top, to: bottom, mapMiles: 300, aspect: 4.0 / 3.0), 225, accuracy: 0.001)
        // A 3-4-5 triangle on a square map.
        let a = MapPoint(x: 0.1, y: 0.1)
        let b = MapPoint(x: 0.4, y: 0.5)
        XCTAssertEqual(MapDistance.miles(from: a, to: b, mapMiles: 100, aspect: 1), 50, accuracy: 0.001)
        XCTAssertEqual(MapDistance.miles(from: a, to: b, mapMiles: 100, aspect: 0), 50, accuracy: 0.001, "a bad shape counts as square")
    }

    func testDistancesReadNaturally() {
        XCTAssertEqual(MapDistance.format(1), "1 mile")
        XCTAssertEqual(MapDistance.format(0.43), "0.4 miles")
        XCTAssertEqual(MapDistance.format(3), "3 miles")
        XCTAssertEqual(MapDistance.format(12.5), "13 miles")
        XCTAssertEqual(MapDistance.format(1_240.4), "1,240 miles")
        XCTAssertEqual(MapDistance.format(-2), "0 miles")
    }

    func testTravelTimeHasTwelveHoursOfTravelADay() throws {
        // Spino's example: 120 miles at 3 mph is 40 hours, 36 miles a day: 3 days 4 hours.
        let walk = try XCTUnwrap(TravelTime(miles: 120, mph: 3))
        XCTAssertEqual(walk.totalHours, 40)
        XCTAssertEqual(walk.days, 3)
        XCTAssertEqual(walk.hours, 4)
        XCTAssertEqual(walk.description, "3 days 4 hours")
        XCTAssertEqual(TravelTime(miles: 36, mph: 3)?.description, "1 day")
        XCTAssertEqual(TravelTime(miles: 21, mph: 3)?.description, "7 hours")
        XCTAssertEqual(TravelTime(miles: 3, mph: 3)?.description, "1 hour")
        XCTAssertEqual(TravelTime(miles: 1, mph: 8)?.description, "Under an hour")
        XCTAssertEqual(TravelTime(miles: 13, mph: 1)?.description, "1 day 1 hour")
        // A carriage at 8 mph.
        XCTAssertEqual(TravelTime(miles: 300, mph: 8)?.description, "3 days 2 hours")
        XCTAssertNil(TravelTime(miles: 10, mph: 0))
        XCTAssertNil(TravelTime(miles: 10, mph: .infinity))
    }

    func testTheSpeedBoxReadsWhatPeopleType() {
        XCTAssertEqual(TravelTime.speed(from: "3"), 3)
        XCTAssertEqual(TravelTime.speed(from: " 4.5 "), 4.5)
        XCTAssertEqual(TravelTime.speed(from: "6 mph"), 6)
        XCTAssertEqual(TravelTime.speed(from: "2,5"), 2.5)
        XCTAssertNil(TravelTime.speed(from: ""))
        XCTAssertNil(TravelTime.speed(from: "fast"))
        XCTAssertNil(TravelTime.speed(from: "0"))
        XCTAssertNil(TravelTime.speed(from: "-3"))
    }
}

final class MapAssetTests: XCTestCase {
    func testEachScaleOffersItsOwnAssets() {
        let world = MapAssetKind.offered(in: .world)
        let kingdom = MapAssetKind.offered(in: .kingdom)
        let town = MapAssetKind.offered(in: .town)
        XCTAssertEqual(Set(world), [.capital, .castle, .city, .mountainRange, .forest, .desert, .volcano, .swamp, .sea, .dock])
        XCTAssertFalse(world.contains(.lake), "swamps took the lake's place on the big maps")
        XCTAssertTrue(kingdom.contains(.swamp))
        XCTAssertTrue(kingdom.contains(.dock) && town.contains(.dock), "docks at every scale")
        XCTAssertTrue(kingdom.contains(.castle))
        XCTAssertTrue(kingdom.contains(.bridge))
        XCTAssertTrue(kingdom.contains(.volcano), "volcanoes on kingdom and region maps too")
        XCTAssertFalse(town.contains(.volcano))
        XCTAssertFalse(kingdom.contains(.blacksmith))
        XCTAssertFalse(world.contains(.house), "no single buildings on a continent")
        XCTAssertFalse(town.contains(.mountainRange), "no mountain ranges in a village")
        XCTAssertTrue(town.contains(.blacksmith))
        XCTAssertTrue(town.contains(.temple))
        // Every asset is offered somewhere, but for the retired lake (old maps still show theirs).
        XCTAssertEqual(Set(world + kingdom + town), Set(MapAssetKind.allCases).subtracting([.lake]))
        XCTAssertEqual(MapAssetKind.dock.label, "Dock")
        XCTAssertEqual(MapAssetKind.castle.styleCount, 3)
        XCTAssertEqual(MapAssetKind.house.styleCount, 3)
        XCTAssertEqual(MapAssetKind.mill.styleCount, 1)
    }

    func testEachScaleOffersItsOwnPens() {
        XCTAssertEqual(MapPen.offered(in: .world), [.coast, .river, .border])
        XCTAssertEqual(MapPen.offered(in: .kingdom), [.coast, .river, .road, .border])
        XCTAssertEqual(MapPen.offered(in: .town), [.coast, .street, .river])
    }

    func testBuiltInBackgrounds() {
        XCTAssertEqual(MapBackground.allCases.map(\.label), ["Parchment", "Aged parchment", "Sea chart", "Dark leather"])
        XCTAssertTrue(MapBackground.darkLeather.isDark)
        XCTAssertFalse(MapBackground.seaChart.isDark)
        var map = WorldMap(title: "M")
        XCTAssertEqual(map.aspect(pictureAspect: 2), 4.0 / 3.0, "a built-in background is 4:3")
        map.picture = Data([1])
        XCTAssertEqual(map.aspect(pictureAspect: 2), 2)
        XCTAssertEqual(map.aspect(pictureAspect: nil), 4.0 / 3.0)
    }

    func testOnlyPicturesWithAClearBackgroundCount() {
        XCTAssertFalse(MapAssetShelf.hasClearBackground(alpha: []))
        XCTAssertFalse(MapAssetShelf.hasClearBackground(alpha: [UInt8](repeating: 255, count: 100)), "a photo")
        var cutOut = [UInt8](repeating: 255, count: 100)
        for i in 0..<30 { cutOut[i] = 0 }
        XCTAssertTrue(MapAssetShelf.hasClearBackground(alpha: cutOut))
        var speck = [UInt8](repeating: 255, count: 100)
        speck[0] = 0
        XCTAssertFalse(MapAssetShelf.hasClearBackground(alpha: speck), "one clear pixel isn't a clear background")
    }

    func testImportingCheckingAndDeletingAssets() throws {
        var shelf = MapAssetShelf()
        let png = Data(count: 10_000)
        XCTAssertThrowsError(try shelf.add(name: "Dragon", picture: png, clearBackground: false, sets: [.kingdom])) {
            XCTAssertEqual($0 as? MapAssetError, .noClearBackground)
        }
        XCTAssertThrowsError(try shelf.add(name: " ", picture: png, clearBackground: true, sets: [.kingdom])) {
            XCTAssertEqual($0 as? MapAssetError, .emptyName)
        }
        XCTAssertThrowsError(try shelf.add(name: "Dragon", picture: Data(count: MapAssetShelf.maxBytes + 1),
                                           clearBackground: true, sets: [.kingdom])) {
            XCTAssertEqual($0 as? MapAssetError, .pictureTooLarge)
        }
        XCTAssertThrowsError(try shelf.add(name: "Dragon", picture: png, clearBackground: true, sets: [])) {
            XCTAssertEqual($0 as? MapAssetError, .noScaleChosen)
        }
        let dragon = try shelf.add(name: " Dragon ", picture: png, clearBackground: true, sets: [.kingdom, .world])
        XCTAssertEqual(dragon.name, "Dragon")
        XCTAssertEqual(shelf.offered(in: .world).map(\.id), [dragon.id])
        XCTAssertTrue(shelf.offered(in: .town).isEmpty)

        try shelf.edit(dragon.id, name: "Red dragon", sets: [.town])
        XCTAssertEqual(shelf.asset(id: dragon.id)?.name, "Red dragon")
        XCTAssertEqual(shelf.offered(in: .town).count, 1)
        XCTAssertThrowsError(try shelf.edit(UUID(), name: "x", sets: [.town])) {
            XCTAssertEqual($0 as? MapAssetError, .assetNotFound)
        }
        shelf.delete(dragon.id)
        XCTAssertTrue(shelf.assets.isEmpty)
    }

    func testTheShelfHoldsFortyAssets() throws {
        var shelf = MapAssetShelf()
        for i in 0..<MapAssetShelf.maxAssets {
            try shelf.add(name: "Asset \(i)", picture: Data(count: 10), clearBackground: true, sets: [.town])
        }
        XCTAssertThrowsError(try shelf.add(name: "One more", picture: Data(count: 10), clearBackground: true, sets: [.town])) {
            XCTAssertEqual($0 as? MapAssetError, .shelfFull(limit: 40))
        }
    }

    @MainActor
    func testTheInMemoryStoreKeepsAssets() throws {
        let store = InMemoryMapAssetStore()
        let asset = MapCustomAsset(name: "Ship", picture: Data(count: 10))
        try store.saveMapAsset(asset)
        var renamed = asset
        renamed.name = "Galleon"
        try store.saveMapAsset(renamed)
        XCTAssertEqual(try store.loadMapAssets().map(\.name), ["Galleon"])
        try store.deleteMapAsset(id: asset.id)
        XCTAssertTrue(try store.loadMapAssets().isEmpty)
    }

    func testImportedAssetsRideInTheDMsPrivateRecordsWithoutLookingLikeACampaign() throws {
        let asset = MapCustomAsset(name: "Ship", picture: Data(count: 10), sets: [.world])
        let record = DungeonMasterLibraryRecord(asset: asset)
        XCTAssertEqual(record.recordID, asset.id)
        let decoded = try XCTUnwrap(DungeonMasterLibraryRecord.decode(record.encoded()))
        XCTAssertEqual(decoded.customAsset, asset)
        // Rebuilding campaign libraries ignores asset records.
        XCTAssertTrue(DungeonMasterLibraryRecord.libraries(from: [decoded]).isEmpty)
    }
}
