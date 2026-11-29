import XCTest

/// iPhone Duo can show navigation bars and toolbars as a vertical bar down the side of the screen.
/// Its buttons then aren't inside `navigationBars`, and search becomes a "Search" button that opens
/// the field. These helpers find them wherever the system put them, on every iPhone.
extension XCUIApplication {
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
}
