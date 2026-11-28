import XCTest

/// Temporary: prints the accessibility tree of a few screens on the iPhone Duo simulator, to see
/// how bars, search and system sheets show up there. Removed before merge.
final class DuoDiagnosticsUITests: XCTestCase {
    private func dump(_ app: XCUIApplication, _ title: String) {
        // A failure message is the one thing xcodebuild always prints.
        XCTFail("==== DUO-DUMP \(title) ====\n\(app.debugDescription)\n==== END DUO-DUMP ====")
    }

    func testDumpScreens() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-resetCharacters", "-dmTestCampaign"]
        app.launch()
        dump(app, "home")
        app.buttons["home.campaigns"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Test Table")).firstMatch
        _ = row.waitForExistence(timeout: 5)
        row.tap()
        _ = app.buttons["Chat"].waitForExistence(timeout: 5)
        app.buttons["Chat"].tap()
        let party = app.buttons["chat.channel.party"]
        _ = party.waitForExistence(timeout: 5)
        party.tap()
        sleep(2)
        dump(app, "party chat pushed")

        app.terminate()
        app.launchArguments = ["-resetCharacters"]
        app.launch()
        app.buttons["home.library"].tap()
        _ = app.buttons["library.items"].waitForExistence(timeout: 5)
        app.buttons["library.items"].tap()
        sleep(2)
        dump(app, "items")

        app.terminate()
        app.launch()
        app.buttons["home.characters"].tap()
        _ = app.buttons["characters.import"].waitForExistence(timeout: 5)
        app.buttons["characters.import"].tap()
        sleep(4)
        dump(app, "file picker")
    }
}
