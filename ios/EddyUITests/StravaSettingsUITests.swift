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
        let toggle = app.switches["stravaAutoUpload"].firstMatch
        scrollTo(toggle, in: app)
        XCTAssertEqual(toggle.value as? String, "1")   // on by default once connected
        snap("strava-settings-connected")

        // The switch reads the synced preference back from the store, so its value can lag the tap by a moment.
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(waitForValue(toggle, "0"), "auto-upload should turn off, is \(String(describing: toggle.value))")
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(waitForValue(toggle, "1"), "auto-upload should turn back on, is \(String(describing: toggle.value))")

        let disconnect = app.buttons["stravaDisconnect"].firstMatch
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
        let hide = app.buttons["Hide from feed"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        hide.tap()
        let hidden = NSPredicate(format: "label CONTAINS %@", "Hide from feed")
        expectation(for: hidden, evaluatedWith: gtg)
        waitForExpectations(timeout: 5)

        // Turning auto-upload off hides the pickers: nothing uploads, whatever they say.
        app.switches["stravaAutoUpload"].firstMatch.switches.firstMatch.tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.buttons["stravaVisibility-gtg"].firstMatch)
        waitForExpectations(timeout: 5)
    }
}
