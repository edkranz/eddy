import XCTest

/// Settings › Strava with the UI-test Strava service (no network, no browser): disconnected by default, connected as
/// "Eddie" with `-eddy-ui-strava-connected`. Saves a screenshot of each state to `EDDY_SCREENSHOT_DIR` when set.
@MainActor
final class StravaSettingsUITests: XCTestCase {
    /// StravaSettingsSection.autoUploadOffHint.
    static let offHint = "Turn on automatic upload to choose."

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

    private func waitForValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval = 3) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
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
        XCTAssertEqual(connected.label, "Connected as Eddie")
        let disconnect = app.buttons["stravaDisconnect"].firstMatch
        let toggle = app.switches["stravaAutoUpload"].firstMatch
        scrollTo(toggle, in: app)
        XCTAssertEqual(toggle.value as? String, "1")   // on by default once connected
        snap("strava-settings-connected")

        // The switch reads the synced preference back from the store, so its value can lag the tap by a moment.
        let strength = app.descendants(matching: .any)["stravaVisibility-strength"].firstMatch
        XCTAssertTrue(strength.exists)
        XCTAssertTrue(strength.isEnabled)
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(waitForValue(toggle, "0"), "auto-upload should turn off, is \(String(describing: toggle.value))")
        // With nothing uploading, who sees the activities is not a choice yet.
        XCTAssertFalse(strength.isEnabled)
        let hint = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", StravaSettingsUITests.offHint)).firstMatch
        for _ in 0..<4 where !hint.waitForExistence(timeout: 1) { app.swipeUp() }   // the footer, below the section
        XCTAssertTrue(hint.exists)
        for _ in 0..<4 where !(toggle.exists && toggle.isHittable) { app.swipeDown() }
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(waitForValue(toggle, "1"), "auto-upload should turn back on, is \(String(describing: toggle.value))")
        XCTAssertTrue(strength.isEnabled)

        scrollTo(disconnect, in: app)
        disconnect.tap()
        let confirm = app.sheets.buttons["Disconnect"].firstMatch.exists
            ? app.sheets.buttons["Disconnect"].firstMatch
            : app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Disconnect", "stravaDisconnect")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        // The section shrinks back above where the list is scrolled: look for Connect on the way up.
        let connect = app.buttons["stravaConnect"].firstMatch
        for _ in 0..<6 where !connect.waitForExistence(timeout: 1) { app.swipeDown() }
        XCTAssertTrue(connect.exists)
        XCTAssertFalse(app.staticTexts["stravaConnected"].exists)
    }

    func testConnectedSetsTheVisibilityOfEachKind() {
        let app = openSettings(["-eddy-ui-strava-connected"])
        XCTAssertTrue(app.staticTexts["stravaConnected"].firstMatch.waitForExistence(timeout: 5))
        // The list is lazy: each picker is checked once scrolled into view, top to bottom.
        for kind in ["strength", "mobility", "max_test", "gtg"] {
            scrollTo(app.buttons["stravaVisibility-\(kind)"].firstMatch, in: app)
        }
        let gtg = app.buttons["stravaVisibility-gtg"].firstMatch
        XCTAssertTrue(gtg.label.contains("Show in feed"), "GTG days should show in the feed by default, is \(gtg.label)")
        snap("strava-settings-visibility")

        gtg.tap()
        let hide = app.buttons["Hide from home feed"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        hide.tap()
        let hidden = NSPredicate(format: "label CONTAINS %@", "Hide from home feed")
        expectation(for: hidden, evaluatedWith: gtg)
        waitForExpectations(timeout: 5)

        // Turning auto-upload off disables the pickers: nothing uploads, whatever they say, and the choice is kept.
        let toggle = app.switches["stravaAutoUpload"].firstMatch
        for _ in 0..<6 where !(toggle.exists && toggle.isHittable) { app.swipeDown() }
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(waitForValue(toggle, "0"), "auto-upload should turn off, is \(String(describing: toggle.value))")
        for _ in 0..<6 where !gtg.exists { app.swipeUp() }
        XCTAssertFalse(gtg.isEnabled)
        XCTAssertTrue(gtg.label.contains("Hide from home feed"), "the choice should stay, is \(gtg.label)")
    }
}
