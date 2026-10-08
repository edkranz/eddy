import XCTest

/// Body → Recovery map gestures: pinch zooms the map (not the page), drags pan it while zoomed,
/// double-tap resets, and at 1× a swipe on the map scrolls the page.
@MainActor
final class BodyMapUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func drag(_ element: XCUIElement, from: CGVector, to: CGVector) {
        element.coordinate(withNormalizedOffset: from)
            .press(forDuration: 0.05, thenDragTo: element.coordinate(withNormalizedOffset: to),
                   withVelocity: .default, thenHoldForDuration: 0.1)
    }

    private func waitForValue(_ element: XCUIElement, _ predicate: String, timeout: TimeInterval = 3) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// The Ready, Recovering and Fatigued tiles filter the map and the table: a tap selects one, a second clears it.
    func testRecoveryBandTilesToggleTheFilter() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-body"].waitForExistence(timeout: 10))
        app.buttons["tab-body"].tap()
        let fatigued = app.buttons["countFatigued"]
        XCTAssertTrue(fatigued.waitForExistence(timeout: 5))
        XCTAssertFalse(fatigued.isSelected)
        XCTAssertFalse(app.buttons["recoveryShowAll"].exists)

        fatigued.tap()
        XCTAssertTrue(fatigued.isSelected)
        XCTAssertTrue(app.buttons["recoveryShowAll"].waitForExistence(timeout: 3))
        app.buttons["countReady"].tap()
        XCTAssertTrue(app.buttons["countReady"].isSelected)
        XCTAssertFalse(fatigued.isSelected)
        app.buttons["countReady"].tap()
        XCTAssertFalse(app.buttons["countReady"].isSelected)
        XCTAssertFalse(app.buttons["recoveryShowAll"].exists)
    }

    /// Today's Ready and Not ready tiles open Recovery filtered to those muscles.
    func testTodayReadinessTilesOpenTheFilteredList() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        let notReady = app.buttons["summaryNotReady"]
        XCTAssertTrue(notReady.waitForExistence(timeout: 10))
        notReady.tap()
        XCTAssertTrue(app.buttons["countRecovering"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["countRecovering"].isSelected)
        XCTAssertTrue(app.buttons["countFatigued"].isSelected)
        XCTAssertFalse(app.buttons["countReady"].isSelected)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["summaryReady"].waitForExistence(timeout: 5))
        app.buttons["summaryReady"].tap()
        XCTAssertTrue(app.buttons["countReady"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["countReady"].isSelected)
    }

    func testPinchPanAndResetStayInsideTheMap() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-body"].waitForExistence(timeout: 10))
        app.buttons["tab-body"].tap()
        let map = app.descendants(matching: .any)["bodyMap"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        XCTAssertEqual(map.value as? String, "Zoom 100%")
        let frame = map.frame

        // Pinch: the map zooms and the page stays put.
        map.pinch(withScale: 3, velocity: 2)
        XCTAssertTrue(waitForValue(map, "value != 'Zoom 100%'"), "pinch should zoom the map, got \(map.value ?? "nil")")
        XCTAssertEqual(map.frame, frame, "pinching must not scroll the page")

        // Pan while zoomed: moves the map's content, not the page, and keeps the zoom.
        let zoomed = map.value as? String
        drag(map, from: CGVector(dx: 0.2, dy: 0.3), to: CGVector(dx: 0.8, dy: 0.8))
        drag(map, from: CGVector(dx: 0.8, dy: 0.8), to: CGVector(dx: 0.2, dy: 0.2))
        XCTAssertEqual(map.frame, frame, "panning a zoomed map must not scroll the page")
        XCTAssertEqual(map.value as? String, zoomed)

        // Double-tap resets to 1×.
        map.doubleTap()
        XCTAssertTrue(waitForValue(map, "value == 'Zoom 100%'"))

        // A tap on a muscle still opens its sheet: the chest's anchor (275, 296) of the 1336 × 1274 layout.
        map.coordinate(withNormalizedOffset: CGVector(dx: 275.0 / 1336, dy: 296.0 / 1274)).tap()
        XCTAssertTrue(app.navigationBars["Chest"].waitForExistence(timeout: 5) || app.staticTexts["Chest"].exists)
        app.buttons["Done"].firstMatch.tap()

        // At 1× a vertical swipe on the map scrolls the page.
        XCTAssertTrue(map.waitForExistence(timeout: 3))
        drag(map, from: CGVector(dx: 0.5, dy: 0.8), to: CGVector(dx: 0.5, dy: 0.2))
        XCTAssertLessThan(map.frame.minY, frame.minY - 20, "at 1x the page should scroll under a swipe on the map")
    }
}
