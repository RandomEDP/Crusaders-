import XCTest
import CoreGraphics
@testable import CrusadersKit

final class FoldClearanceTests: XCTestCase {
    private let strip = CGRect(x: 0, y: 0, width: 800, height: 60)

    func testNothingReservedMeansNoInsets() {
        XCTAssertEqual(FoldClearance.insets(in: strip, avoiding: []), .zero)
    }

    func testRegionOutsideTheStripIsIgnored() {
        let camera = CGRect(x: 600, y: -200, width: 60, height: 40)
        XCTAssertEqual(FoldClearance.insets(in: strip, avoiding: [camera]), .zero)
    }

    func testFoldDownTheMiddleKeepsContentOnTheWiderSide() {
        // A vertical fold slightly right of centre: the leading side is wider, so content moves there.
        let fold = CGRect(x: 420, y: -1000, width: 40, height: 3000)
        let insets = FoldClearance.insets(in: strip, avoiding: [fold])
        XCTAssertEqual(insets, .init(leading: 0, trailing: 380))
    }

    func testCameraNearTheLeadingEdgePushesContentPastIt() {
        let camera = CGRect(x: 0, y: 10, width: 70, height: 30)
        XCTAssertEqual(FoldClearance.insets(in: strip, avoiding: [camera]), .init(leading: 70, trailing: 0))
    }

    func testFoldAndCameraTogether() {
        let fold = CGRect(x: 380, y: 0, width: 40, height: 60)
        let camera = CGRect(x: 700, y: 0, width: 60, height: 60)
        // Spans: 0–380 (380), 420–700 (280), 760–800 (40). Widest is the leading one.
        XCTAssertEqual(FoldClearance.insets(in: strip, avoiding: [camera, fold]), .init(leading: 0, trailing: 420))
    }

    func testOverlappingRegionsMerge() {
        let a = CGRect(x: 100, y: 0, width: 300, height: 60)
        let b = CGRect(x: 350, y: 0, width: 100, height: 60)
        // Blocked 100–450; clear 0–100 and 450–800.
        XCTAssertEqual(FoldClearance.insets(in: strip, avoiding: [a, b]), .init(leading: 450, trailing: 0))
    }

    func testTooNarrowEverywhereFallsBackToNoInsets() {
        let narrow = CGRect(x: 0, y: 0, width: 200, height: 60)
        let fold = CGRect(x: 60, y: 0, width: 80, height: 60)
        XCTAssertEqual(FoldClearance.insets(in: narrow, avoiding: [fold], minimumWidth: 120), .zero)
    }
}
