import XCTest

/// Today's rest and run cards (rest-and-run spec §5) on demo data (`-eddy-demo-plan-kinds`). With `EDDY_SCREENSHOT_DIR`
/// set for the runner, each test also saves a screenshot of the cards.
@MainActor
final class PlanKindsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ variant: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data", "-eddy-demo-plan-kinds", variant]
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        return app
    }

    private func snap(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["EDDY_SCREENSHOT_DIR"], !dir.isEmpty else { return }
        Thread.sleep(forTimeInterval: 1.0)
        let url = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url.appending(path: "\(name).png"))
    }

    /// Scrolls Today until `element` is on screen.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !element.isHittable {
            app.swipeUp(velocity: .slow)
        }
    }

    func testARestDayShowsTheRestCardWithoutActions() {
        let app = launch("rest")
        let title = app.staticTexts["restTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        reveal(title, in: app)
        XCTAssertTrue(app.staticTexts["Walk 30 min, mobility optional"].exists)
        XCTAssertTrue(app.staticTexts["restGTGPaused"].exists)
        XCTAssertFalse(app.buttons["planStart"].exists)
        XCTAssertFalse(app.buttons["planSkip"].exists)
        XCTAssertFalse(app.staticTexts["noPlanToday"].exists)
        snap("today-rest-card")
    }

    func testRunCardsShowPlannedTargetsAndAMatchedRunAndMarkDone() {
        let app = launch("run")
        let comparison = app.staticTexts["runComparison"]
        XCTAssertTrue(comparison.waitForExistence(timeout: 10))
        reveal(comparison, in: app)
        XCTAssertTrue(comparison.label.contains("→ Ran 8.2 km · 42:10 · 5:08/km"), comparison.label)
        XCTAssertTrue(app.staticTexts["Intervals"].exists)
        XCTAssertTrue(app.staticTexts["6 × 800 m @ 5k pace, 2 min jog"].exists)
        snap("today-run-cards")
        let markDone = app.buttons["runMarkDone"]
        // Hittable under the tab bar too: scroll once more so the planned card's buttons show in full.
        app.swipeUp(velocity: .slow)
        reveal(markDone, in: app)
        snap("today-run-planned")
        XCTAssertTrue(markDone.isHittable)
        markDone.tap()
        XCTAssertFalse(app.buttons["runMarkDone"].waitForExistence(timeout: 2))
    }
}
