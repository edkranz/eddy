import XCTest

/// Spec §7: Fuel pages back through days and logs on the day shown (G), its chart opens a day (G), and protein on
/// Home opens Fuel (H).
@MainActor
final class FuelUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        return app
    }

    private func row(_ app: XCUIApplication, _ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    func testPagingBackShowsThatDayAndLogsThere() {
        let app = launch()
        app.buttons["tab-fuel"].tap()
        let title = app.staticTexts["fuelDayTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Today")
        XCTAssertFalse(app.buttons["fuelNextDay"].isEnabled)
        XCTAssertTrue(row(app, "Protein shake").exists)

        app.buttons["fuelPreviousDay"].tap()
        XCTAssertNotEqual(title.label, "Today")
        XCTAssertTrue(app.buttons["fuelNextDay"].isEnabled)
        XCTAssertTrue(row(app, "Meals").waitForExistence(timeout: 5))
        XCTAssertFalse(row(app, "Protein shake").exists)

        app.buttons["fuel-quick-add"].tap()
        let protein = app.textFields["quick-add-protein"]
        XCTAssertTrue(protein.waitForExistence(timeout: 5))
        protein.tap()
        protein.typeText("25")
        app.buttons["quick-add-confirm"].tap()
        XCTAssertTrue(row(app, "Quick add").waitForExistence(timeout: 5))

        app.buttons["fuelNextDay"].tap()
        XCTAssertEqual(title.label, "Today")
        XCTAssertFalse(row(app, "Quick add").exists)
    }

    func testTappingAChartBarSelectsThatDay() {
        let app = launch()
        app.buttons["tab-fuel"].tap()
        let chart = app.descendants(matching: .any).matching(identifier: "protein-week-chart").firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        for _ in 0..<4 where !chart.isHittable { app.swipeUp() }
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()   // two or three days back
        XCTAssertNotEqual(app.staticTexts["fuelDayTitle"].label, "Today")
        XCTAssertTrue(app.buttons["fuelNextDay"].isEnabled)
    }
}
