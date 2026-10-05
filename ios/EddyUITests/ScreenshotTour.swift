import XCTest

/// Walks every tab and main sub-screen with demo data and saves a PNG of each.
/// Skipped unless the runner gets `EDDY_SCREENSHOT_DIR` (pass `TEST_RUNNER_EDDY_SCREENSHOT_DIR=… xcodebuild test`).
/// Optional: `EDDY_SCREENSHOT_APPEARANCE` = light | dark (file suffix), `EDDY_SCREENSHOT_TEXT_SIZE` = a UICTContentSizeCategory name.
@MainActor
final class ScreenshotTour: XCTestCase {
    private var app: XCUIApplication!
    private var directory: URL!
    private var suffix = ""

    override func setUpWithError() throws {
        continueAfterFailure = true
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["EDDY_SCREENSHOT_DIR"], !dir.isEmpty else {
            throw XCTSkip("Set EDDY_SCREENSHOT_DIR to capture screenshots.")
        }
        directory = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Set the simulator's appearance first (`xcrun simctl ui booted appearance dark`); this only names the files.
        let appearance = env["EDDY_SCREENSHOT_APPEARANCE"] ?? "light"
        suffix = "-" + appearance
        app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        if let size = env["EDDY_SCREENSHOT_TEXT_SIZE"], !size.isEmpty {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size]
            suffix += "-" + size
        }
    }

    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 1.0)
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: directory.appending(path: "\(name)\(suffix).png"))
    }

    private func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    /// Taps the element if it shows up; the tour carries on either way so one missing screen doesn't hide the rest.
    @discardableResult
    private func open(_ element: XCUIElement) -> Bool {
        guard element.waitForExistence(timeout: 3) else {
            XCTFail("Missing \(element)")
            return false
        }
        element.tap()
        return true
    }

    private func tab(_ name: String) {
        app.tabBars.buttons[name].tap()
    }

    func testTour() {
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10))

        // Today
        snap("today")
        app.swipeUp()
        snap("today-bottom")
        app.swipeDown()

        // Settings
        open(app.buttons["openSettings"].firstMatch)
        snap("settings")
        app.swipeUp()
        snap("settings-bottom")
        app.swipeDown()
        if open(app.buttons["trainingStatusInfo"].firstMatch) {
            snap("settings-training-status-info")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        }
        open(app.buttons["healthSettings"].firstMatch)
        snap("settings-health")
        back()
        for _ in 0..<3 where !app.buttons["apiKeys"].firstMatch.isHittable { app.swipeUp() }
        if open(app.buttons["apiKeys"].firstMatch) {
            snap("settings-api-keys")
            back()
        }
        app.swipeDown()
        app.swipeDown()
        if open(app.buttons["Muscle recovery"].firstMatch) {
            snap("settings-muscle-recovery")
            back()
        }
        open(app.buttons["Done"].firstMatch)

        // Train
        tab("Train")
        snap("train")
        open(app.buttons["Mobility routines"].firstMatch)
        snap("mobility")
        back()
        open(app.buttons["Exercise library"].firstMatch)
        snap("exercise-library")
        back()
        open(app.buttons["routine-Push Day"].firstMatch)
        snap("routine")
        back()

        // Body
        tab("Body")
        snap("body-recovery")
        open(app.buttons["Skills"].firstMatch)
        snap("body-skills")
        open(app.buttons["Measurements"].firstMatch)
        snap("body-measurements")

        // History
        tab("History")
        snap("history")
        open(app.buttons["previousMonth"].firstMatch)
        snap("history-previous-month")
        open(app.buttons["nextMonth"].firstMatch)
        if open(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Old Push'")).firstMatch) {
            snap("workout-detail")
            back()
        }
        open(app.buttons["Weekly stats"].firstMatch)
        snap("history-weekly-stats")
        back()
        open(app.buttons["Runs & activities"].firstMatch)
        snap("history-activities")
        back()

        // Fuel
        tab("Fuel")
        snap("fuel")
        open(app.buttons["fuel-quick-add"].firstMatch)
        snap("fuel-quick-add")
        open(app.buttons["Cancel"].firstMatch)

        // Live workout
        tab("Train")
        open(app.buttons["routine-Push Day"].firstMatch)
        open(app.buttons["startRoutine"].firstMatch)
        XCTAssertTrue(app.staticTexts["exerciseName-0"].waitForExistence(timeout: 10))
        snap("live-workout")
    }

    func testHealthOnboarding() {
        app.launchArguments.append("-eddy-ui-health")
        app.launch()
        XCTAssertTrue(app.buttons["onboardingConnectHealth"].waitForExistence(timeout: 10))
        snap("health-onboarding")
    }
}
