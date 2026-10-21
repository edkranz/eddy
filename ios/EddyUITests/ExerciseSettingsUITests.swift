import XCTest

/// Exercise page › Your settings: set Avoid on an exercise, and the library marks it; set Prefer, then Neither.
/// Runs with `-eddy-ui-testing` (in-memory store seeded with "Bench Press (UI Test)", no network).
@MainActor
final class ExerciseSettingsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func libraryRow(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Bench Press (UI Test)'")).firstMatch
    }

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
    }

    func testSetAvoidFromTheExercisePageShowsTheMarkerInTheLibrary() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing"]
        app.launch()

        app.buttons["tab-train"].firstMatch.tap()
        app.buttons["Library"].firstMatch.tap()
        let row = libraryRow(app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertFalse(row.label.contains("Avoid"), row.label)
        row.tap()

        // Your settings sits under the exercise facts; nothing is set yet.
        let header = app.staticTexts["Your settings"].firstMatch
        scrollTo(header, in: app)
        XCTAssertTrue(header.exists)
        let avoid = app.buttons["Avoid"].firstMatch
        scrollTo(avoid, in: app)
        XCTAssertTrue(avoid.isHittable)
        XCTAssertFalse(avoid.isSelected)
        avoid.tap()
        XCTAssertTrue(avoid.isSelected)

        // Back in the library the row carries the marker.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Avoid"), row.label)

        // Preferring replaces it; Neither takes it away. Both persist on the page.
        row.tap()
        let prefer = app.buttons["Prefer"].firstMatch
        scrollTo(prefer, in: app)
        XCTAssertTrue(app.buttons["Avoid"].firstMatch.isSelected)
        prefer.tap()
        XCTAssertTrue(prefer.isSelected)
        XCTAssertFalse(app.buttons["Avoid"].firstMatch.isSelected)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(libraryRow(app).label.contains("Prefer"), libraryRow(app).label)

        libraryRow(app).tap()
        let neither = app.buttons["Neither"].firstMatch
        scrollTo(neither, in: app)
        neither.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(row.label.contains("Avoid") || row.label.contains("Prefer"), row.label)
    }
}
