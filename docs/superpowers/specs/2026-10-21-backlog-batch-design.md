# Backlog batch: design

Date: 2026-10-21 · Status: approved to build (Ed skipped the questions: "make sensible calls, write them in the design")
· Owner: Ed

## 1. Why

There are 18 open issues on `edkranz/eddy`. Ed wants all of them designed and built in one go and shipped as **one PR**,
like the 2026-10-19 batch.

Twelve of them (#28-#41) were filed by the coach itself and share one cause: facts the app should hold live in
free-text `coach_notes`, and some of those notes switch the app's safety checks off ("ignore equipment_missing for
back extensions"). Ed's rule for this batch, in his words:

> coach notes is super useful but should only be used for areas where we have no structured data or back pressure. we
> don't want to rely on an LLM's reasoning for things where determinism is preferred and supported

So the **principle** of this batch: anything the app can store as a field and check with a rule goes into structured
data with a deterministic check (a warning, a validation error, a due flag). `coach_notes` keeps only judgement that has
no field and no check. The coach skill, the server's planning instructions and the scheduled routine prompt are
rewritten to match, and the server pushes back when notes grow or duplicate structured data.

| Item | Issue | Ask |
|---|---|---|
| A | #26 - GTG card gap | The GTG Today card shows a half-screen gap and an off-centre header |
| B | #20 - Sticky titles | Large titles scroll behind the top-bar keys (fix merged; needs a device check) |
| C | #27 - Strava visibility | Choose Strava visibility per kind of upload |
| D | #16 - Max test reminders | Max-test reminders for lifts the athlete opts into, and a weekend reminder |
| E | #28, #29 - Equipment | `other` never warns; vocabulary gaps; no alternative equipment |
| F | #30 - Loaded holds | Weight on hold, hold_per_side and carry sets, and load-aware hold progression |
| G | #31, #38 - Progression rules | next_target uses the plan's rep range, real load steps, and per-exercise rules |
| H | #39 - Exercise preferences | Avoid and prefer flags that search and plan validation respect |
| I | #41 - Exclude from trends | Leave a logged exercise entry out of e1RM, next_target and progress |
| J | #32 - Compact history | get_workout_history fits a 14-28 day window |
| K | #33 - Edit a started plan | The coach can change untouched exercises in a started plan |
| L | #34, #37 - Weekly schedule | A weekly schedule with per-weekday times, used for recovery checks |
| M | #40 - Limitations and coach tasks | Structured limitations and dated coach tasks |
| N | #35, #36 - Coach instructions | Planning instructions, skill and routine prompt keep coach_notes lean |

Code references come from a read of `main` at `38a78be`. Paths are relative to the repo root.

## 2. Decisions (my calls, since Ed skipped the questions)

- **One per-exercise settings table** (`user_exercise_settings`, synced) holds everything the coach currently keeps per
  exercise in prose: rep range, load step, "ignore next_target", suppressed warning codes, avoid/prefer, and the max-test
  interval. A suppression or an ignore needs a `reason`, so nothing is switched off silently.
- **Safety warnings can't be suppressed.** Only `equipment_missing` (plan warning) and the deload reasons `e1rm_stall`,
  `rir_drift` and `no_deload_8w` can be. `under_recovered`, `over_weekly_max`, `interference`, `straight_arm_spacing`,
  `skill_step_jump`, `gtg_fatigue`, `run_leg_spacing`, `limitation` and `avoided_exercise` always fire.
- **Coach-only structure lives on the server**, not synced: the weekly schedule, limitations and coach tasks. The coach
  edits them over MCP; the app shows them read-only (Settings → Agent → Coach). They are covered by account export and
  delete.
- **`coach_notes` gets back pressure:**
  - a hard cap of 3,000 characters on write;
  - a lint that returns warnings for lines that look like structured data;
  - instructions that put structured data first.
- **"Other" is retired from the catalogue.** The catalogue's 123 `other` exercises are re-tagged with real equipment or
  bodyweight. `other` stays in the vocabulary for old custom exercises and profiles, and the validator checks it like
  any other item.
- **Strava "Only you" isn't settable through Strava's API,** so the choices are: show in the feed, hide from the home
  feed, or don't upload. The settings screen says that Strava's own privacy default decides who can see an activity.
- **#20 can't be checked on iOS 27 here.** This Mac has iOS 26.2, 18.4 and 17.5 simulators only. The fix is re-checked
  on 26.2, and the PR keeps #20 open for Ed's device check.
- **One branch, one PR.**

## 3. A: the GTG card gap (#26)

**What the screenshot shows.**
- The status bar reads 9:12 and the header says "Done for today · 3 of 5 planned". That was 21:12 (the status bar is
  12-hour), after the 09:00-17:00 window closed, so "done" was correct.
- The bug is the layout. `GTGTodayCard.header()` (`ios/Eddy/Features/GTG/GTGTodayCard.swift:124-149`) draws the status
  as a `.fixedSize()` `trailing:` view in `EddyListHeader` (`ios/Eddy/Core/Design/EddyComponents.swift:834-853`). Commit
  `58748ec` lengthened it to about 31 characters of tracked 11 pt label text, wider again at Dynamic Type XL (the
  report's device setting).
- The fixed-size trailing view squeezes the title "GREASE THE GROOVE" into a column about one character wide. The
  title's 17 characters then stack into 17 faint lines, so the row is about 290 pt tall and reads as empty. The status
  is pushed right by that column, which is why it looks indented.

**Fix.**
- `EddyListHeader` never lets the trailing view squeeze the title below the title's own one-line width. The title gets
  `.fixedSize()` / a higher layout priority. When the two don't fit on one line, the trailing view moves below the
  title (a `ViewThatFits` with an `HStack` then a `VStack`), left-aligned. Every `EddySection` with a trailing view
  benefits.
- The GTG status stays one string, but "· N of M planned" moves into the program row when there's only one program, so
  the header normally fits. *My call.*

**Tests.**
- A unit or snapshot test renders the card at Dynamic Type XL and XXXL with "Done for today · 3 of 5 planned" and
  asserts the header's height is under two label lines.
- A UI test at `-eddy-demo-data` with a large content size checks that the title and status are both hittable and
  that the Pushups row sits within 80 pt of the header.

## 4. B: sticky titles (#20)

- The fix (`edc6f1e`, `b11ee23`: an opaque paper bar when scrolled, clear at the scroll edge so large titles draw) is
  on `main`. Re-run `TabBarUITests` and the screenshot suite on iOS 26.2.
- There's no iOS 27 simulator on this Mac, so the PR says "Refs #20 - Sticky titles: verify on an iOS 27 device"
  and does not close it.

## 5. C: Strava visibility per kind (#27)

> **Adopted from main (2026-10-22).** Main deployed its own #27 before this batch merged: migration
> `0024_strava_visibility.sql` (already applied in production, so this batch's migrations moved to 0025-0030) and a
> fourth kind, `max_test`. This section describes the merged design: main's migration, kind names and max-test kind,
> with this batch's retry and never-hide-others logic.

- **Kinds.** Eddy uploads four kinds (`StravaKind`, `backend/src/strava/visibility.ts`):
  - strength workouts (`sport_type` WeightTraining)
  - mobility and stretching workouts (`Workout`, an all-stretch session)
  - max tests: a workout whose every working set (warm-ups aside) is a max test, as the GTG screen logs it
  - GTG days (`gtg-activity.ts`)
- **Setting.** `preferences.strava_visibility`: `{ strength, mobility, max_test, gtg }`, each `feed | hidden | off`,
  default `feed` (`visibilityFor`). An unknown value reads as `feed`.
  - `off` means the kind isn't uploaded: the row is skipped when it comes up (`<kind>_off`). A workout queued while all
    three workout kinds are off is recorded skipped at once (`visibility_off`). A GTG day is still queued, then skipped
    (`gtg_off`), so turning GTG back on never uploads an old day.
  - The existing global `strava_auto_upload` stays as the master switch.
- **Hidden.** Strava's create and upload calls can't set visibility. The row is sent with `hide_from_home` = 1 (written
  with `sent_at`), so a later run that learns the activity hides it from that stored decision. Once the activity id is
  known, the sender calls `PUT /activities/{id}` with `{ hide_from_home: true }`. `activity:write` already covers this.
  - Eddy hides only an activity it made: never Strava's duplicate of the file, and never a lookup match whose
    `external_id` is not Eddy's.
  - A transient failure (5xx, network) keeps the row pending with its `strava_activity_id`, and the next attempt only
    hides, with the outbox's counted retry and backoff. A 429 waits for Strava's window.
  - A 401, 403 or 404, a token the gateway no longer gives, running out of attempts, or `MAX_AGE_MS` ends the row
    done: `hidden` = `failed`, `last_error` says why. The workout is never re-uploaded and never marked failed.
  - `hidden` = `done` records a hide that went through.
- **App.** In Settings → Strava, under "Upload workouts automatically", there's one picker per kind: Workouts,
  Mobility and stretching, Max tests, Grease the groove, each Show in feed / Hide from home feed / Don't upload. They
  are disabled while auto-upload is off. A footer says "Who can see your activities follows your Strava privacy
  setting."
- **MCP.** `update_settings` already merges preferences. Its description lists `strava_visibility` and the four kinds.
- **Tests.**
  - Each kind and mode in the backend: the right calls are made, and `off` skips.
  - The hide's retry, 429, 401/403/404, exhaustion and age paths, and the duplicate and foreign-match cases.
  - An iOS settings round-trip.

## 6. D: max-test reminders for lifts (#16)

- **Opt-in.**
  - `user_exercise_settings.max_test_interval_days` (7-56, null = off).
  - GTG programs keep their own interval, as today.
  - The 56-day ceiling matches the engine's set window (`LOAD_WINDOW_MS`), so "no test in the window" always means due.
- **What counts as a test:** a set with `is_max_test = 1` for that exercise (any reps).
  - Plans mark one with a new optional `TemplateSet.max_test: true`, which iOS copies to `WorkoutSet.isMaxTest` when
    a plan or routine starts.
  - In the live workout, a set's menu gains **Max test** (a toggle).
- **Due rule.** The exercise is opted in and has no max-test set within the interval. Same shape as `gtgMaxTestDue`.
  It's computed in the engine and, for the app, on device from synced data.
- **get_training_state:** a new `max_tests[]` with `{ exercise_id, interval_days, last_tested_at, last: { weight_kg,
  reps, e1rm } | null, due }` for every opted-in exercise. GTG keeps `gtg[].max_test_due`.
- **App.**
  - The exercise page gets a "Max test reminder" row (Off / every N days).
  - When a lift is due, a "Max test due" row appears on Today, under the plan card. Tapping it opens the exercise page.
- **Weekend reminder.**
  - One notification on Saturday at 09:00 local, only when at least one max test (GTG or lift) is due.
  - It's skipped for an item that a plan dated that Saturday or Sunday already covers with a `max_test` set (or, for
    GTG, an item noted "Max test").
  - The setting is **Notifications → Max test reminders**, default **on**. It fires only for things the athlete opted
    into, and it's the fallback when the coach hasn't planned the test. *My call.*
- **Coach.** The skill and instructions schedule a `max_test: true` set into a weekend plan when `max_tests[].due`.
- **This closes #16.**

## 7. E: equipment (#28, #29)

- **Root cause of #28.** `ALWAYS_AVAILABLE` includes `'other'` (`backend/src/engine/validate-plan.ts:17`), so an
  exercise that needs `other` never warns. The test `plan-validate.test.ts:67` pins that behaviour.
  - Meanwhile `findSubstitutes` treats `other` as required, so the two disagree.
  - The default iOS Gym profile excludes `other` (`SettingsStore.swift:140`).
- **New vocabulary** (in `data/src/vocab.ts`, then the backend copy, iOS `EquipmentCatalog`, the MCP descriptions and
  the contracts doc):
  - `squat_rack` (squat or power rack)
  - `box` (box, step or sturdy platform)
  - `back_extension_bench` (45° or 90° hyperextension bench)
  - `ghd` (glute-ham developer)
  - `landmine`
  - `sled`
  - `trap_bar`
  - `suspension_trainer` (TRX-style straps)
- **Alternative equipment.**
  - A new catalogue column `exercises.equipment_alternatives` (JSON `string[][]`, default `[]`): other equipment sets
    the exercise can be done with. `[]` inside it means bodyweight.
  - An exercise is doable when its `equipment` set, or any alternative set, is fully in the profile.
  - It's curated in `data/curated/exercise-overrides.json` for the cases in #29 and the obvious ones:
    - calf raises: machine | dumbbell+box | box
    - inverted row: squat_rack+barbell | rings | suspension_trainer | pull_up_bar (low bar)
    - split squat variants with a box
    - landmine moves: landmine | barbell
  - The column syncs and goes into the iOS `Exercise` model.
  - Custom exercises can set it, through MCP `create/update_custom_exercise` and the iOS editor (a simple "Or with…"
    list; builder's choice of layout).
- **Re-tag `other`.** Every catalogue exercise using `other` gets real equipment, an alternative set, or `[]` when it
  needs none. Examples:
  - `hyperextensions-back-extensions` → `[back_extension_bench]`, alternative `[ghd]`
  - sled work → `[sled]`
  - box jumps → `[box]`
  - `trap-bar-deadlift` → `[trap_bar]`
  - suspended moves → `[suspension_trainer]`, with `rings` as an alternative
  - `weighted-pull-ups` → `[pull_up_bar]` + alternative `[pull_up_bar, dumbbell]`
  - stretches → `[]`

  The data build validates that no catalogue exercise uses `other`, and `ref_version`s bump through the content key.
- **Validator.**
  - `other` leaves `ALWAYS_AVAILABLE`. Only the bodyweight spellings remain.
  - `equipmentMissingRule` and `findSubstitutes` (backend and iOS `Substitutes.swift`) share one `isDoable(exercise,
    available)` that honours alternatives.
  - The warning message names what is missing and what would fix it: "Gym has no back_extension_bench (or ghd). Add it
    to the profile if the gym has one, or pick another exercise."
- **Search.** `search_exercises` gains `equipment_profile` (id or name): only exercises doable with that profile.
- **Existing profiles.** They don't contain the new items, so a newly tagged exercise warns until the profile is
  updated.
  - That's the intended back pressure. The coach asks the athlete once and updates the profile.
  - `squat_rack` is *not* added as a requirement to barbell squats or bench, because nearly every barbell setup has
    one. It's used where it's the defining kit (inverted rows under a bar, rack pulls). *My call.*
  - The iOS default Gym profile for new users includes the new items, except `other`.
- **Tests.**
  - The old `other` test flips: it now warns.
  - Alternatives: doable through an alternative set, missing when no set fits.
  - Substitutes and the validator agree.
  - The data validation rejects `other` in the catalogue.
  - The search filter by profile.
  - The vocabulary copies agree (`vocab.test.ts`, `EquipmentCatalogTests`).

## 8. F: loaded holds and carries (#30)

- **App.**
  - Hold, hold_per_side, duration and distance_duration set rows show an optional **kg** field when the exercise has
    equipment, the set's target has a weight, or the previous set had one. `WorkoutSet.weightKg` already exists.
  - Routines, plan prefill, previous performance and the Live Activity show the weight when it's present.
- **Plans.** `weight_kg` on a hold or carry set is prefilled. The TemplateDoc help and the `create_planned_workout` and
  `create_custom_exercise` descriptions say so explicitly. A loaded carry is `distance_duration` (or `hold_per_side`
  for a timed carry) plus equipment.
- **Engine** (`progression.ts:143-153`). A hold is *loaded* when its latest working sets have a weight or the exercise
  has equipment.
  - The cap comes from the hold range: `template.holdS` when the plan or routine gives one. A new optional
    `TemplateSet.hold_s_max` gives the top of a range. The default cap is 45 s for a loaded hold.
  - Below the cap: `add_hold`, +2 s on the shortest set, with `weight_kg` carried.
  - Every set at the cap at the target RIR: `increase_load` with the next load step for the equipment (§9) and
    `hold_s` reset to the bottom of the range. That's `template.holdS` when a range is given, else 75% of the cap
    rounded to 5 s.
  - Bodyweight holds keep today's behaviour (`add_hold`, then `next_progression`).
  - `distance_duration` still returns no next_target. *Out of scope.*
- **Strava.** Hold sets with a weight send it in the strength file (`activity.ts:84-86,186-189`).
- **Tests:** new progression fixture cases (loaded hold below the cap, at the cap, per side), iOS set-row inputs, and
  prefill.

## 9. G: progression rules (#31, #38)

- **Root cause of the rep-range drift.** `templateTargets` gets sources only from `workouts.routine_id`
  (`backend/src/engine/load.ts:120-134,246-263`). Workouts started from a plan have no routine, so their plan's
  `reps_min`/`reps_max` never reach next_target, and the defaults (compound 6-10) apply.
  - **Fix:** the loader also reads the docs of `workouts.planned_workout_id`, in the same batched query style, inside
    the snapshot query budget (`SNAPSHOT_QUERY_BUDGET = 40`).
  - The newest source containing the exercise wins.
- **Rep range precedence:**
  1. `user_exercise_settings.reps_min/max`
  2. the newest plan or routine doc
  3. the engine default

  `NextTarget` gains `rep_range_source: 'exercise_setting' | 'template' | 'default'`.
- **Load steps.**
  - New settings `cable_increment_kg` and `machine_increment_kg` on `user_settings` (synced, nullable; null means the
    current 2.5).
  - `ez_bar` uses the barbell plate step.
  - Precedence: `user_exercise_settings.load_increment_kg` (a step on the logged total), then the equipment setting,
    then the default.
  - `increase_load` rounds *up* to that grid: the smallest real jump that meets the percentage, never a 22.5 on a
    5 kg stack.
  - The app gets "Cable step" and "Machine step" in Settings next to "Dumbbell step". `get_settings` and
    `update_settings` carry them.
- **Ignore next_target.** With `ignore_next_target` set, `exercises_next[].next_target` is null, and `next_target_note`
  carries the setting's reason (e.g. "Pull-ups follow the GTG policy").
- **Suppressed codes.**
  - `suppress_warnings` (allowed: `equipment_missing`, `e1rm_stall`, `rir_drift`, `no_deload_8w`) drops those codes
    for that exercise from plan warnings and `deload_flag.reasons`.
  - Training state lists what was suppressed (`suppressed: [{ code, reason }]`), so the coach still sees the switch is
    on.
- **`user_exercise_settings` table** (migration, synced, account export and delete):

  | column | type |
  |---|---|
  | `exercise_id` | text; one row per user and exercise |
  | `reps_min`, `reps_max` | int, null |
  | `load_increment_kg` | real, null |
  | `ignore_next_target` | int 0/1, default 0 |
  | `suppress_warnings` | JSON array, default `[]` |
  | `preference` | `'avoid'`, `'prefer'` or null |
  | `max_test_interval_days` | int, null |
  | `reason` | text, at most 300 characters; required when `ignore_next_target` or `suppress_warnings` is set |

  Plus the sync columns.
- **MCP.**
  - `get_exercise_settings`: all rows, or one exercise.
  - `set_exercise_settings`: an upsert. Null clears a field; a row with nothing left is deleted.
  - `get_training_state` returns `exercise_settings[]`.
  - The tool descriptions say an ignore or suppress needs the athlete's confirmation and must say why (#35).
- **App.** The exercise page gets a "Your settings" section: rep range, load step, avoid/prefer, max-test reminder. It
  shows ignore/suppress with their reason, read-only. Those are the coach's switches, and they can be cleared there.
- **Tests:**
  - progression fixtures for each precedence step and each equipment grid;
  - the plan-doc source;
  - suppression in validation and in deload reasons;
  - the reason requirement;
  - sync contract and schema;
  - iOS model sync and UI.

## 10. H: avoid and prefer (#39)

- `user_exercise_settings.preference`.
- **Search.**
  - `search_exercises` leaves avoided exercises out unless `include_avoided: true`.
  - Preferred ones rank first within their tier.
  - Every hit carries `preference`.
  - Substitutes skip avoided exercises.
- **Plans.** A new warning code `avoided_exercise` fires on create and update for each avoided exercise in the doc. It
  can't be suppressed.
- **App.**
  - The library shows a small marker on avoided and preferred exercises, and the exercise page sets the preference.
  - The iOS search port follows the backend, through the shared search fixture.
  - Substitutes in the live workout skip avoided exercises.

## 11. I: exclude from trends (#41)

- **Data.** `workout_exercises.exclude_from_trends INTEGER NOT NULL DEFAULT 0` (synced).
- **Excluded entries are skipped by:**
  - the engine's progression path: sessions → e1RM, e1RM trend, deload reasons, next_target (`state.ts:51-75`);
  - server progress (`progress-service.ts`);
  - iOS progress and PRs (`HistoryStore.progressSets`, `PRDetector`, `LivePRDetector`).

  They still count for recovery, volume and fatigue, and they still list the exercise in `exercises_next` and set
  its `last_performed_at` (the athlete did the session).
- **MCP.** `set_trend_exclusion({ workout_exercise_ids?, exercise_id?, from?, to?, exclude })` takes a list or an
  exercise plus a date range, e.g. calf raises before 2026-10-13. `get_workout_history` shows the flag.
- **App.** In workout detail, an exercise's menu gains **Leave out of trends** (a toggle). Excluded entries show a small
  "Not in trends" label.
- A "variation changed" series marker is *not* built. A real variation change should use a different exercise (the
  catalogue now has step calf raises through alternatives, or a custom exercise). *My call.*

## 12. J: compact history (#32)

- `get_workout_history` gains `format: 'summary' | 'full'`, default **`summary`**.
  - **Summary:** per workout `{ id, date, name, source, notes? }` and per exercise `{ workout_exercise_id, exercise_id,
    name, sets: "30x10, 30x10, 30x9 @2", notes?, excluded? }`. Holds read "45s", loaded holds "16kg 40s", per-side
    sets "L 10 / R 9", warm-ups are left out, and a set count is added for skipped warm-ups.
  - **Full:** today's shape with null fields omitted.
- **Notes.**
  - A new column `workout_exercises.plan_notes` (synced). iOS copies the plan or routine item's notes there at start,
    not into `notes`. `notes` is the athlete's only.
  - The live workout shows plan notes as a read-only cue above the athlete's note field.
  - For old rows, history drops `notes` when it equals the linked plan's item notes for that exercise, so summaries
    never echo coach cues.
- **Size target.** A fixture of 9 workouts over 14 days (the issue's case) is under 12,000 characters in summary.
- The planning instructions keep "14 days, 28 on Mondays", now with summary.

## 13. K: edit a started plan (#33)

- **Server.**
  - `update_planned_workout` accepts a `doc` change while the plan is `started`. Date, kind, status, profile and
    variant changes stay locked, and a `done` plan stays fully locked.
  - Each doc change bumps a new `planned_workouts.doc_rev` (int, default 0, synced).
  - The response says "The app applies this to exercises with no logged sets; exercises already started keep what was
    logged."
  - On a doc change to a started plan, the safety warnings that read only the doc (`equipment_missing`,
    `avoided_exercise`, `limitation`) are recomputed for the new doc; the time-based warnings stay as stored. Other
    edits to a started plan keep the stored warnings.
- **Sync safety.**
  - Plan rows sync whole-row last-writer-wins, so the phone's "started" or "done" push could overwrite a fresh coach
    doc.
  - `sync/plans.ts` keeps the stored `doc` and `doc_rev` when an incoming row's `doc_rev` is lower, and still applies
    the other fields.
  - iOS bumps `doc_rev` when it edits a plan's doc itself.
  - Old clients send no `doc_rev` (read as 0), so they can't clobber a revised doc.
- **App.**
  - Before starting a plan, the app runs a quick sync, best-effort with a 3 s timeout.
  - While a live workout is linked to a plan, the app watches that plan's `docRev`. When it rises, it applies the new
    doc:
    - every live exercise that has a completed set, or that the athlete added by hand, stays;
    - the untouched plan-derived exercises are replaced by the new doc's items that aren't matched by `exercise_id` to
      a kept exercise, in the new doc's order.
  - Replaced or added rows show a small **Coach changed** marker until they're touched. A one-line banner says "Your
    coach updated this session".
  - The flag is local, so it isn't synced.
- **Instructions.** The "never change a started plan" line becomes "you can change exercises not yet started in a
  started plan; never a done one".
- **Tests:**
  - the service lock matrix;
  - the `doc_rev` merge on push;
  - the iOS merge rule (touched kept, untouched replaced, manual kept, marker);
  - a UI test that changes the plan mid-workout through the demo seam.

## 14. L: weekly schedule and per-weekday times (#34, #37)

- **Storage.** A new server-only table `weekly_schedule_slots`, one row per session:

  | column | type |
  |---|---|
  | `id` | |
  | `user_id` | |
  | `weekday` | ISO 1-7 |
  | `kind` | `strength`, `run` or `rest` |
  | `routine_id` | null; for strength |
  | `run` | JSON in the RunDoc fields, null |
  | `start_time` | HH:MM, null |
  | `note` | at most 200 characters |
  | `sort` | |

  - A weekday can have several sessions (strength and a run), but rest must be alone. That's checked like
    `rest_conflict`.
  - Equipment isn't stored here. Profiles' `default_weekdays` stay the one source for where.
- **MCP.**
  - `set_weekly_schedule({ days: [...] })` replaces the whole week. It validates routine ids, runs, times and rest.
  - It's returned by `get_training_state` as `weekly_schedule` and by `get_settings`.
- **Recovery time fallback** for a plan without `start_time`:
  1. the weekly schedule's `start_time` for that weekday and kind (the first strength or run slot);
  2. `preferred_training_time`.

  This applies everywhere `planStartEpoch(... ?? preferredTrainingTime)` runs today (`validation-service.ts:69,79,136,
  150`).
- **Transparency.**
  - Warnings gain `projected_at` (local HH:MM) and `time_source: 'start_time' | 'weekly_schedule' |
    'preferred_training_time'`, and the message names the source ("at 18:00 from the weekly schedule").
  - `create_planned_workout` and `update_planned_workout` return `start_time_suggestion` when the plan has no
    `start_time` and the schedule has one.
  - It isn't applied automatically. start_time drives reminders, and the coach sets it explicitly. *My call.*
- **App.** Settings → Agent → Coach shows the week, read-only (§15).
- **Tests:** validation of the schedule, the fallback order in every validator, the warning fields, and the suggestion.

## 15. M: limitations and coach tasks (#40)

- **`limitations` (server-only):**

  | column | type |
  |---|---|
  | `id` | |
  | `area` | text, at most 80 characters, e.g. "lower back" |
  | `muscle_ids` | JSON, canonical muscles, may be empty |
  | `exercise_ids` | JSON |
  | `status` | `watch`, `active` or `resolved` |
  | `rule` | at most 300 characters, e.g. "no loaded spinal flexion" |
  | `started_on` | date |
  | `resolved_on` | null |
  | timestamps | |

  - **Back pressure.** An `active` limitation makes plan validation emit `limitation` (not suppressible) for every
    exercise in `exercise_ids`, or whose primary muscles meet `muscle_ids`. `watch` items only show in state.
- **`coach_tasks` (server-only):**

  | column | type |
  |---|---|
  | `id` | |
  | `title` | at most 200 characters |
  | `due_on` | date, null |
  | `condition` | at most 300 characters, null |
  | `status` | `open`, `done` or `dropped` |
  | `outcome` | at most 300 characters, null |
  | timestamps | |

  - At least one of `due_on` or `condition` is required.
  - `get_training_state` returns open tasks with `due: true` when `due_on` is on or before today (athlete's zone), due
    ones first.
- **MCP:**
  - `upsert_limitation` and `upsert_coach_task` (create without id, update with id);
  - `delete_limitation` and `delete_coach_task`;
  - `get_training_state` returns `limitations` (not resolved) and `coach_tasks` (open).
- **App.**
  - Settings → Agent → **Coach** is a read-only screen from a new `GET /v1/coach`: weekly schedule, active and watch
    limitations, open coach tasks, and the coach notes text.
  - So the athlete can see what the coach is tracking. It's read-only because these are the coach's records. *My call.*
- **Export and delete.** All three server-only tables join the account export (`account/format.ts`) and deletion.

## 16. N: coach instructions and back pressure (#35, #36, and Ed's message)

- **The principle** goes in all four places that tell the coach how to work:
  - `SERVER_INSTRUCTIONS` (`backend/src/mcp/instructions.ts`)
  - the planning prompt (`backend/src/mcp/morning-plan.ts`)
  - the skill (`skills/eddy-coach/SKILL.md`)
  - the routine prompt (`docs/coach/scheduled-prompt.md` and the live claude.ai routine "Daily Eddy PT")

  The principle: structured data first; coach_notes only for judgement with no field and no check.
- **Where things live now.** The instructions carry a short table that maps each kind of fact to its home:
  - equipment → profiles
  - week → weekly schedule
  - rep ranges, steps, ignores and suppressions → exercise settings
  - avoid → exercise settings
  - injuries → limitations
  - dated follow-ups → coach tasks
  - trend exclusions → set_trend_exclusion
  - loads and reps → history and next_target
- **What notes keep:** athlete preferences and dislikes that have no field, policies, logging quirks, style, and short
  dated decisions.
- **Rules** (from #35 and #36):
  - Never write equipment facts or "ignore warning" rules into notes. An ignore or suppress lives in exercise
    settings, needs the athlete's confirmation and names the exercise and the reason.
  - Before adding an exercise that needs an improvised setup, ask the athlete once.
  - Only ask the athlete to log a value that the plan prefills and the app records.
  - At the start of a run, check notes against settings: training_status, times, equipment, GTG reps_per_set, the
    schedule. Flag mismatches and fix the structured side or the notes. Don't trust either blindly.
  - Never copy loads, reps or actuals into notes.
  - When something needs structure that Eddy lacks, file `report_bug` with kind "feature" instead of a note.
- **morning-plan.ts** no longer says coach notes "override the generic rules". Notes are judgement. Structured
  settings and limitations are enforced by the server.
- **Skill.**
  - §1, §4 and §5 read the schedule, exercise settings, limitations and tasks.
  - §5 "Weekly template changes" goes to `set_weekly_schedule`. The weekly run template no longer "lives only in
    coach_notes".
  - §6 is rewritten per #36: structured first, notes are a fixed-size document, replace lines rather than append, no
    dated history, delete resolved triggers, and drop the "progression milestone" example. It absorbs the live
    routine's override paragraph, so the routine prompt can be short again.
- **Server back pressure on coach_notes** (`settings/preferences.ts`):
  - **Cap.** `coach_notes` is limited to 3,000 characters on write. It used to be 20,000. Stored notes that are longer
    still read fine, but the next write must fit. The error names the structured homes.
  - **Lint.** `set_training_preferences` and `update_settings` return `coach_notes_warnings` for lines that look like
    structured data. These are warnings, not rejections. The patterns are deterministic and listed in code:
    - a load with a rep pattern (`\d+(\.\d+)?\s?kg\b` with `x\s?\d+`);
    - a set notation (`\d+\s?[x×]\s?\d+`);
    - "ignore … warning|next_target|equipment_missing";
    - weekday-led template lines (`^(Mon|Tue|…)\b.*:`);
    - equipment-list lines ("has no …", "gym has …").

    Each warning names the home to move the line to.
  - **Prompt.** `get_planning_instructions` includes `coach_notes_length` and the lint warnings for the current notes,
    so a scheduled run sees the pressure every day.
- **Routine prompt.**
  - `docs/coach/scheduled-prompt.md` becomes the short prompt: "follow the eddy-coach skill, else
    get_planning_instructions, write today's plan, reply short". The rules live in the skill and on the server, so the
    prompt can't drift.
  - Updating the live claude.ai routine "Daily Eddy PT" is outward-facing, so it's **done only after Ed approves the
    text**.
  - The skill's installed copy on claude.ai is updated by Ed (`docs/claude-setup.md` says how).
- **coach-notes-initial.md** is rewritten as an example of lean notes. The template, equipment and per-exercise numbers
  move to the structured homes.
- **Migrating Ed's live notes.** After deploy, a one-off coaching run (not part of the PR) moves the existing notes into
  the new structures and trims coach_notes under the cap. The PR body lists that as a deploy step.

## 17. Constraints

- **Stack.** iOS 26, Swift 6 strict concurrency, SwiftData; Cloudflare Workers + Hono + D1; vitest with
  `@cloudflare/vitest-pool-workers`. Follow `docs/superpowers/plans/00-contracts.md`, and add a §21 for this batch.
- **Sync.**
  - New synced columns and tables have defaults.
  - The contract goes to **6**. Older clients keep syncing on theirs.
  - `ios/EddyTests/Fixtures/sync-tables.json` and `account-export.json` are regenerated with
    `pnpm -C backend sync-tables:export`.
- **Migrations, in order, from 0025** (main's `0024_strava_visibility.sql` is already deployed and comes first):
  - `0025_exercise_settings.sql`
  - `0026_equipment_alternatives.sql`
  - `0027_workout_exercise_trends_notes.sql` (exclude_from_trends, plan_notes)
  - `0028_plan_doc_rev.sql`
  - `0029_load_increments.sql` (cable and machine increment)
  - `0030_coach_structures.sql` (weekly_schedule_slots, limitations, coach_tasks)
- **Query budget.** The snapshot path stays within `SNAPSHOT_QUERY_BUDGET = 40`.
- **Grey Ledger design rules.** `ios/scripts/check-design.sh` passes. Toolbar items live only in `EddyTopBar.swift`.
- **Old app builds keep working.** New request fields are optional, and new warning codes decode as strings on iOS.
- **Tests.** Backend vitest and iOS unit tests for each item, plus UI tests where a flow changes (§3, §11, §13).
- **One branch, one PR.**
  - It closes #16, #26, #27, #28, #29, #30, #31, #32, #33, #34, #35, #36, #37, #38, #39, #40 and #41.
  - It says "Refs #20 - Sticky titles: verify on an iOS 27 device".
  - Each issue is named with its title on first mention.

## 18. Out of scope

- Writing Strava's "Only you" visibility (the API can't).
- next_target for distance_duration carries.
- A "variation changed" series marker (§11).
- Editing the weekly schedule, limitations or coach tasks in the app (read-only there).
- Moving Ed's live coach notes into the new structures (a post-deploy coaching run).

## 19. Left to the builder

- The exact layout of the new settings rows, the Coach screen, the Coach changed marker and the trend toggle.
- The re-tag mapping for the 123 `other` exercises, within §7's rules.
- The lint wording and the summary set format details, within §12 and §16.
- How the iOS live workout observes `docRev` (SwiftData query or sync callback).
