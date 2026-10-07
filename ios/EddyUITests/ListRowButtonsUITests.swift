import XCTest

/// Several Eddy buttons in one List row: a List can fire every button in a row on a tap, so each must be its own
/// target (Fuel's Add / Search / Scan tiles, the mobility library's Start / Add).
@MainActor
final class ListRowButtonsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testEachButtonInARowFiresAlone() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()

        // Fuel: Add opens quick add, not the scanner (the last tile, which would win if all three fired).
        XCTAssertTrue(app.buttons["tab-fuel"].waitForExistence(timeout: 10))
        app.buttons["tab-fuel"].tap()
        app.buttons["fuel-quick-add"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["quick-add-protein"].waitForExistence(timeout: 5))

        // Mobility: Add copies the routine without also starting the guided player over the tabs.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["tab-train"].waitForExistence(timeout: 10))
        app.buttons["tab-train"].tap()
        app.buttons["Mobility"].tap()
        let add = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "Add to my routines")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let added = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "In my routines")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tab-train"].isHittable, "the guided player opened too")
    }
}
