# Open issues batch: design

Date: 2026-10-19 · Status: draft for review · Owner: Ed

## 1. Why

There are eight open issues on `edkranz/eddy`. Six came from the in-app shake reporter, and several of those carry a
second request in the body. Ed wants all of them planned and built in one go and shipped as **one PR** that closes
every issue.

| Item | Issue | Ask |
|---|---|---|
| A | #25 | The bug report sheet offers "Feature suggestion" next to "Bug" |
| B | #24 | Shake to report is off by default |
| C | #22 | GTG says how many sets you're aiming for today (it says 9, then "no more" at 6) |
| D | #24 (body) | A GTG prompt that's due stays due until you log, with no new countdown |
| E | #25 (body) | GTG days are uploaded to Strava once the day has ended |
| F | #16 | Max test reminders (GTG programs only in this batch) |
| G | #23 | Fuel history: page back through days; a chart tap shows amounts or opens that day |
| H | #21 | Tapping protein on Home opens Fuel |
| I | #20 | On every tab except Home, the title scrolls behind the top-bar keys |
| J | #1 | The nightly recovery snapshot fits Cloudflare's free tier |

Code references below come from a read of `main` at `a7f1be0`. Paths are relative to the repo root.

## 2. Decisions (from brainstorming, 2026-10-19)

- **GTG target ("show both").** Prompt timing stays as it is now. The `rest` mode still anchors each prompt to the
  last answer, and `fit_window` is unchanged. A due prompt now **holds** until it's answered (D). The card shows both
  the **planned** count (the wall-clock grid, e.g. 9) and how many sets **still fit** today, so a late start reads as
  something like "3 done · 3 more fit · 9 planned" rather than a 9 that silently becomes "no more".
