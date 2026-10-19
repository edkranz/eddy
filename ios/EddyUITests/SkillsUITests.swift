import XCTest

/// Spec §13 K1: a step of a skill's ladder opens its exercise; making it the current step moves to the row's swipe.
@MainActor
final class SkillsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTappingALadderStepOpensItsExercise() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]   // demo data adds a handstand goal
        app.launch()
        app.buttons["tab-train"].tap()
        app.buttons["Skills"].firstMatch.tap()
        let goal = app.descendants(matching: .any)["skill-goal-handstand"].firstMatch
        XCTAssertTrue(goal.waitForExistence(timeout: 10))
        goal.tap()
        let step = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'skill-step-'")).firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        step.tap()
        XCTAssertTrue(app.staticTexts["Muscles"].waitForExistence(timeout: 5), "the exercise page opened")
    }
}
