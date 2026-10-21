import XCTest

/// Settings: the cable and machine steps, and the Coach screen under Agent (UI-test coach service, no network).
@MainActor
final class SettingsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openSettings(_ arguments: [String] = []) -> XCUIApplication {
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
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    /// Cable step reads "Default" until stepped; each tap moves it half a kilo, and stepping back onto 2.5 is "Default".
    func testCableStepStepperSavesHalfKiloSteps() {
        let app = openSettings()
        let stepper = app.steppers["cableStep"].firstMatch
        scrollTo(stepper, in: app)
        XCTAssertEqual(stepper.label, "Cable step, Default")
        let increment = stepper.buttons["cableStep-Increment"]
        increment.tap()
        XCTAssertEqual(stepper.label, "Cable step, 3 kg")
        increment.tap()
        XCTAssertEqual(stepper.label, "Cable step, 3.5 kg")
        let machine = app.steppers["machineStep"].firstMatch
        scrollTo(machine, in: app)
        XCTAssertEqual(machine.label, "Machine step, Default")
        scrollTo(stepper, in: app)

        // Saved: Settings reopens on the same step.
        app.buttons["Done"].firstMatch.tap()
        let settings = app.buttons["openSettings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let reopened = app.steppers["cableStep"].firstMatch
        scrollTo(reopened, in: app)
        XCTAssertEqual(reopened.label, "Cable step, 3.5 kg")
        let decrement = reopened.buttons["cableStep-Decrement"]
        decrement.tap()
        decrement.tap()
        decrement.tap()
        XCTAssertEqual(reopened.label, "Cable step, 2 kg")
        reopened.buttons["cableStep-Increment"].tap()
        XCTAssertEqual(reopened.label, "Cable step, Default")   // back on 2.5
    }

    func testCoachScreenShowsWeekLimitationsAndTasks() {
        let app = openSettings()
        let row = app.buttons["coach"].firstMatch
        scrollTo(row, in: app)
        row.tap()
        XCTAssertTrue(app.otherElements["coachScreen"].firstMatch.waitForExistence(timeout: 5)
            || app.collectionViews["coachScreen"].firstMatch.waitForExistence(timeout: 5))
        for title in ["Week", "Limitations", "Coach tasks", "Coach notes"] {
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", title)).firstMatch.exists
                || app.otherElements.matching(NSPredicate(format: "label ==[c] %@", title)).firstMatch.exists, title)
        }
        XCTAssertTrue(app.staticTexts["Monday"].exists)
        XCTAssertTrue(app.staticTexts["Wednesday"].exists)
        XCTAssertTrue(app.staticTexts["Left shoulder"].exists)
        XCTAssertTrue(app.staticTexts["No overhead pressing"].exists)
        XCTAssertTrue(app.staticTexts["Retest bench"].exists)
        XCTAssertTrue(app.staticTexts["Review the deload"].exists)
        XCTAssertFalse(app.staticTexts["Your coach hasn't set a weekly schedule."].exists)
        let any = app.descendants(matching: .any)
        let containing = { (text: String) in any.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
        // One line per session, and task dates read as dates.
        XCTAssertTrue(containing("Strength · 07:00 · Heavy day").exists)
        XCTAssertTrue(containing("overdue").exists)
        XCTAssertFalse(containing("2026-10-20").exists)
        // The notes preview is this phone's synced notes (UITestSeeder.coachNotes), not the coach snapshot's.
        let notes = app.buttons["coachNotesLink"].firstMatch
        scrollTo(notes, in: app)
        XCTAssertTrue(notes.label.contains("Intermediate lifter"), notes.label)
    }

    func testCoachScreenWithNoWeek() {
        let app = openSettings(["-eddy-ui-coach-empty"])
        let row = app.buttons["coach"].firstMatch
        scrollTo(row, in: app)
        row.tap()
        XCTAssertTrue(app.staticTexts["Your coach hasn't set a weekly schedule."].waitForExistence(timeout: 5))
    }

    /// Connected Strava lists a visibility picker per kind, and the footer says whose privacy setting rules.
    func testStravaVisibilityPickers() {
        let app = openSettings(["-eddy-ui-strava-connected"])
        let workouts = app.buttons["stravaVisibility-strength"].firstMatch
        XCTAssertTrue(app.staticTexts["stravaConnected"].firstMatch.waitForExistence(timeout: 5))
        scrollTo(workouts, in: app)
        // The list is lazy: each picker below is checked once scrolled into view.
        for kind in ["mobility", "max_test", "gtg"] {
            let picker = app.buttons["stravaVisibility-\(kind)"].firstMatch
            for _ in 0..<3 where !picker.exists { app.swipeUp() }
            XCTAssertTrue(picker.exists, "no picker for \(kind)")
        }
        let footer = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'follows your Strava privacy setting'")).firstMatch
        for _ in 0..<3 where !footer.exists { app.swipeUp() }
        XCTAssertTrue(footer.exists)
        // Back up until the picker is clear of the navigation bar: under the bar it still reads as hittable, but a tap
        // there lands on the bar.
        let bar = app.navigationBars.firstMatch.frame.maxY
        for _ in 0..<6 where !workouts.isHittable || workouts.frame.minY < bar { app.swipeDown() }
        XCTAssertTrue(workouts.label.contains("Show in feed") || (workouts.value as? String) == "Show in feed", workouts.debugDescription)
        workouts.tap()
        let hide = app.buttons["Hide from home feed"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        hide.tap()
        XCTAssertTrue(NSPredicate(format: "label CONTAINS 'Hide from home feed' OR value == 'Hide from home feed'")
            .evaluate(with: app.buttons["stravaVisibility-strength"].firstMatch))
    }
}