- **Max tests (#16): GTG programs only.** Opting in main lifts and the weekend notification are deferred (§11).
- **Sticky titles (#20): a solid bar on scroll.** Keep the large titles. When content scrolls, the title collapses into
  an opaque paper bar, so nothing passes under the keys.
- **Delivery: one branch, one PR.**

## 3. A + B: bug reports

### A. Bug or feature

- **Sheet** (`ios/Eddy/Features/BugReport/BugReportView.swift`): a new first section with a two-way choice,
  **Bug** (default) / **Feature suggestion**, using the existing design components (`EddyChips` or a segmented
  picker; builder's choice). The nav title, the "What happened" heading and the placeholder follow the choice (for
  example "Suggest a feature" and "What would you like?").
- **Model** (`BugReportModel.swift`): `Draft` gains `kind` and persists it with the draft. `BugReportRequest`
  (`Core/API/BugReportService.swift`) gains `kind: "bug" | "feature"`. The UI-test fake follows.
- **Backend**
  - `backend/src/bug-reports/routes.ts`: `BugReportBody` (strict zod) gains
    `kind: z.enum(['bug','feature']).default('bug')`. Old app builds that don't send it still work.
  - New migration `0021_bug_report_kind.sql`: `ALTER TABLE bug_reports ADD COLUMN kind TEXT NOT NULL DEFAULT 'bug'`.
    It's needed because the retry cron rebuilds the issue from the stored row.
  - `issue.ts` `issueLabels` becomes `(source, kind)`. A feature gets `['enhancement', 'from-app' | 'from-mcp']`; a
    bug keeps `['bug', …]`. `createIssue` already retries without labels on a 422, so a missing label can't block
    delivery.
  - The issue body title line ("Eddy bug report") and the source line (currently always
    "Eddy app (shake to report)", `issue.ts:132`) reflect the kind and the real trigger (`shake` or `settings`, which
    the telemetry already carries).
  - The MCP tool (`src/mcp/tools/bug-reports.ts`) takes the same optional `kind`.
- Telemetry is still attached for feature suggestions, and "What's sent" still shows it.

### B. Shake off by default

- `Core/Diagnostics/BugReporter.swift:16-18` (`?? true`) and `Features/Settings/SettingsView.swift:18`
  (`@AppStorage … = true`) both become `false`, and the doc comments that say "on by default" are updated. A user who
  has already set the toggle keeps their stored value.

## 4. C + D: GTG target and "due"

### Current behaviour (root causes)

- **The target** is `GTGStats.dailyTarget`, the number of wall-clock grid points from window start to window end,
  counting both ends (`GTGSchedule.grid`). For 08:00–16:00 hourly that's 9.
- **In `rest` mode** the prompts sit one interval after the latest answer and stop at the window end
  (`GTGSchedule.swift:75-87`). Every minute of lateness pushes the whole rest of the day back. With a first set at
  10:30, only 6 fit, and the card then shows "No more prompts today" at 6/9 (`GTGStats.isDone`,
  `GTGTodayCard.dayOver`).
- **There is no "due" state.** Every surface asks for the next prompt strictly after now:
  - `NotificationScheduler.prompts`: `fire > now`
  - `GTGPromptClock.resolve` on the Today card
  - `GTGDayActivityController.state()` for the Live Activity
  
  The `rest` schedule also pre-computes later prompts even when the current one hasn't been answered. So an
  unanswered prompt disappears from "next", and a new countdown starts on the next refresh.

### New behaviour

**D. Hold "due" until answered (both modes).**
- **Shape (my call, after the builder check).** The pure schedule (`GTGSchedule.day` / `gtgDaySchedule`) keeps
  returning a **full on-time projection** of the day: every prompt that would happen if each were answered on time. A
  separate, also pure, step works out what's due from three inputs: the projection, the answers, and the prompts the
  caller actually delivered (after holds, pauses and workout suppression, which stay outside the schedule as now).
  - **Due:** the earliest *delivered* prompt after the latest answer and at or before now, while now is inside the
    window. Under the hold, that is the only prompt that was actually notified.
  - **While a prompt is due,** the projection for the rest of the day is re-anchored as if that prompt were answered
    now. In `rest` mode that's now + interval, and so on. In `fit_window`, the remaining sets are re-spread from now.
    That projection is what `stillFit` counts and what the engine's pre-session warnings use.
  - Notifications schedule **only** the due prompt or the next one per program, never the later projected ones. That's
    what stops a new countdown starting while a prompt is unanswered.
  - Once a prompt is answered (done or skipped, from any source), everything is computed from that answer, exactly as
    now.
- **Holds, pauses, workouts (my call).** A prompt that falls inside a hold, a pause or an open workout is skipped,
  exactly as now, and is never "due". The next projected prompt after the hold is delivered as normal. Only a prompt
  that was actually delivered can become due.
- **Consumers that assume every prompt is done keep the full projection:**
  - `engine/gtg.ts` `gtgSessionWarnings`
  - the backend's `gtgPromptTimes`
  
  Neither silently drops to one set.
- **MCP.** `get_gtg_summary` keeps `next_prompt_at` as the next *future* prompt, and adds `due_since` (the due
  prompt's time, or null). The backend has no holds, so it treats a projected prompt as delivered unless it falls in
  a pause. That's an approximation, and the tool description says so.
- "Next prompt" may now be **in the past**: a prompt with no answer after it is **due**, not dropped.
  - **Today card header:** "Due" (with how long ago, at the builder's discretion) instead of a countdown. It stays
    until a set is logged or skipped.
  - **Live Activity:** status `.due` stays until an answer arrives. A refresh must not replace it with a future
    countdown.
  - **Notifications:** only the one due or next prompt is scheduled per program. After an answer (notification action,
    Today, Live Activity, or sync pull of an MCP/other-device answer) the existing reschedule triggers schedule the
    next one. A delivered prompt stays in Notification Center until it's answered (current `staleIdentifiers`
    behaviour).
- **A due prompt still closes with the window.** If the window end passes with a prompt unanswered, the day is over for
  that program and nothing is due any more.
- Holds, pauses, rest days and workout suppression keep working as now. A suppressed or held prompt isn't "due".

**C. Planned vs still fit ("show both").**
- `planned` = the grid count (today's `dailyTarget`, unchanged).
- `stillFit` = how many more sets can happen today under the current timing. That's the number of prompts the
  schedule would emit from now to the window end, assuming each one is answered on time, counting a due prompt as
  answerable now. In `fit_window` this equals `planned − done − short`.
- The Today card and the Live Activity show done, still-fit and planned whenever `done + stillFit < planned`.
  Otherwise they keep the current "done/planned" form. Exact wording and layout are the builder's call within the
  Grey Ledger rules; the intent is "3 done · 3 more fit · 9 planned".
- The end-of-day line no longer reads as a failure. When the window has closed or nothing more fits, it says how many
  were done out of how many were planned (for example "Done for today · 6 of 9 planned"), replacing "No more prompts
  today".
- The gauge on the card stays scaled to `planned`.

### Parity

- `backend/src/engine/gtg-schedule.ts` mirrors `GTGSchedule` and shares
  `ios/EddyTests/Fixtures/gtg-schedule-cases.json`. Both change together. The fixture gains cases for:
  - a due prompt holding
  - a late first set (the 10:30 example)
  - a due prompt at window close
  - a delivered prompt vs one skipped by a pause
  - `stillFit` in both modes
- Backend `get_gtg_summary` reports `planned` and `still_fit` per program. Training-state `gtg[]` gains `sets_planned`
  and `sets_still_fit`. Both are additive fields, and old clients ignore them.

## 5. E: GTG days on Strava

- **When.** On the backend's 15-minute cron, after the user's GTG day has ended. That's the first run at least **60
  minutes** after the latest window end of every program that ran that local day (user's time zone). The grace period
  lets the last sets sync from the phone. *My call.* Sets logged after the upload aren't added.
- **What.** One activity per user per local day, covering every done GTG set with reps > 0 across all programs. A day
  with none uploads nothing. Max-test workouts are separate and are not included (they already upload as their own
  workout).
  - Upload the same way workouts go: a JSON strength file, falling back to a manual activity.
  - Set `sport_type` to "WeightTraining".
  - The name says what it was, e.g. "Grease the Groove: Pull-up 6×5". Several programs are listed in the description.
  - `external_id` is `eddy-gtg-<YYYY-MM-DD>`.
  - `start_date_local` is the first set's time.
- **Duration.** Strava requires `elapsed_time`. Use **60 s per set** (6 sets = 6 min). *My call; Ed said "just
  guess".*
- **Rules shared with workouts.** Upload only when connected and `strava_auto_upload` is on (off: store as skipped). Do
  not backfill days that ended before `connected_at`. Use the same retry, backoff, max age and duplicate check
  (`findActivity`) as workouts.
- **Outbox.** `strava_uploads.workout_id` is `NOT NULL UNIQUE`, so a GTG day needs its own key: a
  `(user_id, gtg_day)` key, either in a new table or in a rebuilt `strava_uploads`. Builder's call. Uploads must be
  idempotent per user per local day, and must stay within the 15-minute cron's existing query budget
  (`QUARTER_HOUR_QUERY_BUDGET`, `src/cron.ts`). The window and weekday logic is in `src/engine/gtg-schedule.ts` and
  `src/lib/zoned.ts`.

## 6. F: GTG max-test reminders

- **Interval.** `gtg_programs` gains `max_test_interval_days INTEGER NOT NULL DEFAULT 14`. It covers migration, sync
  schema (zod + Swift `GTGProgram`), export format, and MCP `create_gtg_program` / `update_gtg_program`. The valid range
  is 7–60 (builder may adjust), and it's editable on the GTG program detail screen. This is an additive column, and
  old clients keep syncing. The sync contract moves to **5** so that a new build re-pulls programs whose interval the
  coach set while an old build was in use (§18 rule).
- **Due rule.** A test is due when `max_tested_at` is null or older than the interval, the program is active, and it
  isn't paused. Max tests logged in a workout already update `max_tested_at` (`GTGMaxTests.applyWorkoutMaxTests`), so
  they count.
- **App.** A "Max test due" row on the GTG Today card and on the program detail screen. Tapping it opens the existing
  `GTGMaxTestSheet`. It sits alongside the existing 50% suggestion row, which appears after a test. No notification
  in this batch.
- **Coach.** Training-state `gtg[]` gains `max_test_due: boolean` and `max_tested_at`. `get_gtg_summary` gains
  `max_test_due`. Add a line to the MCP instructions (`src/mcp/instructions.ts`) and the coach skill under `skills/`
  telling the coach it can schedule a max-test set into a weekend plan when one is due.

## 7. G + H: Fuel history and the Home protein link

### G. Fuel day paging

- `Features/Fuel/Views/FuelView.swift` gains a selected day (default today). An `EddyPeriodHeader` ("‹ date ›", as on
  History) sits above the log list. Its title is "Today" for today and a date otherwise; "›" is disabled on today.
  There is no limit going back.
- The day's entries come from a per-day fetch (generalise `FuelStore.todayLogs` to a `logs(on:)`), not from the current
  9-day `@Query` window.
- On a past day, Add / Search / Scan / Quick add log **at that day** (the store already takes `at:`) and "Save as meal"
  uses that day's logs. Builder's call on the time of day stamped on a past-day entry (noon local is fine).
- **Chart** (`ProteinWeekChart.swift`): tapping a bar selects that day. The chart shows its grams (annotation or rule
  mark) and the list jumps to that day. The chart keeps showing the 7 days ending on the selected day, or the last 7;
  builder's call.
- Sync already pulls the full `food_logs` history: cursor pulls from `server_seq` 0 with no date filter, and iOS
  never prunes. Paging back shows everything that has synced.

### H. Home protein → Fuel

- `AppRoute` (`Core/Notifications/EddyNotificationDelegate.swift:6`) gains `.fuel`, and `RootView.follow` maps it to
  `tab = .fuel`.
- Both the Home summary tile (`MiniHeatmapCard.swift:97-99`, via `EddySummaryItem(action:)`) and the protein ring card
  (`TodayView.swift:119`) call `app.open(.fuel)`. They use the existing link styling ("›" / `.eddyLink()`).

## 8. I: sticky titles

- **Symptom.** On Train, Body, Fuel and History, scrolling content (including the large title) passes under the
  gear / + / Edit keys. Today behaves.
- **Likely causes** (not confirmed on device):
  - `scrollEdgeAppearance` / `compactScrollEdgeAppearance` are transparent (`Core/Design/EddyTheme.swift:203-215`,
    `:241-247`).
  - Train and Body set `.scrollEdgeEffectHidden(true, for: .top)`.
  - The nav bar may not be tracking the main vertical scroll view where a horizontal `ScrollView` is nested (Train's
    chip bar, Fuel's meals row).
- **Required result.** On all five tabs, in the Light, Dark and Book themes, the large title collapses into the bar as
  you scroll. The collapsed bar is opaque paper, and no content is visible behind the keys at any scroll position.
  The mechanism is the builder's call.
- **Verify** by running the app in the simulator (screenshots at rest and scrolled, per tab) and extending
  `TabBarUITests` (which already asserts that the title stays on screen collapsed). `scripts/check-design.sh` must
  still pass.

## 9. J: nightly snapshots on the free tier

- **Correction to the issue.** `loadEngineInput` already loads only the exercises it needs (`loadEngineExercises`,
  `src/engine/load.ts:104-118`). That acceptance item is met; add the test the issue asks for and move on.
- **Real problem.** `src/cron/snapshots.ts` runs every user in one invocation. That's about 17 D1 queries per user
  against Workers Free's 50 per invocation, plus about 5 ms of engine CPU per user against a 10 ms CPU limit.
- **Required.**
  - At most **one user's engine run per invocation**.
  - One user's failure doesn't block the others.
  - Retries stay idempotent (`INSERT OR IGNORE` on `(user_id, at)`), with every user's row for a night using that
    night's slot time.
  - Every user gets that night's snapshot within a few hours for a small group (about 20 users).
- **Mechanism: Cloudflare Queues**, one message per user, consumed with `max_batch_size: 1`. Queues has been on
  Workers Free since 2026-02-04 (10,000 operations a day, 24 h retention), checked 2026-10-19. It needs no extra cron
  trigger (Free allows 5 per account, shared with strava-gateway).
- **Tests.**
  - The cron path handles N users without more than one engine run per invocation.
  - The loader reads only the needed exercises.
  - Query-budget assertions follow the style of `test/bug-reports.test.ts`.
- **Docs.** A `docs/` note on the free-tier limits that matter (requests, CPU, D1 queries per invocation, rows
  read/written, 500 MB per database, R2 10 GB, KV writes, Queues if used) and roughly when to move to Workers Paid.

## 13. K: skills (added mid-build, 2026-10-19)

Ed asked during the build: "Clicking on the progressions in the skills section should actually show the exercise", and
"I added a new skill and it didn't know from my past workouts that I can already do Bulgarian split squats".

- **K1. A step opens its exercise.** In Skill detail's ladder (`SkillDetailView.ladderSection`), tapping a step pushes
  `ExercisePageView(exerciseId:)`, the page the plan card and the library use. All 166 steps have an `exercise_id`;
  a step without one stays a plain row. "Make current step" (today the row's only action) moves to a swipe action and
  a context menu on the row, with the same confirmation. *My call.*
- **K2. Variants count.** A set-based criterion (`reps`, `hold`, `negatives`) gains an optional `alt_exercise_ids`:
  catalogue exercises whose sets also count for the step (e.g. the Bulgarian step accepts
  `dumbbell-bulgarian-split-squat`, which Hevy imports map to). It lives in the criterion JSON, so there is no schema
  migration. The data build validates the ids, and step `ref_version`s bump, so the app re-reads them. The backend
  engine and the iOS inference both count the alternates. Variants are curated for the ladders where the catalogue has
  them. *My call.*
- **K3/K4. A new goal starts where the athlete already is.** When a goal is added without an explicit step:
  - A step counts as **achieved** when its criterion is met in at least one session of the athlete's history, using
    the same scoring as the engine (`scoreSession`: the top `sets` qualifying sets all reach the target; per side when
    `per_side`). *My call.*
  - The goal starts at the first step, in ladder order, that is not achieved and whose prerequisites all are. When
    every step is achieved it starts at the last one. Measurement and self-assessed steps are never inferred.
  - iOS (K4) does this on add from the full on-device history and says where it started ("Starting at Box pistol:
    you've done 3×8 Bulgarian split squats"). The backend (K3) does the same in `set_skill_goals` for a new goal with
    no `current_step_id`, from the engine's 56-day window (an approximation, noted in the tool description).
  - Goals that already exist are not moved.

## 10. Constraints

- **Stack.** iOS 26, Swift 6 strict concurrency, SwiftData; Cloudflare Workers + Hono + D1; vitest with
  `@cloudflare/vitest-pool-workers`. Follow `docs/superpowers/plans/00-contracts.md` and its contract-version rules
  for anything synced.
- **Grey Ledger design rules** (`2026-10-06-redesign-design.md`). Toolbar items are only in `EddyTopBar.swift`, and
  `scripts/check-design.sh` passes.
- **Old app builds keep working.** New request fields are optional with defaults; new synced columns have defaults.
- **Tests.** iOS unit tests (and UI tests where a flow changes) plus backend vitest for each item. Run the shared GTG
  fixture on both sides.
- **One branch, one PR.**
  - The PR body references each issue with its title, and closes #1, #20, #21, #22, #23, #24 and #25.
  - #16 is only partly done (§11), so the PR says "Part of #16" rather than closing it.

## 11. Out of scope

- #16 beyond GTG: per-exercise opt-in for main lifts (1RM), and the weekend-morning notification with its setting.
- Adding late GTG sets to an already-uploaded Strava activity.
- Changing what sync pulls for food logs (G only reports it).
- Any change to max-test workouts' own Strava uploads.

## 12. Left to the builder

The exact wording and layout of the GTG card, the Live Activity and the Fuel header, within §4 and §7. Also:

- the kind picker's component
- the mechanism for the sticky bar
- the outbox shape for GTG uploads
- the snapshot fan-out mechanism, per §9's preference order
- the max-test interval range
- the time stamped on past-day food entries
