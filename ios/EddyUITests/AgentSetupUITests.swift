import XCTest

/// Today's empty plan row and Settings › Agent open the native "Connect an agent" screen, fed the GET /v1/agent-setup
/// fixture through the launch environment (UITestAgentSetup). "Full guide" opens the web page in an in-app browser.
@MainActor
final class AgentSetupUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(withContent: Bool = true) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing"]
        if withContent {
            let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "agent-setup", withExtension: "json"))
            app.launchEnvironment["EDDY_UI_AGENT_SETUP"] = try String(contentsOf: url, encoding: .utf8)
        }
        app.launch()
        return app
    }

    /// Scrolls the list in short drags until `element` sits in the middle of the screen, clear of the pinned section
    /// header above it and the tab bar below. While it isn't in the tree, scrolls toward it: down the list, or back up
    /// with `above`.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, above: Bool = false) {
        let height = app.windows.firstMatch.frame.height
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        for _ in 0..<20 {
            let frame = element.exists ? element.frame : .null
            let dy: CGFloat
            if frame.isNull {
                dy = above ? 200 : -200
            } else if frame.minY > height * 0.75 {
                dy = -200
            } else if frame.minY < height * 0.3 {
                dy = 200
            } else {
                return
            }
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: dy)))
        }
    }

    func testEmptyTodayRowOpensTheSetupScreen() throws {
        let app = try launch()
        let row = app.buttons["noPlanToday"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(row.label, "No plan yet. Ask your agent")
        row.tap()

        XCTAssertTrue(app.navigationBars["Connect an agent"].waitForExistence(timeout: 5))
        // The recommended sign-in: OAuth with the gold star, ahead of the clients.
        let signIn = app.descendants(matching: .any)["agentMethod.oauth"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        XCTAssertTrue(signIn.label.localizedCaseInsensitiveContains("Recommended"), signIn.label)
        XCTAssertTrue(app.staticTexts["agentSetupSignIn"].label.contains("sign in with Apple"))
        XCTAssertTrue(app.staticTexts["snippet.url"].label.contains("https://api.eddy.au/mcp"))

        let claudeCode = app.buttons["agentClient.claude-code"]
        reveal(claudeCode, in: app)
        XCTAssertTrue(claudeCode.isHittable)
        XCTAssertTrue(app.buttons["agentClient.claude-ai"].exists)
        XCTAssertTrue(app.buttons["agentClient.chatgpt"].exists)
        XCTAssertEqual(claudeCode.value as? String, "Collapsed")
        claudeCode.tap()
        XCTAssertEqual(claudeCode.value as? String, "Expanded")
        let snippet = app.staticTexts["snippet.claude-code-oauth"]
        XCTAssertTrue(snippet.waitForExistence(timeout: 5))
        XCTAssertEqual(snippet.label, "claude mcp add --transport http eddy https://api.eddy.au/mcp")

        // Copy shows "Copied" for a moment.
        let copy = app.buttons["copy.claude-code-oauth"]
        reveal(copy, in: app)
        copy.tap()
        XCTAssertEqual(copy.label, "Copied")
    }

    func testCreatingAKeyShowsItOnceAndFillsItIn() throws {
        let app = try launch()
        app.buttons["noPlanToday"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Connect an agent"].waitForExistence(timeout: 10))

        let claudeCode = app.buttons["agentClient.claude-code"]
        reveal(claudeCode, in: app)
        claudeCode.tap()
        let create = app.buttons["agentSetupCreateKey"]
        reveal(create, in: app)
        XCTAssertTrue(create.isHittable)
        create.tap()

        let key = app.staticTexts["snippet.apiKey"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        XCTAssertEqual(key.label, "eddy_sk_77d0_example_key_for_ui_tests")
        XCTAssertTrue(app.staticTexts["agentSetupKeyShownOnce"].exists)
        // The Claude Code key snippet above now carries the key.
        let keyed = app.staticTexts["snippet.claude-code"]
        reveal(keyed, in: app, above: true)
        XCTAssertTrue(keyed.label.contains("Bearer eddy_sk_77d0_example_key_for_ui_tests"), keyed.label)
    }

    func testOfflineWithNothingCachedLinksTheFullGuide() throws {
        let app = try launch(withContent: false)
        app.buttons["noPlanToday"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["agentSetupUnavailable"].waitForExistence(timeout: 10))
        let guide = app.buttons["agentSetupFullGuide"]
        XCTAssertTrue(guide.exists)
        guide.tap()
        // SFSafariViewController's own Done button closes the sheet.
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
    }

    func testSettingsAgentOpensTheSetupScreenAndKeepsAPIKeys() throws {
        let app = try launch()
        XCTAssertTrue(app.buttons["openSettings"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["openSettings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
        let connect = app.buttons["connectAgent"].firstMatch
        let apiKeys = app.buttons["apiKeys"].firstMatch
        reveal(apiKeys, in: app)
        XCTAssertTrue(apiKeys.isHittable)
        XCTAssertTrue(connect.exists)
        let header = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Agent")).firstMatch
        XCTAssertTrue(header.exists)

        connect.tap()
        XCTAssertTrue(app.descendants(matching: .any)["agentMethod.oauth"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        reveal(apiKeys, in: app)
        apiKeys.tap()
        XCTAssertTrue(app.staticTexts["My agent"].waitForExistence(timeout: 5))
        let guide = app.buttons["agentSetupGuide"]
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        guide.tap()
        XCTAssertTrue(app.navigationBars["Connect an agent"].waitForExistence(timeout: 5))
    }
}
