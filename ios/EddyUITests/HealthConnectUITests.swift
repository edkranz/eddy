import XCTest

/// Connecting Apple Health shows progress while the permission sheet is up, then the connected state.
/// `-eddy-ui-health` swaps in a Health service that grants access after a second (no HealthKit).
@MainActor
final class HealthConnectUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testOnboardingShowsProgressThenSettingsShowsConnected() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-ui-health"]
        app.launch()

        let connect = app.buttons["onboardingConnectHealth"]
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        connect.tap()
        XCTAssertFalse(connect.isEnabled)                         // spinner, not a second tap target
        XCTAssertTrue(connect.waitForNonExistence(timeout: 10))   // closes once access is granted

        app.buttons["openSettings"].tap()
        app.buttons["healthSettings"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["healthConnected"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["connectHealth"].exists)
    }
}
