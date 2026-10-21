import XCTest

/// Today's "Max test due" row (#16 - Max test reminders) on demo data: the bench press is opted into max-test
/// reminders and has never been tested (`-eddy-demo-max-test-due`).
@MainActor
final class TodayUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        return app
    }

    /// Scrolls Today until `element` is on screen.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !element.isHittable {
            app.swipeUp(velocity: .slow)
        }
    }

    func testMaxTestDueRowOpensTheExercise() {
        let app = launch(["-eddy-demo-max-test-due"])
        let row = app.buttons["maxTestDue-ui-bench-press"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        reveal(row, in: app)
        XCTAssertTrue(row.label.contains("Max test due"), row.label)
        XCTAssertTrue(row.label.contains("Bench Press (UI Test)"), row.label)
        row.tap()

        // The exercise page, with the reminder setting on it.
        XCTAssertTrue(app.navigationBars["Bench Press (UI Test)"].waitForExistence(timeout: 5))
        let header = app.staticTexts["Your settings"].firstMatch
        for _ in 0..<8 where !header.exists { app.swipeUp() }
        XCTAssertTrue(header.exists)
    }

    func testNoMaxTestRowWhenNothingIsOptedIn() {
        let app = launch()
        // Today has loaded (the demo GTG program's own max-test row is up), and the bench press has no row.
        XCTAssertTrue(app.buttons["gtgMaxTestDue-pullups"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["maxTestDue-ui-bench-press"].exists)
    }
}
