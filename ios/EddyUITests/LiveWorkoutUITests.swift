import XCTest

/// Happy path: start a routine, log a set, rest, finish, see it in History.
/// Runs with `-eddy-ui-testing`: in-memory store, signed-in stub user, seeded fixtures, no network.
@MainActor
final class LiveWorkoutUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testLogRoutineWorkoutEndToEnd() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing"]
        app.launch()

        // Train → Push Day → Start routine
        app.tabBars.buttons["Train"].tap()
        let routine = app.buttons["routine-Push Day"]
        XCTAssertTrue(routine.waitForExistence(timeout: 10))
        routine.tap()
        app.buttons["startRoutine"].tap()

        // Live workout shows the exercise and the previous performance inline
        XCTAssertTrue(app.staticTexts["exerciseName-0"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["exerciseName-0"].label, "Bench Press (UI Test)")
        XCTAssertTrue(app.buttons["previous-0-0"].label.contains("60 kg × 8"))

        // Log 62.5 × 8 on set 1
        let weight = app.textFields["weight-0-0"]
        weight.tap()
        weight.typeText("62.5")
        let reps = app.textFields["reps-0-0"]
        reps.tap()
        reps.typeText("8")
        app.buttons["complete-0-0"].tap()

        // Rest timer starts automatically; skip it
        let skip = app.buttons["skipRest"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        XCTAssertFalse(skip.waitForExistence(timeout: 2))

        // Finish → summary with one set and a PR
        app.buttons["finishWorkout"].tap()
        let confirm = app.alerts.buttons["Finish"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["summaryDone"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["summarySets"].label, "1")          // the unticked set 2 was dropped
        XCTAssertTrue(app.staticTexts["pr-ui-bench-press"].exists)          // 62.5 × 8 beats last week's 60 × 8
        app.buttons["summaryDone"].tap()

        // History lists the finished workout
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["Push Day"].waitForExistence(timeout: 5))
    }
}
