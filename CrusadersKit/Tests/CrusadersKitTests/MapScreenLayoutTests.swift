import XCTest
@testable import CrusadersKit

final class MapScreenLayoutTests: XCTestCase {
    func testLandscapeIsOnlyAllowedWhileAMapScreenShows() {
        var requests = LandscapeRequests()
        XCTAssertFalse(requests.allowsLandscape)
        let viewer = UUID()
        requests.begin(viewer)
        XCTAssertTrue(requests.allowsLandscape)
        XCTAssertTrue(requests.end(viewer), "the last map screen closing turns the app upright")
        XCTAssertFalse(requests.allowsLandscape)
    }

    func testOneMapScreenClosingKeepsAnotherSideways() {
        var requests = LandscapeRequests()
        let viewer = UUID(), builder = UUID()
        requests.begin(viewer)
        requests.begin(builder)
        XCTAssertFalse(requests.end(builder))
        XCTAssertTrue(requests.allowsLandscape)
        XCTAssertTrue(requests.end(viewer))
    }

    func testEndingTwiceOrUnknownDoesNothing() {
        var requests = LandscapeRequests()
        let viewer = UUID()
        requests.begin(viewer)
        requests.begin(viewer)
        XCTAssertFalse(requests.end(UUID()))
        XCTAssertTrue(requests.end(viewer))
        XCTAssertFalse(requests.end(viewer))
        XCTAssertFalse(requests.allowsLandscape)
    }

    func testBuilderOptionsGoBesideTheMapOnlyWhenSideways() {
        XCTAssertFalse(MapScreenLayout.optionsBeside(width: 390, height: 844), "upright iPhone")
        XCTAssertTrue(MapScreenLayout.optionsBeside(width: 844, height: 390), "sideways iPhone")
        XCTAssertTrue(MapScreenLayout.optionsBeside(width: 667, height: 375), "sideways small iPhone")
        XCTAssertFalse(MapScreenLayout.optionsBeside(width: 420, height: 400), "too narrow to split")
        XCTAssertFalse(MapScreenLayout.optionsBeside(width: 700, height: 700), "square")
    }

    func testOptionsColumnWidth() {
        XCTAssertEqual(MapScreenLayout.optionsWidth(forWidth: 667), 280)
        XCTAssertEqual(MapScreenLayout.optionsWidth(forWidth: 844), 304)
        XCTAssertEqual(MapScreenLayout.optionsWidth(forWidth: 1400), 360)
    }

    func testFitKeepsTheWholeMapAndItsShape() {
        // A 4:3 map is bigger sideways than upright on the same phone.
        let upright = MapScreenLayout.fit(aspect: 4.0 / 3.0, width: 390, height: 700)
        XCTAssertEqual(upright.width, 390, accuracy: 0.001)
        let sideways = MapScreenLayout.fit(aspect: 4.0 / 3.0, width: 844, height: 340)
        XCTAssertEqual(sideways.height, 340, accuracy: 0.001)
        XCTAssertEqual(sideways.width, 453.333, accuracy: 0.001)
        XCTAssertGreaterThan(sideways.width, upright.width)
        let wide = MapScreenLayout.fit(aspect: 2, width: 844, height: 340)
        XCTAssertEqual(wide.width, 680, accuracy: 0.001)
        XCTAssertEqual(MapScreenLayout.fit(aspect: 0, width: 10, height: 10).width, 0)
    }

    func testPicturesAndWritingOfPlacedAssets() {
        let forest = MapPlacedAsset(source: .builtIn(.forest, style: 0), name: "The trees of Norwood",
                                    position: MapPoint(x: 0.5, y: 0.3))
        XCTAssertTrue(forest.hasPicture)
        XCTAssertTrue(forest.hasWriting)
        let unnamed = MapPlacedAsset(source: .builtIn(.mountains, style: 0), position: MapPoint(x: 0.5, y: 0.3))
        XCTAssertTrue(unnamed.hasPicture)
        XCTAssertFalse(unnamed.hasWriting)
        let label = MapPlacedAsset(source: .label, name: "Kingdom of the sky", position: MapPoint(x: 0.9, y: 0.1))
        XCTAssertFalse(label.hasPicture)
        XCTAssertTrue(label.hasWriting)
    }
}
