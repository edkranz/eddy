import XCTest

/// Today's empty plan row and Settings › Agent › API keys open the backend's agent setup page in an in-app browser.
@MainActor
final class AgentSetupUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testEmptyTodayRowOpensTheSetupPage() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing"]
        app.launch()

        let row = app.buttons["noPlanToday"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(row.label, "No plan yet. Ask your agent")
        row.tap()
        // SFSafariViewController's own Done button closes the sheet.
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }

    func testAPIKeysUseNeutralNames() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing"]
        app.launch()

        XCTAssertTrue(app.buttons["openSettings"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["openSettings"].firstMatch.tap()
        let apiKeys = app.buttons["apiKeys"].firstMatch
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<5 where !(apiKeys.exists && apiKeys.isHittable) { app.swipeUp() }
        XCTAssertTrue(apiKeys.isHittable)
        let header = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Agent")).firstMatch
        XCTAssertTrue(header.exists)
        apiKeys.tap()
        XCTAssertTrue(app.staticTexts["My agent"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["agentSetupGuide"].waitForExistence(timeout: 5))
    }
}
