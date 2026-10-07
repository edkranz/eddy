import XCTest

/// Settings › Strava with the UI-test Strava service (no network, no browser): disconnected by default, connected as
/// "Eddie" with `-eddy-ui-strava-connected`. Saves a screenshot of each state to `EDDY_SCREENSHOT_DIR` when set.
@MainActor
final class StravaSettingsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openSettings(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing"] + arguments
        app.launch()
        let settings = app.buttons["openSettings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
        return app
    }

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp() }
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

    func testDisconnectedShowsConnectAndConnectingShowsTheAthlete() {
        let app = openSettings([])
        let connect = app.buttons["stravaConnect"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        scrollTo(connect, in: app)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Strava")).firstMatch.exists)
        XCTAssertFalse(app.switches["stravaAutoUpload"].exists)
        snap("strava-settings-disconnected")

        connect.tap()
        let connected = app.staticTexts["stravaConnected"].firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 5))
        XCTAssertEqual(connected.label, "Connected as Eddie")
        XCTAssertFalse(app.buttons["stravaConnect"].exists)
    }

    func testConnectedShowsTheToggleAndDisconnectAsks() {
        let app = openSettings(["-eddy-ui-strava-connected"])
        let connected = app.staticTexts["stravaConnected"].firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 5))
        let disconnect = app.buttons["stravaDisconnect"].firstMatch
        scrollTo(disconnect, in: app)
        XCTAssertEqual(connected.label, "Connected as Eddie")
        let toggle = app.switches["stravaAutoUpload"].firstMatch
        XCTAssertTrue(toggle.exists)
        XCTAssertEqual(toggle.value as? String, "1")   // on by default once connected
        snap("strava-settings-connected")

        toggle.switches.firstMatch.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.switches.firstMatch.tap()
        XCTAssertEqual(toggle.value as? String, "1")

        disconnect.tap()
        let confirm = app.sheets.buttons["Disconnect"].firstMatch.exists
            ? app.sheets.buttons["Disconnect"].firstMatch
            : app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Disconnect", "stravaDisconnect")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["stravaConnect"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["stravaConnected"].exists)
    }
}
