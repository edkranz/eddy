import XCTest

/// Settings › Agent › Coach notes shows the agent's seeded notes (UITestSeeder.coachNotes), and Edit → Save writes them
/// back. `EDDY_SCREENSHOT_DIR` (`TEST_RUNNER_EDDY_SCREENSHOT_DIR=…`) also saves `coach-notes-<theme>.png` and
/// `coach-notes-editor-<theme>.png`; `EDDY_SCREENSHOT_THEME` picks the paper (book by default).
@MainActor
final class CoachNotesUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testSeededNotesShowAndEditRoundTrips() {
        let app = XCUIApplication()
        let theme = ProcessInfo.processInfo.environment["EDDY_SCREENSHOT_THEME"] ?? "book"
        app.launchArguments = ["-eddy-ui-testing", "-eddy-appearance", theme]
        app.launch()

        XCTAssertTrue(app.buttons["openSettings"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["openSettings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
        let row = app.buttons["coachNotes"].firstMatch
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp() }
        XCTAssertTrue(row.isHittable)
        row.tap()

        // Rendered: the intro, the `##` sections as card titles, nested bullets and bold without their markup.
        XCTAssertTrue(text(app, containing: "Intermediate lifter").waitForExistence(timeout: 5))
        XCTAssertTrue(text(app, equalTo: "Athlete profile").exists)
        XCTAssertTrue(text(app, equalTo: "Standing decisions").exists)
        XCTAssertTrue(text(app, containing: "Tuck → advanced tuck first").exists)
        XCTAssertTrue(text(app, containing: "Trains mornings before work").exists)
        XCTAssertFalse(text(app, containing: "**").exists)
        XCTAssertTrue(text(app, containing: "Last updated").exists)
        snap("coach-notes-\(theme)")

        // Edit → Save: the editor opens focused with the cursor after the last line; a new section goes on the end.
        app.buttons["editCoachNotes"].tap()
        let editor = app.textViews["coachNotesEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue((editor.value as? String)?.hasPrefix("Intermediate lifter") == true)
        XCTAssertTrue(app.staticTexts["Your agent reads and rewrites these notes."].exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        snap("coach-notes-editor-\(theme)")
        let count = app.staticTexts["coachNotesCount"]
        let before = characters(count.label)
        let added = "\n\n## Edited in app\n- **Squat** twice a week"
        editor.typeText(added)
        XCTAssertEqual(characters(count.label), before + added.utf16.count)
        app.buttons["saveCoachNotes"].tap()

        let edited = text(app, equalTo: "Edited in app")
        XCTAssertTrue(text(app, containing: "Intermediate lifter").waitForExistence(timeout: 5))
        for _ in 0..<6 where !(edited.exists && edited.isHittable) { app.swipeUp() }
        XCTAssertTrue(edited.exists)
        XCTAssertTrue(text(app, containing: "Squat twice a week").exists)

        // Reopening the editor shows the saved Markdown.
        app.buttons["editCoachNotes"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let saved = (editor.value as? String) ?? ""
        XCTAssertTrue(saved.hasPrefix("Intermediate lifter"), saved)
        XCTAssertTrue(saved.hasSuffix("if the shoulder stays quiet." + added), saved)
        app.buttons["cancelCoachNotes"].tap()
        XCTAssertTrue(edited.waitForExistence(timeout: 5))
    }

    /// "123 of 20000 characters" → 123.
    private func characters(_ label: String) -> Int {
        Int(label.prefix { $0.isNumber }) ?? -1
    }

    private func text(_ app: XCUIApplication, equalTo label: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch
    }

    private func text(_ app: XCUIApplication, containing label: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)   // the push or sheet settles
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
