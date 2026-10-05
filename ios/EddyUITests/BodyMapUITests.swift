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

    func testPinchPanAndResetStayInsideTheMap() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Body"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Body"].tap()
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
