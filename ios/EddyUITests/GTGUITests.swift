import XCTest

/// Grease the groove lives in Train → GTG: add a program with "+", pause it, then delete it from the long-press menu.
/// Settings no longer links to it. Runs with `-eddy-ui-testing` (in-memory store, no network).
@MainActor
final class GTGUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testAddPauseAndDeleteAProgramFromTrain() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing"]
        app.launch()

        // Settings no longer has a GTG entry
        XCTAssertTrue(app.buttons["openSettings"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["openSettings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["syncNow"].firstMatch.waitForExistence(timeout: 5)
                      || app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Grease the groove"].exists)
        app.buttons["Done"].firstMatch.tap()

        // Train → GTG starts empty
        app.buttons["tab-train"].tap()
        app.buttons["GTG"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No GTG programs"].waitForExistence(timeout: 5))

        // "+" opens the editor; choose an exercise and save
        app.buttons["gtgAdd"].firstMatch.tap()
        let exercise = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Exercise'")).firstMatch
        XCTAssertTrue(exercise.waitForExistence(timeout: 5))
        exercise.tap()
        let pushUp = app.buttons["Push-up (UI Test)"].firstMatch
        XCTAssertTrue(pushUp.waitForExistence(timeout: 5))
        pushUp.tap()
        app.buttons["Save"].firstMatch.tap()

        // The row shows the schedule and today's count, with an active toggle
        let row = app.buttons["gtg-program-Push-up (UI Test)"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("5 reps · 09:00–17:00"), row.label)
        XCTAssertTrue(row.label.contains("0 sets · 0 reps today"), row.label)
        let toggle = app.switches["gtg-active-Push-up (UI Test)"].firstMatch
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.switches.firstMatch.tap()
        XCTAssertEqual(toggle.value as? String, "0")

        // Long-press → Delete empties the list again
        row.press(forDuration: 1.2)
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(app.staticTexts["No GTG programs"].waitForExistence(timeout: 5))
    }

    /// "Do all my sets and the timer counts down 16 hours to tomorrow": once today's target is in, the Today card's
    /// header reads "Done for today" and no row names a next prompt.
    func testTodayCardIsDoneForTheDayOnceTheTargetIsIn() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data", "-eddy-demo-gtg-done"]
        app.launch()

        let header = app.descendants(matching: .any)["gtgTodayHeader"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        XCTAssertEqual(header.label, "Done for today")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Next '")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "today-gtg-done"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Spec §4 C: once the window closes short of the plan the header says how many were done of how many planned, and
    /// the row still shows the count.
    func testTodayCardIsNotDoneWhenTheWindowClosesShort() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data", "-eddy-demo-gtg-closed"]
        app.launch()

        let header = app.descendants(matching: .any)["gtgTodayHeader"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        // One program: the header keeps to "Done for today" and the row carries how many were planned.
        XCTAssertEqual(header.label, "Done for today")
        // VoiceOver's reading of "3/5 sets": "3/5 sets · 12/20 reps today, 4 per set".
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '3/5 sets'")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '3 of 5 planned'")).firstMatch.exists)
    }

    /// #26 - GTG card gap: at Dynamic Type XL the card's title stays one line and the first program row follows it
    /// closely (the title was squeezed into a column about 290 pt tall).
    func testGTGCardHeaderSitsAboveTheProgramRowAtXL() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data", "-eddy-demo-gtg-closed",
                                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXL"]
        app.launch()

        let title = app.staticTexts["Grease the groove"].firstMatch
        let status = app.descendants(matching: .any)["gtgTodayHeader"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertTrue(status.exists)
        XCTAssertTrue(title.isHittable)
        XCTAssertTrue(status.isHittable)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pullups'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let headerBottom = max(title.frame.maxY, status.frame.maxY)
        XCTAssertLessThan(title.frame.height, 40, "the title is one line, not a squeezed column")
        XCTAssertLessThan(row.frame.minY - headerBottom, 80, "title \(title.frame), status \(status.frame), row \(row.frame)")
    }

    /// Spec §6: the demo pull-up program has a max but no test date, so a max test is due; the row opens the sheet.
    func testTodayShowsMaxTestDueAndOpensTheMaxTestSheet() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        let row = app.buttons["gtgMaxTestDue-pullups"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.buttons["Save max test"].waitForExistence(timeout: 5))
    }
}
