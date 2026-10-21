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
        app.buttons["tab-train"].tap()
        let routine = app.buttons["routine-Push Day"]
        XCTAssertTrue(routine.waitForExistence(timeout: 10))
        routine.tap()
        app.buttons["startRoutine"].tap()

        // Live workout shows the exercise and the previous performance inline
        XCTAssertTrue(app.buttons["exerciseName-0"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["exerciseName-0"].label, "Bench Press (UI Test)")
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

        // Finish (set 2 is unticked, so it asks) → summary with one set and a PR
        app.buttons["finishWorkout"].tap()
        let confirm = app.alerts.buttons["Finish"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(app.alerts.staticTexts["1 set isn't ticked. Unticked sets are discarded."].exists)
        confirm.tap()
        XCTAssertTrue(app.buttons["summaryDone"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["summarySets"].label, "1")          // the unticked set 2 was dropped
        XCTAssertTrue(app.staticTexts["pr-ui-bench-press"].exists)          // 62.5 × 8 beats last week's 60 × 8
        app.buttons["summaryDone"].tap()

        // History lists the finished workout
        app.buttons["tab-history"].tap()
        XCTAssertTrue(app.staticTexts["Push Day"].waitForExistence(timeout: 5))
    }

    /// The rest panel stays under the keyboard instead of riding it up: the set being typed keeps the space above the
    /// keyboard, and the first scroll puts the keyboard away with the rest still running.
    func testTypingWhileRestingKeepsTheFieldAboveTheKeyboard() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing"]
        app.launch()
        app.buttons["tab-train"].tap()
        let routine = app.buttons["routine-Push Day"]
        XCTAssertTrue(routine.waitForExistence(timeout: 10))
        routine.tap()
        app.buttons["startRoutine"].tap()
        XCTAssertTrue(app.buttons["complete-0-0"].waitForExistence(timeout: 10))
        app.buttons["complete-0-0"].tap()
        XCTAssertTrue(app.buttons["skipRest"].waitForExistence(timeout: 5))

        let reps = app.textFields["reps-0-1"]
        reps.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        reps.typeText("6")
        XCTAssertEqual(reps.value as? String, "6")
        XCTAssertTrue(reps.isHittable)
        XCTAssertLessThanOrEqual(reps.frame.maxY, keyboard.frame.minY)
        // The panel sits under the keyboard: its Skip button is covered.
        XCTAssertFalse(app.buttons["skipRest"].isHittable)

        app.collectionViews.firstMatch.swipeDown()
        XCTAssertTrue(waitUntilGone(keyboard))
        XCTAssertTrue(app.buttons["skipRest"].isHittable)
    }

    /// Tapping a number field puts the cursor at the end of its text, on the current (inverse) set and on the others:
    /// a tap on the left of "62.5" would otherwise put the "0" in front ("062.5").
    func testTappingANumberFieldPutsTheCursorAtTheEnd() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing"]
        app.launch()
        app.buttons["tab-train"].tap()
        let routine = app.buttons["routine-Push Day"]
        XCTAssertTrue(routine.waitForExistence(timeout: 10))
        routine.tap()
        app.buttons["startRoutine"].tap()
        XCTAssertTrue(app.textFields["weight-0-0"].waitForExistence(timeout: 10))

        for id in ["weight-0-0", "weight-0-1"] {   // the current set, then the next one
            let weight = app.textFields[id]
            weight.tap()
            weight.typeText("62.5")
            app.textFields["reps-0-0"].tap()
            // Off centre, where a thumb might land.
            weight.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
            weight.typeText("0")
            XCTAssertEqual(weight.value as? String, "62.50", id)
        }
    }

    /// A tick scrolls the next set into view: in Upper A's superset (curls and push-ups) the curl's first set is
    /// followed by the push-ups' first, further down.
    func testATickScrollsToTheNextSetOfTheSuperset() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        app.buttons["tab-train"].tap()
        let routine = app.buttons["routine-Upper A"]
        XCTAssertTrue(routine.waitForExistence(timeout: 10))
        routine.tap()
        app.buttons["startRoutine"].tap()
        XCTAssertTrue(app.buttons["complete-0-0"].waitForExistence(timeout: 10))
        app.buttons["complete-0-0"].tap()
        app.buttons["complete-0-1"].tap()
        let curl = app.buttons["complete-1-0"]
        XCTAssertTrue(curl.waitForExistence(timeout: 5))
        XCTAssertTrue(curl.isHittable)              // scrolled to after bench set 2
        let pushups = app.buttons["complete-2-0"]
        curl.tap()
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: pushups)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 5), .completed)
    }

    /// Start on a timed set counts down to get ready first (Settings › Hold countdown, 5 s by default); Start now
    /// begins the hold.
    func testAHoldCountsDownBeforeItStarts() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        app.buttons["tab-train"].tap()
        let mobility = app.buttons["Mobility"].firstMatch
        XCTAssertTrue(mobility.waitForExistence(timeout: 10))
        mobility.tap()
        let start = app.buttons["Start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let hold = app.buttons["hold-0-0"]
        XCTAssertTrue(hold.waitForExistence(timeout: 10))
        hold.tap()
        let startNow = app.buttons["startHoldNow"]
        XCTAssertTrue(startNow.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Get ready'")).firstMatch.exists)
        XCTAssertFalse(app.buttons["stopHold"].exists)
        startNow.tap()
        XCTAssertTrue(app.buttons["stopHold"].waitForExistence(timeout: 5))
        XCTAssertFalse(startNow.exists)
        app.buttons["cancelHold"].tap()
        XCTAssertTrue(waitUntilGone(app.buttons["stopHold"]))
    }

    /// A carry with equipment has a kg field before its distance and time; what is typed there is logged with the set.
    func testLogWeightOnASuitcaseCarry() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        app.buttons["tab-train"].tap()
        let routine = app.buttons["routine-Carry Day"]
        XCTAssertTrue(routine.waitForExistence(timeout: 10))
        routine.tap()
        app.buttons["startRoutine"].tap()
        let weight = app.textFields["weight-0-0"]
        XCTAssertTrue(weight.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["previous-0-0"].label.contains("24 kg"))   // last time's carry, weight first
        XCTAssertTrue(app.textFields["distance-0-0"].exists)
        XCTAssertTrue(app.textFields["duration-0-0"].exists)
        weight.tap()
        weight.typeText("24")
        app.buttons["complete-0-0"].tap()
        XCTAssertTrue(app.buttons["skipRest"].waitForExistence(timeout: 5))
        app.buttons["skipRest"].tap()
        XCTAssertEqual(weight.value as? String, "24")   // the tick kept the weight typed in
    }

    /// Settings › Hold countdown stepped down to Off: Start begins the hold at once.
    func testHoldCountdownOffStartsTheHoldAtOnce() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        let settings = app.buttons["openSettings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let stepper = app.steppers["holdCountdown"].firstMatch
        XCTAssertTrue(stepper.waitForExistence(timeout: 5))
        for _ in 0..<6 where !stepper.isHittable { app.swipeUp() }
        XCTAssertEqual(stepper.label, "Hold countdown, 5 s")
        let decrement = stepper.buttons["holdCountdown-Decrement"]
        for _ in 0..<5 { decrement.tap() }
        XCTAssertEqual(stepper.label, "Hold countdown, Off")
        app.buttons["Done"].firstMatch.tap()

        app.buttons["tab-train"].tap()
        let mobility = app.buttons["Mobility"].firstMatch
        XCTAssertTrue(mobility.waitForExistence(timeout: 10))
        mobility.tap()
        let start = app.buttons["Start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let hold = app.buttons["hold-0-0"]
        XCTAssertTrue(hold.waitForExistence(timeout: 10))
        hold.tap()
        XCTAssertTrue(app.buttons["stopHold"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["startHoldNow"].exists)
        app.buttons["cancelHold"].tap()
    }

    /// ⌄ minimises the workout: the resume bar shows above the tab bar on another tab, with the rest still counting
    /// down, and tapping it brings back the same workout with its sets as they were.
    func testMinimiseAndResumeKeepsTheWorkout() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing"]
        app.launch()
        app.buttons["tab-train"].tap()
        let routine = app.buttons["routine-Push Day"]
        XCTAssertTrue(routine.waitForExistence(timeout: 10))
        routine.tap()
        app.buttons["startRoutine"].tap()
        XCTAssertTrue(app.buttons["complete-0-0"].waitForExistence(timeout: 10))
        app.buttons["complete-0-0"].tap()
        let weight = app.textFields["weight-0-1"]
        weight.tap()
        weight.typeText("70")

        app.buttons["minimiseWorkout"].tap()
        let resume = app.buttons["resumeWorkout"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertEqual(resume.value as? String, "Push Day")
        app.buttons["tab-history"].tap()
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tab-history"].isHittable)
        XCTAssertFalse(app.buttons["finishWorkout"].exists)

        resume.tap()
        XCTAssertTrue(app.buttons["finishWorkout"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["complete-0-0"].value as? String, "done")
        XCTAssertEqual(app.buttons["complete-0-1"].value as? String, "not done")
        XCTAssertEqual(app.textFields["weight-0-1"].value as? String, "70")
        XCTAssertTrue(app.otherElements["restTimer"].exists || app.staticTexts["restRemaining"].exists)
        XCTAssertFalse(resume.exists)
    }

    /// The coach changes the plan once the first set is ticked (`-eddy-ui-plan-revision`, no clock involved): push-ups
    /// go, a curl comes in and the bench press gets a fourth set. The bench press, with a set ticked, stays as it was: three sets, the tick
    /// kept, no marker. The curl is marked "Coach changed" under a banner.
    func testCoachChangeMidWorkoutShowsTheBannerAndMarker() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data", "-eddy-ui-plan-revision"]
        app.launch()
        let start = app.buttons["planStart"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let tick = app.buttons["complete-0-0"]
        XCTAssertTrue(tick.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["exerciseName-0"].label, "Barbell Bench Press - Medium Grip")
        XCTAssertEqual(app.buttons["exerciseName-1"].label, "Pushups")
        tick.tap()

        let banner = app.otherElements["coachChangedBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 15))
        XCTAssertTrue(banner.descendants(matching: .any)
            .matching(NSPredicate(format: "label ==[c] %@", "Your coach updated this session")).firstMatch.exists)
        // The touched bench stays as the athlete had it: its tick, three sets (not the coach's four), no marker.
        XCTAssertEqual(app.buttons["exerciseName-0"].label, "Barbell Bench Press - Medium Grip")
        XCTAssertEqual(app.buttons["complete-0-0"].value as? String, "done")
        XCTAssertTrue(app.buttons["complete-0-2"].exists)
        XCTAssertFalse(app.buttons["complete-0-3"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["coachChanged-0"].exists)
        // Push-ups are gone: the untouched band exercise moved up.
        XCTAssertEqual(app.buttons["exerciseName-1"].label, "Band Shoulder Dislocate")
        // The curl card is below the fold of the lazy list: scroll to it.
        let marker = app.descendants(matching: .any)["coachChanged-2"]
        for _ in 0..<4 where !marker.exists { app.swipeUp() }
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["exerciseName-2"].label, "Dumbbell Bicep Curl")

        app.buttons["dismissCoachChanged"].tap()
        XCTAssertTrue(waitUntilGone(banner))
        XCTAssertTrue(marker.exists)   // the marker stays after the banner is dismissed
    }

    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }
}
