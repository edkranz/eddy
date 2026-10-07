import XCTest

/// A set that beats the seeded history (2 × 60 kg × 8 two days ago) shows the PR toast; a lighter one does not.
/// `EDDY_SCREENSHOT_DIR` (`TEST_RUNNER_EDDY_SCREENSHOT_DIR=…`) also saves the toast as `pr-toast-<theme>.png`.
@MainActor
final class PRToastUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testARecordSetShowsTheToast() {
        let app = XCUIApplication()
        let theme = ProcessInfo.processInfo.environment["EDDY_SCREENSHOT_THEME"] ?? "book"
        app.launchArguments = ["-eddy-ui-testing", "-eddy-appearance", theme]
        app.launch()

        app.buttons["tab-train"].tap()
        let routine = app.buttons["routine-Push Day"]
        XCTAssertTrue(routine.waitForExistence(timeout: 10))
        routine.tap()
        app.buttons["startRoutine"].tap()
        XCTAssertTrue(app.buttons["exerciseName-0"].waitForExistence(timeout: 10))

        // 62.5 × 8 beats last time's 60 × 8.
        log(app, set: "0-0", kg: "62.5", reps: "8")
        let toast = app.buttons["prToast"]
        XCTAssertTrue(toast.waitForExistence(timeout: 3))
        XCTAssertTrue(toast.label.contains("Bench Press (UI Test), 62.5 kg × 8"), toast.label)
        XCTAssertTrue(toast.label.contains("Heaviest weight"), toast.label)
        snap("pr-toast-\(theme)")

        // A tap dismisses it.
        toast.tap()
        XCTAssertTrue(waitForDisappearance(toast, timeout: 2))

        // 50 × 8 beats nothing (and today's 500 + 400 kg stays under last time's 960 kg): no toast.
        log(app, set: "0-1", kg: "50", reps: "8")
        XCTAssertFalse(toast.waitForExistence(timeout: 2))
    }

    private func waitForDisappearance(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    private func log(_ app: XCUIApplication, set: String, kg: String, reps: String) {
        let weight = app.textFields["weight-\(set)"]
        weight.tap()
        weight.typeText(kg)
        let repsField = app.textFields["reps-\(set)"]
        repsField.tap()
        repsField.typeText(reps)
        app.buttons["complete-\(set)"].tap()
    }

    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 0.6)   // the slide-in settles
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["EDDY_SCREENSHOT_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: url.appending(path: "\(name).png"))
        }
    }
}
