import XCTest

/// Settings › Account with the UI-test account service (no network): Delete account asks for the word DELETE, then
/// returns to sign-in; offline it can't confirm the deletion, says so and keeps the account. Saves screenshots to
/// `EDDY_SCREENSHOT_DIR` when set.
@MainActor
final class AccountSettingsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openSettings(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-appearance", "light"] + arguments
        app.launch()
        let settings = app.buttons["openSettings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
        return app
    }

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["EDDY_SCREENSHOT_DIR"], !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appending(path: "\(name).png"))
        }
    }

    private func openDeleteSheet(_ app: XCUIApplication) -> (field: XCUIElement, confirm: XCUIElement) {
        // Settings is a lazy list: the Account card near the bottom exists only once scrolled to.
        let delete = app.buttons["deleteAccount"].firstMatch
        scrollTo(delete, in: app)
        XCTAssertTrue(app.buttons["exportData"].firstMatch.exists)
        XCTAssertTrue(app.buttons["importData"].firstMatch.exists)
        snap("account-settings-card")
        delete.tap()
        let confirm = app.buttons["confirmDeleteAccount"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.isEnabled)
        return (app.textFields["deleteConfirmField"].firstMatch, confirm)
    }

    func testDeleteAccountNeedsTheWordThenReturnsToSignIn() {
        let app = openSettings()
        let (field, confirm) = openDeleteSheet(app)
        snap("account-delete-confirm")
        field.tap()
        field.typeText("delete")
        XCTAssertFalse(confirm.isEnabled)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "DELETE")
        XCTAssertTrue(confirm.isEnabled)
        snap("account-delete-confirm-typed")
        confirm.tap()
        // The device is wiped and signed out: the sign-in screen, not Settings.
        XCTAssertTrue(app.staticTexts["Eddy"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["openSettings"].exists)
    }

    func testOfflineDeleteSaysItCouldNotConfirmAndKeepsTheAccount() {
        let app = openSettings(["-eddy-ui-account-offline"])
        let (field, confirm) = openDeleteSheet(app)
        field.tap()
        field.typeText("DELETE")
        confirm.tap()
        let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "confirm the deletion")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["deleteAccount"].firstMatch.waitForExistence(timeout: 5))
    }
}
