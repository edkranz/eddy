# Changelog

What changed in Eddy, newest first. Add a bullet under **Unreleased** with every user-visible change. The TestFlight
release script (`ios/scripts/release-testflight.sh`) turns it into the next version, and the app shows it once after
an update (and under Settings › About › What's new). Sections: Added, Changed, Fixed.

## [Unreleased]

### Added
- Timed exercises with a load, like a suitcase carry for time, now have an optional weight field next to the seconds.

### Changed
- Dumbbell Bulgarian split squat is now logged left and right, like the other one-sided exercises.

## [1.1.0] - 2026-12-02

### Added
- GTG: a program held before a planned session has an Ignore hold today button on Today, so its prompts carry on for the day.
- What's new: after an update Eddy shows what changed in that version, and Settings › About › What's new keeps the history.
- Versions follow this changelog: each TestFlight release rolls the unreleased changes into the next version number.

## [1.0.0] - 2026-11-04

### Added
- First TestFlight release: workouts, plans, recovery, skills and protein tracking with the Claude coach.
