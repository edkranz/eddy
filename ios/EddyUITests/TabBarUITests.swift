import XCTest

/// Grey Ledger's flat tab bar (spec §7.9): re-tapping the selected tab pops it to its root, or scrolls it to the top
/// when it is already there, and keeps the tab's own state (Train's segment, History's month).
@MainActor
final class TabBarUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testReselectPopsToRootAndKeepsTheTabsState() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["tab-today"].isSelected)

        // History: page back a month, push a screen, then re-tap History: back at the root, still on that month.
        app.buttons["tab-history"].tap()
        let month = app.staticTexts["calendarMonth"]
        XCTAssertTrue(month.waitForExistence(timeout: 10))
        app.buttons["previousMonth"].tap()
        let shownMonth = month.label
        app.buttons["Runs & activities"].tap()
        XCTAssertTrue(app.navigationBars["Runs & activities"].waitForExistence(timeout: 5))
        app.buttons["tab-history"].tap()
        XCTAssertTrue(month.waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Runs & activities"].exists)
        XCTAssertEqual(month.label, shownMonth)

        // Train: pick the GTG chip, leave the tab and come back, then re-tap Train: the chip stays picked.
        app.buttons["tab-train"].tap()
        let gtg = app.buttons["GTG"]
        XCTAssertTrue(gtg.waitForExistence(timeout: 5))
        gtg.tap()
        XCTAssertTrue(gtg.isSelected)
        app.buttons["tab-today"].tap()
        app.buttons["tab-train"].tap()
        XCTAssertTrue(gtg.waitForExistence(timeout: 5))
        XCTAssertTrue(gtg.isSelected)
        app.buttons["tab-train"].tap()
        XCTAssertTrue(gtg.isSelected)
    }

    /// Scrolled all the way down, a tab's last row ends above the tab bar: visible and tappable, not under the bar.
    func testTrainScrollsItsLastRowAboveTheTabBar() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-train"].waitForExistence(timeout: 10))
        app.buttons["tab-train"].tap()
        // Mobility: a list longer than the screen, each template ending in its Start key.
        let mobility = app.buttons["Mobility"].firstMatch
        XCTAssertTrue(mobility.waitForExistence(timeout: 10))
        mobility.tap()
        XCTAssertTrue(app.buttons["Start"].firstMatch.waitForExistence(timeout: 10))
        for _ in 0..<8 { app.swipeUp() }
        Thread.sleep(forTimeInterval: 1)   // the scroll settles
        // The last row on screen is the list's last template: its Start key and the whole row end above the bar.
        let startKey = NSPredicate(format: "elementType == %lu AND label == 'Start'", XCUIElement.ElementType.button.rawValue)
        let row = app.cells.containing(startKey).allElementsBoundByIndex
            .last { $0.exists && !$0.frame.isEmpty }
        guard let row else { return XCTFail("No template row on screen") }
        let start = row.buttons["Start"].firstMatch
        XCTAssertTrue(start.isHittable)
        // The tab keys sit 2 pt under the bar's top edge.
        let barTop = app.buttons["tab-train"].frame.minY - 2
        XCTAssertLessThanOrEqual(start.frame.maxY, barTop, "The last row's key is under the tab bar")
        XCTAssertLessThanOrEqual(row.frame.maxY, barTop + 0.5, "The last row is under the tab bar")
    }

    func testReselectAtTheRootScrollsToTheTop() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        // The first card under the title (the title itself stays on screen, collapsed into the bar).
        let top = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'ready'")).firstMatch
        XCTAssertTrue(top.waitForExistence(timeout: 10))
        XCTAssertTrue(top.isHittable)
        for _ in 0..<4 { app.swipeUp() }
        XCTAssertFalse(top.isHittable)
        app.buttons["tab-today"].tap()
        let back = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: top)
        wait(for: [back], timeout: 5)
    }

    // MARK: Sticky titles (spec §8, #20 - Sticky titles)

    func testTitlesCollapseIntoAnOpaqueBarInBook() { assertStickyTitles(theme: "book") }
    func testTitlesCollapseIntoAnOpaqueBarInLight() { assertStickyTitles(theme: "light") }
    func testTitlesCollapseIntoAnOpaqueBarInDark() { assertStickyTitles(theme: "dark") }

    /// On every tab: at rest the large title shows; scrolled part way, it collapses into the bar, and the bar outside its
    /// keys and title is the colour it had at rest (nothing scrolls behind it).
    private func assertStickyTitles(theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data", "-eddy-appearance", theme]
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        for (tab, title) in [("today", "Today"), ("train", "Train"), ("body", "Body"), ("history", "History"), ("fuel", "Fuel")] {
            app.buttons["tab-\(tab)"].tap()
            if tab == "train" { app.buttons["Mobility"].firstMatch.tap() }
            if tab == "train" || tab == "body" {
                // These two pin their big title above the chips (#61); the bar's own title is blank and nothing collapses.
                let pinned = app.staticTexts.matching(NSPredicate(format: "label == %@", title)).firstMatch
                XCTAssertTrue(pinned.waitForExistence(timeout: 5), "\(title)/\(theme): no pinned title")
                let before = pinned.frame
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
                Thread.sleep(forTimeInterval: 1)
                XCTAssertTrue(pinned.isHittable, "\(title)/\(theme): the pinned title scrolled away")
                XCTAssertEqual(pinned.frame.minY, before.minY, accuracy: 1, "\(title)/\(theme): the pinned title moved")
                app.swipeDown()
                continue
            }
            let bar = app.navigationBars[title]
            XCTAssertTrue(bar.waitForExistence(timeout: 5), "\(title)/\(theme): no navigation bar")
            let rest = bar.frame
            let width = app.windows.firstMatch.frame.width
            let atRest = BarPixels(XCUIScreen.main.screenshot(), pointWidth: width)
            let ref = atRest.rgba(at: CGPoint(x: rest.minX + 2, y: rest.minY + 2))
            // At rest the large title is drawn, not covered by the bar's paper.
            let largeTitle = bar.staticTexts[title].frame
            let inked = BarPixels.samples(in: largeTitle, excluding: [], step: 1).contains { p in
                let d = atRest.rgba(at: p) - ref
                return [d.x, d.y, d.z].map(Swift.abs).max() ?? 0 > 0.3
            }
            XCTAssertTrue(inked, "\(title)/\(theme): the large title is hidden at rest")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
            Thread.sleep(forTimeInterval: 1)
            XCTAssertLessThan(bar.frame.height, rest.height - 20, "\(title)/\(theme): the large title did not collapse")
            XCTAssertTrue(bar.staticTexts[title].isHittable, "\(title)/\(theme): the title left the bar")
            let keys = bar.buttons.allElementsBoundByIndex.map { $0.frame.insetBy(dx: -6, dy: -6) }   // key + print shadow
            let texts = bar.staticTexts.allElementsBoundByIndex.map { $0.frame.insetBy(dx: -4, dy: -4) }
            let pixels = BarPixels(XCUIScreen.main.screenshot(), pointWidth: width)
            for p in BarPixels.samples(in: bar.frame.insetBy(dx: 0, dy: 1), excluding: keys + texts, step: 4) {
                let d = pixels.rgba(at: p) - ref
                let worst = [d.x, d.y, d.z].map(Swift.abs).max() ?? 0
                XCTAssertLessThanOrEqual(worst, 0.03, "\(title)/\(theme): content shows in the bar at \(p)")
            }
            app.swipeDown()
        }
    }
}
