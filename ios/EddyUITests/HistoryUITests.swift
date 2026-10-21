import XCTest

/// Leaving a logged exercise out of trends from a workout's detail (#41 - Exclude from trends).
@MainActor
final class HistoryUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testLeaveOutOfTrendsShowsTheLabel() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        app.buttons["tab-history"].tap()

        // The demo data logs a session every three days; go back a month if this one has none yet.
        var row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Upper' OR label CONTAINS 'Lower'")).firstMatch
        if !row.waitForExistence(timeout: 5) {
            app.buttons["previousMonth"].tap()
            row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Upper' OR label CONTAINS 'Lower'")).firstMatch
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        XCTAssertFalse(app.staticTexts["Not in trends"].exists)
        // Each exercise's menu is named for it ("Barbell Bench Press options"), so VoiceOver can tell them apart.
        let options = app.buttons.matching(NSPredicate(format: "label ENDSWITH ' options'")).firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        XCTAssertNotEqual(options.label, "Exercise options")
        let optionsLabel = options.label
        options.tap()
        app.buttons["Leave out of trends"].tap()
        XCTAssertTrue(app.staticTexts["Not in trends"].waitForExistence(timeout: 5))

        app.buttons[optionsLabel].firstMatch.tap()
        XCTAssertTrue(app.buttons["Include in trends"].waitForExistence(timeout: 5))
        app.buttons["Include in trends"].tap()
        XCTAssertFalse(app.staticTexts["Not in trends"].waitForExistence(timeout: 2))
    }
}
