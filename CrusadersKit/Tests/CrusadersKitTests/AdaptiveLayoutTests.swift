import XCTest
@testable import CrusadersKit

final class AdaptiveLayoutTests: XCTestCase {
    func testOuterDisplayOrNormalIPhoneShowsOneColumn() {
        // Compact width, regular height: a normal iPhone in portrait, or iPhone Duo closed.
        XCTAssertFalse(AdaptiveLayout.showsSideBySide(regularWidth: false, regularHeight: true, width: 402, minimumWidth: 640))
    }

    func testLandscapeIPhoneIsNotABigDisplay() {
        // Wide, but compact height: still one column.
        XCTAssertFalse(AdaptiveLayout.showsSideBySide(regularWidth: true, regularHeight: false, width: 874, minimumWidth: 640))
    }

    func testInnerDisplayShowsTwoColumns() {
        XCTAssertTrue(AdaptiveLayout.showsSideBySide(regularWidth: true, regularHeight: true, width: 900, minimumWidth: 640))
    }

    func testRegularButNarrowContainerShowsOneColumn() {
        // E.g. a detail column squeezed by the sidebar.
        XCTAssertFalse(AdaptiveLayout.showsSideBySide(regularWidth: true, regularHeight: true, width: 520, minimumWidth: 640))
    }
}
