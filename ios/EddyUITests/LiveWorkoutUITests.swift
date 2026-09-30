import XCTest

/// Smoke test: the app launches. Task 27 replaces this with the live-workout happy path.
@MainActor
final class LiveWorkoutUITests: XCTestCase {
    func testAppLaunches() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Eddy"].waitForExistence(timeout: 10))
    }
}
