import XCTest

/// Grey Ledger's flat tab bar (spec §7.9): re-tapping the selected tab pops it to its root, or scrolls it to the top
/// when it is already there, and keeps the tab's own state (Train's segment, History's month).
@MainActor
final class TabBarUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testReselectPopsToRootAndKeepsTheTabsState() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["tab-today"].isSelected)

        // History: page back a month, push a screen, then re-tap History: back at the root, still on that month.
        app.buttons["tab-history"].tap()
        let month = app.staticTexts["calendarMonth"]
        XCTAssertTrue(month.waitForExistence(timeout: 10))
        app.buttons["previousMonth"].tap()
        let shownMonth = month.label
        app.buttons["Runs & activities"].tap()
        XCTAssertTrue(app.navigationBars["Runs & activities"].waitForExistence(timeout: 5))
        app.buttons["tab-history"].tap()
        XCTAssertTrue(month.waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Runs & activities"].exists)
        XCTAssertEqual(month.label, shownMonth)

        // Train: pick the GTG chip, leave the tab and come back, then re-tap Train: the chip stays picked.
        app.buttons["tab-train"].tap()
        let gtg = app.buttons["GTG"]
        XCTAssertTrue(gtg.waitForExistence(timeout: 5))
        gtg.tap()
        XCTAssertTrue(gtg.isSelected)
        app.buttons["tab-today"].tap()
        app.buttons["tab-train"].tap()
        XCTAssertTrue(gtg.waitForExistence(timeout: 5))
        XCTAssertTrue(gtg.isSelected)
        app.buttons["tab-train"].tap()
        XCTAssertTrue(gtg.isSelected)
    }

    func testReselectAtTheRootScrollsToTheTop() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        let title = app.staticTexts["Today"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertTrue(title.isHittable)
        for _ in 0..<4 { app.swipeUp() }
        XCTAssertFalse(title.isHittable)
        app.buttons["tab-today"].tap()
        let back = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: title)
        wait(for: [back], timeout: 5)
    }
}
