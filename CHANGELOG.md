# Changelog

What changed in Eddy, newest first. Add a bullet under **Unreleased** with every user-visible change. The TestFlight
release script (`ios/scripts/release-testflight.sh`) turns it into the next version, and the app shows it once after
an update (and under Settings › About › What's new). Sections: Added, Changed, Fixed.

## [Unreleased]

## [1.11.0] - 2026-12-26

### Changed
- Exercise demo videos now stay loaded for a few minutes after you close them, so reopening one during a workout shows it straight away instead of waiting for it to load.

## [1.10.2] - 2026-12-24

### Fixed
- After your iPhone ran out of storage or offloaded Eddy, the app could say "Synced" with your history, routines and exercise names missing. Eddy now notices and downloads everything again by itself. The first launch after this update does that once.

## [1.10.1] - 2026-12-23

### Fixed
- Reinstalling Eddy: your settings and coach notes are no longer replaced with defaults before your data has downloaded, and the download now comes in smaller steps.

## [1.10.0] - 2026-12-22

### Added
- Body → Recovery now has a "Back in time" strip: pick a past night to see your body map and muscle recovery as they were then, and tap Now to come back. Eddy saves a snapshot every night.

## [1.9.1] - 2026-12-21

### Fixed
- GTG: while a prompt is held, the Live Activity and Dynamic Island now show a timer counting down to when the hold ends.

## [1.9.0] - 2026-12-16

### Added
- After you finish a workout, the summary now asks "How did it go?" so you can add a note about the session. It shows up in that workout's history.

## [1.8.2] - 2026-12-15

### Fixed
- GTG: when a prompt is due, the Live Activity now shows a timer counting up from when it came due instead of a bare "Due".
- GTG: a program you start for today on a day it doesn't normally run now shows on the Today screen with its countdown.

## [1.8.1] - 2026-12-14

### Fixed
- GTG program screen: buttons like Start for today, End for today and Pause now dim while you press them, so you can see the tap register.

## [1.8.0] - 2026-12-11

### Added
- GTG: hold the tick on Today to log a custom number of reps for a set, or to take back the last set you logged.

## [1.7.0] - 2026-12-09

### Changed
- Reorder exercises: a superset now shows as one block and moves as a pair when you drag it.

### Fixed
- The three-finger swipe to report a bug now works on every screen, including over sheets and the workout.

## [1.6.1] - 2026-12-08

### Fixed
- Train and Body: the big title now stays pinned above the tabs like the buttons around it, instead of scrolling up through them.

## [1.6.0] - 2026-12-08

### Added
- GTG: start a program for today even when it isn't scheduled (say pull-ups on a Tuesday), or end it early on a day it is, from the program's screen. It only affects today.

## [1.5.0] - 2026-12-08

### Added
- Timed exercises with a load, like a suitcase carry for time, now have an optional weight field next to the seconds.

### Changed
- Dumbbell Bulgarian split squat is now logged left and right, like the other one-sided exercises.

## [1.4.0] - 2026-12-08

### Changed
- Reporting a bug is now a three-finger swipe instead of a double shake. Turn it on under Settings › About › Three-finger swipe to report a bug.

## [1.3.2] - 2026-12-05

### Fixed
- Reordering exercises: dragging one exercise of a superset moves the whole superset together, and dropping inside another superset places it beside it, so pairs stay in order.

## [1.3.1] - 2026-12-05

### Fixed
- Live workout: the rest timer now keeps running after a superset when your coach adds another exercise to it mid-workout.

## [1.3.0] - 2026-12-03

### Added
- Coach: when an injury or limitation hasn't been updated for a week, Settings › Agent › Coach asks how it's going (still bad, getting better, healed), so your agent doesn't have to keep asking or remembering it.

### Changed
- Shake to report a bug is easier to trigger: the second shake can come up to six seconds after the first.
- Your agent now logs injuries as limitations instead of carrying them in its notes, and leaves the follow-up questions to the app.

## [1.2.0] - 2026-12-03

### Added
- Live workout: tap "Deload suggested" to see what a deload is and why it was suggested.
- Live workout: every exercise shows its rep range, including the range you set on the exercise itself.
- Live workout: tap the "Your coach updated this session" banner to jump to the changed exercise.

## [1.1.0] - 2026-12-02

### Added
- GTG: a program held before a planned session has an Ignore hold today button on Today, so its prompts carry on for the day.
- What's new: after an update Eddy shows what changed in that version, and Settings › About › What's new keeps the history.
- Versions follow this changelog: each TestFlight release rolls the unreleased changes into the next version number.

## [1.0.0] - 2026-11-04

### Added
- First TestFlight release: workouts, plans, recovery, skills and protein tracking with the Claude coach.
