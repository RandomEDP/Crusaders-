import XCTest

/// iPhone Duo can show navigation bars and toolbars as a vertical bar down the side of the screen.
/// Its buttons then aren't inside `navigationBars`, and search becomes a "Search" button that opens
/// the field. These helpers find them wherever the system put them, on every iPhone.
extension XCUIApplication {
    /// The app as every UI test launches it: with animations off (see `CrusadersApp.isUITesting`), so no
    /// step waits on an animation that never reports it has finished.
    static func forTesting() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["CRUSADERS_UI_TESTS"] = "1"
        return app
    }

    /// The navigation back button: in the top bar, or in the vertical bar.
    var backButton: XCUIElement {
        let back = buttons["BackButton"]
        return back.exists ? back : navigationBars.buttons.element(boundBy: 0)
    }

    func tapBack(file: StaticString = #filePath, line: UInt = #line) {
        let back = backButton
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no back button", file: file, line: line)
        back.tap()
    }

    /// The search field of a `.searchable` screen, opening it first if it sits behind a Search button.
    func searchField(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let field = searchFields.firstMatch
        if !field.waitForExistence(timeout: 3) {
            let open = buttons["Search"]
            if open.exists { open.tap() }
        }
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no search field", file: file, line: line)
        return field
    }

    /// Turns a SwiftUI Toggle on or off. Its switch sits at the trailing edge, which on iPhone Duo can sit
    /// under the vertical bar, so this tries the inner switch first and then points further in.
    func setToggle(_ toggle: XCUIElement, on: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let want = on ? "1" : "0"
        if toggle.value as? String == want { return }
        let inner = toggle.switches.firstMatch
        if inner.exists, inner.isHittable { inner.tap() }
        for dx in [0.95, 0.9, 0.82, 0.74] {
            guard toggle.value as? String != want else { break }
            toggle.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).tap()
        }
        XCTAssertEqual(toggle.value as? String, want, "the toggle didn't change", file: file, line: line)
    }
}
