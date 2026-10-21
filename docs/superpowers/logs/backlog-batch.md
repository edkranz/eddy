# Backlog batch — run log

## B1: sticky titles re-check (#20 - Sticky titles: verify on an iOS 27 device)

Run on 2026-10-21, iPhone 17 Pro simulator, iOS 26.2, branch `claude/backlog-ios-track` at b25d0f1.

- `ios/scripts/test.sh EddyUITests/TabBarUITests`: 6/6 passed, including `testTitlesCollapseIntoAnOpaqueBarInBook`, `…InLight` and `…InDark`.
- `EddyUITests/ScreenshotTour/testStickyTitles` with `EDDY_SCREENSHOT_DIR` set: passed. It captured rest and scrolled shots for Today, Train, Body, History and Fuel in the book theme. In each scrolled shot the title has collapsed into an opaque bar above the content, as in the last batch.

No code change. #20 stays open until it is checked on an iOS 27 device.
