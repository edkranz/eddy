import XCTest

/// Walks every tab and main sub-screen with demo data and saves a PNG of each.
/// Skipped unless the runner gets `EDDY_SCREENSHOT_DIR` (pass `TEST_RUNNER_EDDY_SCREENSHOT_DIR=… xcodebuild test`).
/// Optional: `EDDY_SCREENSHOT_THEME` = book | light | dark | system (Settings → Appearance, default book; file suffix),
/// `EDDY_SCREENSHOT_APPEARANCE` = light | dark (the simulator's look, named in the file for `system`),
/// `EDDY_SCREENSHOT_TEXT_SIZE` = a UICTContentSizeCategory name.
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
        // Grey Ledger themes: Book, Light and Dark are forced by the app; System follows the simulator's appearance
        // (`xcrun simctl ui booted appearance dark`), which then only names the files.
        let theme = env["EDDY_SCREENSHOT_THEME"] ?? "book"
        let appearance = env["EDDY_SCREENSHOT_APPEARANCE"] ?? "light"
        suffix = "-" + theme + (theme == "system" ? "-" + appearance : "")
        app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data", "-eddy-appearance", theme]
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
        app.buttons["tab-\(name.lowercased())"].tap()
    }

    /// #20 - Sticky titles: each tab at rest and scrolled part way, to check by eye that nothing shows behind the bar.
    func testStickyTitles() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        for name in ["today", "train", "body", "history", "fuel"] {
            tab(name)
            if name == "train" { app.buttons["Mobility"].firstMatch.tap() }
            snap("sticky-\(name)-rest")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
            snap("sticky-\(name)-scrolled")
            app.swipeDown()
        }
    }

    func testTour() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))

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
        open(app.buttons["Skills"].firstMatch)
        snap("train-skills")
        open(app.buttons["Mobility"].firstMatch)
        snap("mobility")
        open(app.buttons["GTG"].firstMatch)
        snap("train-gtg")
        open(app.buttons["Library"].firstMatch)
        snap("exercise-library")
        open(app.buttons["Routines"].firstMatch)
        open(app.buttons["routine-Push Day"].firstMatch)
        snap("routine")
        back()

        // Body
        tab("Body")
        snap("body-recovery")
        open(app.buttons["Measurements"].firstMatch)
        snap("body-measurements")
        open(app.buttons["Photos"].firstMatch)
        snap("body-photos")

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
        XCTAssertTrue(app.buttons["exerciseName-0"].waitForExistence(timeout: 10))
        snap("live-workout")
    }

    /// v1.1: exercise demos (GIF and YouTube), duplicate activities, the activity intensity picker and the dumbbell step.
    func testV11Screens() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))

        tab("Train")
        open(app.buttons["Library"].firstMatch)
        for (name, file) in [("Dumbbell Bicep Curl", "exercise-gif"), ("Band Shoulder Dislocate", "exercise-youtube")] {
            let search = app.searchFields.firstMatch
            open(search)
            let clear = search.buttons["Clear text"]
            if clear.exists { clear.tap() }
            search.typeText(name)
            if open(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch) {
                Thread.sleep(forTimeInterval: file == "exercise-youtube" ? 6 : 3)
                snap(file)
                back()
            }
        }
        tab("Train")   // a second tap pops to the Train root
        tab("Train")
        open(app.buttons["Mobility"].firstMatch)
        // A bundled routine starts as a live workout; its holds use the hold timer.
        if open(app.buttons["Start"].firstMatch) {
            snap("mobility-workout")
            if open(app.buttons["hold-0-0"].firstMatch) {
                open(app.buttons["startHoldNow"].firstMatch)   // past the countdown
                Thread.sleep(forTimeInterval: 2)
                snap("hold-timer")
            }
            open(app.buttons["workoutMenu"].firstMatch)
            open(app.buttons["discardWorkout"].firstMatch)
            open(app.buttons["confirmDiscard"].firstMatch)
        }

        tab("History")
        open(app.buttons["Runs & activities"].firstMatch)
        let toggle = app.switches["showDuplicates"].firstMatch
        if toggle.waitForExistence(timeout: 3) {
            toggle.switches.firstMatch.tap()
        } else {
            XCTFail("Missing duplicates toggle")
        }
        snap("history-duplicates")
        if open(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Run' AND NOT label CONTAINS 'Duplicate'")).firstMatch) {
            snap("activity-detail")
            back()
        }
        back()

        tab("Today")
        open(app.buttons["openSettings"].firstMatch)
        for _ in 0..<3 where !app.otherElements["dumbbellStep"].firstMatch.isHittable && !app.steppers["dumbbellStep"].firstMatch.isHittable {
            app.swipeUp()
        }
        snap("settings-dumbbell")
    }

    /// Train → GTG: the program list, a row's long-press menu and the editor from "+".
    func testGTGScreens() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        tab("Train")
        snap("train-picker")
        open(app.buttons["GTG"].firstMatch)
        snap("train-gtg")
        if open(app.buttons["gtgAdd"].firstMatch) {
            snap("train-gtg-new")
            open(app.buttons["Cancel"].firstMatch)
        }
        let row = app.buttons["gtg-program-Pullups"].firstMatch
        if row.waitForExistence(timeout: 5) {
            row.press(forDuration: 1.2)
            snap("train-gtg-menu")
        } else {
            XCTFail("Missing GTG program")
        }
    }

    /// Cards and List card groups side by side: Today's cards, Settings, the GTG program list and History.
    func testCardScreens() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        snap("cards-today")
        app.swipeUp()
        snap("cards-today-bottom")
        app.swipeDown()
        open(app.buttons["openSettings"].firstMatch)
        snap("cards-settings")
        app.swipeUp()
        snap("cards-settings-bottom")
        open(app.buttons["Done"].firstMatch)
        tab("Train")
        for _ in 0..<6 { app.swipeUp() }
        snap("cards-train-bottom")
        open(app.buttons["Mobility"].firstMatch)
        for _ in 0..<8 { app.swipeUp() }
        snap("cards-train-mobility-bottom")
        open(app.buttons["GTG"].firstMatch)
        snap("cards-gtg")
        tab("History")
        snap("cards-history")
        app.swipeUp()
        snap("cards-history-bottom")
    }

    /// The consistency pass: every tab's top bar (Settings on each), the GTG pause note, Fuel's edit sheet and week
    /// chart, the History calendar and a few editor sheets' Cancel / Save keys.
    func testConsistencyScreens() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        snap("bar-today")

        tab("Train")
        snap("bar-train")
        open(app.buttons["GTG"].firstMatch)
        snap("bar-train-gtg")
        if open(app.buttons["gtg-program-Pullups"].firstMatch) {
            snap("gtg-detail")
            back()
        }
        if open(app.buttons["gtgAdd"].firstMatch) {
            snap("sheet-gtg-new")
            open(app.buttons["Cancel"].firstMatch)
        }

        tab("Body")
        snap("bar-body")
        open(app.buttons["Measurements"].firstMatch)
        snap("bar-body-measurements")
        if open(app.buttons["Add measurement"].firstMatch) {
            snap("sheet-add-measurement")
            open(app.buttons["Cancel"].firstMatch)
        }
        open(app.buttons["Recovery"].firstMatch)

        tab("History")
        snap("bar-history")

        tab("Fuel")
        snap("bar-fuel")
        if open(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Protein shake'")).firstMatch) {
            snap("sheet-fuel-edit-entry")
            open(app.buttons["Cancel"].firstMatch)
        }
        if open(app.buttons["fuel-quick-add"].firstMatch) {
            snap("sheet-fuel-quick-add")
            open(app.buttons["Cancel"].firstMatch)
        }
        for _ in 0..<3 { app.swipeUp() }
        snap("fuel-week-chart")
        // The same Settings from every tab's key.
        if open(app.buttons["openSettings"].firstMatch) {
            snap("sheet-settings")
            open(app.buttons["Done"].firstMatch)
        }
    }

    /// Today's GTG card once the day's target is in: "Done for today", no countdown to tomorrow.
    func testGTGDoneToday() {
        app.launchArguments.append("-eddy-demo-gtg-done")
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["gtgTodayHeader"].firstMatch.waitForExistence(timeout: 10))
        snap("today-gtg-done")
    }

    /// UX overhaul: Today's plan, exercise cards and pages, the live workout, supersets, swap, Train → Skills.
    func testUXScreens() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))

        // Today's plan
        app.swipeUp()
        snap("today-plan")
        // The plan card lists its exercises; Claude's reasons are on the plan's page.
        if open(app.buttons["planDetail"].firstMatch) {
            snap("today-plan-detail")
            back()
        }
        if open(app.buttons["planExercise-barbell-bench-press-medium-grip"].firstMatch) {
            Thread.sleep(forTimeInterval: 2)
            snap("exercise-page")
            back()
        }
        app.swipeUp()
        if open(app.buttons["planExercise-band-shoulder-dislocate"].firstMatch) {
            Thread.sleep(forTimeInterval: 8)   // the YouTube demo autoplays muted
            snap("exercise-page-youtube")
            back()
        }

        // Train → Skills: long press and swipe to delete a goal
        tab("Train")
        open(app.buttons["Skills"].firstMatch)
        snap("train-skills")
        let goal = app.buttons["skill-goal-handstand"].firstMatch
        if goal.waitForExistence(timeout: 5) {
            goal.press(forDuration: 1.2)
            snap("skill-delete-menu")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            goal.swipeLeft()
            snap("skill-delete-swipe")
            open(app.buttons["Delete"].firstMatch)
            snap("skill-deleted")
        } else {
            XCTFail("Missing skill goal")
        }
        open(app.buttons["Routines"].firstMatch)

        // Live workout from a routine with a superset
        open(app.buttons["routine-Upper A"].firstMatch)
        open(app.buttons["startRoutine"].firstMatch)
        XCTAssertTrue(app.buttons["exerciseName-0"].waitForExistence(timeout: 10))
        snap("live-workout-cards")
        if open(app.buttons["exerciseName-1"].firstMatch) {
            Thread.sleep(forTimeInterval: 3)
            snap("live-exercise-page")
            open(app.buttons["Done"].firstMatch)
        }
        app.swipeUp()
        snap("live-workout-superset")
        app.swipeDown()
        if open(app.buttons["exerciseMenu-0"].firstMatch), open(app.buttons["Add to superset…"].firstMatch) {
            open(app.buttons["supersetPick-Pushups"].firstMatch)
            snap("superset-picker")
            open(app.buttons["Cancel"].firstMatch)
        }
        // Swap sheet: search first, suggestions, then the library
        if open(app.buttons["exerciseMenu-1"].firstMatch), open(app.buttons["Swap exercise"].firstMatch) {
            Thread.sleep(forTimeInterval: 1)
            snap("swap-sheet")
            open(app.buttons["Cancel"].firstMatch)
        }
        // Rest timer
        if open(app.buttons["complete-0-0"].firstMatch) {
            snap("rest-timer")
        }
        // Discard sits in the workout's ··· menu, behind a confirmation
        if open(app.buttons["workoutMenu"].firstMatch) {
            snap("workout-menu")
            if open(app.buttons["Discard workout"].firstMatch) {
                snap("discard-confirm")
            }
        }
    }

    /// The live workout while resting, with the keyboard up over the rest panel, and minimised to the resume bar.
    func testLiveWorkoutScreens() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        tab("Train")
        open(app.buttons["routine-Push Day"].firstMatch)
        open(app.buttons["startRoutine"].firstMatch)
        XCTAssertTrue(app.buttons["exerciseName-0"].waitForExistence(timeout: 10))
        if open(app.buttons["complete-0-0"].firstMatch) {
            snap("live-resting")
        }
        if open(app.textFields["reps-0-1"].firstMatch) {
            snap("live-keyboard")
            app.swipeDown()
        }
        // A heavier set than any before: the PR toast over the top of the list, the rest card below.
        if open(app.textFields["weight-0-1"].firstMatch) {
            app.textFields["weight-0-1"].typeText("200")
            if open(app.buttons["complete-0-1"].firstMatch), app.buttons["prToast"].waitForExistence(timeout: 3) {
                let data = XCUIScreen.main.screenshot().pngRepresentation   // the toast goes after 2.5 s
                try? data.write(to: directory.appending(path: "live-pr-toast\(suffix).png"))
            }
        }
        // Minimised: the resume bar above the tab bar, on another tab.
        if app.buttons["minimiseWorkout"].waitForExistence(timeout: 3) {
            app.buttons["minimiseWorkout"].tap()
            tab("History")
            snap("live-minimised")
        }
    }

    /// The body map: both views, pinch-zoomed with labels, panned, a tapped muscle's sheet and the Today card.
    func testBodyMap() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        snap("bodymap-today")

        tab("Body")
        let map = app.descendants(matching: .any)["bodyMap"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        snap("bodymap-recovery")

        // XCUITest pinches about the map's centre (between the figures); then drag a torso into view.
        map.pinch(withScale: 1.6, velocity: 1)
        drag(map, from: CGVector(dx: 0.15, dy: 0.25), to: CGVector(dx: 0.8, dy: 0.6))
        snap("bodymap-zoomed-front")
        drag(map, from: CGVector(dx: 0.9, dy: 0.5), to: CGVector(dx: 0.05, dy: 0.5))
        drag(map, from: CGVector(dx: 0.9, dy: 0.5), to: CGVector(dx: 0.2, dy: 0.5))
        snap("bodymap-zoomed-back")

        map.doubleTap()
        Thread.sleep(forTimeInterval: 0.6)
        // The chest's label anchor in artwork units (275, 296) of the 1336 × 1274 two-figure layout.
        map.coordinate(withNormalizedOffset: CGVector(dx: 275.0 / 1336, dy: 296.0 / 1274)).tap()
        XCTAssertTrue(app.staticTexts["This week"].waitForExistence(timeout: 5) || app.otherElements["muscleWeeklyVolume"].exists)
        snap("bodymap-selection")
        open(app.buttons["Done"].firstMatch)
    }

    private func drag(_ element: XCUIElement, from: CGVector, to: CGVector) {
        element.coordinate(withNormalizedOffset: from)
            .press(forDuration: 0.05, thenDragTo: element.coordinate(withNormalizedOffset: to),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    /// Settings › Agent › Connect an agent, fed the GET /v1/agent-setup fixture: the top, Claude Code's steps and a
    /// key made in place.
    func testAgentSetup() throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "agent-setup", withExtension: "json"))
        app.launchEnvironment["EDDY_UI_AGENT_SETUP"] = try String(contentsOf: fixture, encoding: .utf8)
        app.launch()
        open(app.buttons["openSettings"].firstMatch)
        let connect = app.buttons["connectAgent"].firstMatch
        for _ in 0..<6 where !(connect.exists && connect.isHittable) { app.swipeUp() }
        open(connect)
        XCTAssertTrue(app.descendants(matching: .any)["agentMethod.oauth"].waitForExistence(timeout: 5))
        snap("agent-setup")

        let claudeCode = app.buttons["agentClient.claude-code"]
        scroll(claudeCode, toY: 0.22)
        claudeCode.tap()
        scroll(claudeCode, toY: 0.22)
        snap("agent-setup-client")

        let create = app.buttons["agentSetupCreateKey"]
        scroll(create, toY: 0.3)
        create.tap()
        XCTAssertTrue(app.staticTexts["snippet.apiKey"].waitForExistence(timeout: 5))
        scroll(app.staticTexts["snippet.apiKey"], toY: 0.35)
        snap("agent-setup-key")
    }

    /// Drags the list until `element` sits at about `toY` of the screen height (scrolling down while it isn't there).
    private func scroll(_ element: XCUIElement, toY target: CGFloat) {
        let height = app.windows.firstMatch.frame.height
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        for _ in 0..<20 {
            let offset = element.exists ? element.frame.minY - height * target : 300
            guard abs(offset) > 40 else { return }
            let dy = max(-300, min(300, -offset))
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: dy)),
                         withVelocity: .slow, thenHoldForDuration: 0.2)
        }
    }

    func testHealthOnboarding() {
        app.launchArguments.append("-eddy-ui-health")
        app.launch()
        XCTAssertTrue(app.buttons["onboardingConnectHealth"].waitForExistence(timeout: 10))
        snap("health-onboarding")
    }
}
