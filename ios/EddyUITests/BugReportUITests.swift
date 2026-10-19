import XCTest

/// The report sheet: bug or feature suggestion (#25), and shake to report off on a fresh install (#24).
@MainActor
final class BugReportUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testFeatureSuggestionChangesTheSheetAndSendsAsAFeature() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-ui-bug-report"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Report a bug"].waitForExistence(timeout: 10))
        app.buttons["Feature suggestion"].tap()
        XCTAssertTrue(app.navigationBars["Suggest a feature"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["What would you like?"].exists)
        let details = app.descendants(matching: .any).matching(identifier: "bugReportDescription").firstMatch
        details.tap()
        details.typeText("A four-week protein average")
        app.buttons["sendBugReport"].tap()
        XCTAssertTrue(app.staticTexts["Issue #43"].waitForExistence(timeout: 5))
    }
}
