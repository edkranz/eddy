import XCTest

/// Paging the History calendar used to crash ("UpdateCoalescingCollectionView … stuck in a recursive layout loop")
/// when the month grid changed height inside the list.
@MainActor
final class HistoryCalendarUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testPagingTwelveMonthsEachWayKeepsTheCalendarStable() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        app.tabBars.buttons["History"].tap()

        let title = app.staticTexts["calendarMonth"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let start = title.label
        let grid = app.otherElements["calendarGrid"]
        XCTAssertTrue(grid.exists)
        var heights: Set<Int> = [Int(grid.frame.height.rounded())]

        for _ in 0..<12 { app.buttons["previousMonth"].tap() }
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertNotEqual(title.label, start)
        for _ in 0..<24 {
            app.buttons["nextMonth"].tap()
            heights.insert(Int(grid.frame.height.rounded()))
        }
        XCTAssertEqual(app.state, .runningForeground)
        for _ in 0..<12 { app.buttons["previousMonth"].tap() }
        XCTAssertEqual(title.label, start)
        XCTAssertEqual(heights.count, 1, "The grid should be the same height every month: \(heights)")
    }
}
