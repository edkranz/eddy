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

    /// Scrolled all the way down, a tab's last row ends above the tab bar: visible and tappable, not under the bar.
    func testTrainScrollsItsLastRowAboveTheTabBar() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-train"].waitForExistence(timeout: 10))
        app.buttons["tab-train"].tap()
        // Mobility: a list longer than the screen, each template ending in its Start key.
        let mobility = app.buttons["Mobility"].firstMatch
        XCTAssertTrue(mobility.waitForExistence(timeout: 10))
        mobility.tap()
        XCTAssertTrue(app.buttons["Start"].firstMatch.waitForExistence(timeout: 10))
        for _ in 0..<8 { app.swipeUp() }
        Thread.sleep(forTimeInterval: 1)   // the scroll settles
        // The last row on screen is the list's last template: its Start key and the whole row end above the bar.
        let startKey = NSPredicate(format: "elementType == %lu AND label == 'Start'", XCUIElement.ElementType.button.rawValue)
        let row = app.cells.containing(startKey).allElementsBoundByIndex
            .last { $0.exists && !$0.frame.isEmpty }
        guard let row else { return XCTFail("No template row on screen") }
        let start = row.buttons["Start"].firstMatch
        XCTAssertTrue(start.isHittable)
        // The tab keys sit 2 pt under the bar's top edge.
        let barTop = app.buttons["tab-train"].frame.minY - 2
        XCTAssertLessThanOrEqual(start.frame.maxY, barTop, "The last row's key is under the tab bar")
        XCTAssertLessThanOrEqual(row.frame.maxY, barTop + 0.5, "The last row is under the tab bar")
    }

    func testReselectAtTheRootScrollsToTheTop() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        // The first card under the title (the title itself stays on screen, collapsed into the bar).
        let top = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'ready'")).firstMatch
        XCTAssertTrue(top.waitForExistence(timeout: 10))
        XCTAssertTrue(top.isHittable)
        for _ in 0..<4 { app.swipeUp() }
        XCTAssertFalse(top.isHittable)
        app.buttons["tab-today"].tap()
        let back = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: top)
        wait(for: [back], timeout: 5)
    }
}
