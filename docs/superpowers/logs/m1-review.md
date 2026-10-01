# Milestone 1 review: findings and fixes

Scope: `964bb79..99544f5` (M1a backend foundation + M1b iOS core logging), reviewed against the spec,
`00-contracts.md`, `01-reconciliation.md` and the M1a/M1b logs. Focus: bugs that would bite the real user
(sync, auth, Hevy import, live-workout integrity, offline, spec §14 "done when").

## End-to-end check (wrangler dev, local D1)

1. **curl/Node, hand-built rows matching every `toRow()`:**
   - Dev sign-in, then initial pull (server-created `user_settings`).
   - Push of settings, an equipment profile, a custom exercise, a folder, a routine (TemplateDoc), a
     workout, a workout exercise and two sets. No rejections.
   - Pull from cursor 0. Every pushed field round-trips byte for byte: ms timestamps, `true`/`false` bools,
     JSON columns, `null`s. The only difference is `user_settings`, whose test `updated_at` was older than
     the server row, so LWW correctly kept the server copy.
   - Tombstone round-trips. A stale update is skipped without a rejection. A partial insert is rejected
     with `constraint: … NOT NULL`.
   - Hevy preview + commit with both fixtures (kg and lbs): 4 + 1 workouts.
   - Refresh rotates the token; reusing the old one returns 401.
2. **Real Swift models against the same server** (a temporary XCTest, removed afterwards):
   - Device A: dev sign-in, settings edit, profile, custom exercise, folder, routine with a superset, then a
     live workout. Weights were typed in lb, one set was left unticked, then finish and sync.
     The in-progress workout was held back while live.
   - Device B: fresh store at cursor 0. Every synced model's `toRow()` equals device A's.
   - A tombstone from B reaches A.
   - A Hevy import through `HevyImportModel` is pulled to A, and previous performance shows it
     (after fix 1 below).

## Fixed (Important)

### 1. Hevy history never showed as previous performance or as the PR baseline

- **Bug:** Hevy-imported sets have `completed_at = NULL`. The CSV has no per-set tick time, and the M3 plan
  relies on that NULL. `PreviousPerformance.lastSets` and `WorkoutSummary.previousBest` only counted sets
  with `completedAt != nil`.
- **Effect:** after importing years of Hevy history, the live workout's "previous" column showed "–", the
  tap-to-repeat fallback was empty, and the first app workout of every exercise reported a PR.
- **Fix:** sets of imported workouts (`source != "app"`, new `Workout.isImported`) count as logged.
  App workouts are unaffected, because `finish()` already deletes unticked sets.
- **Test:** `PreviousPerformanceTests.hevyImportedSetsWithoutCompletedAtCount` (failed before the fix).
- **Commit:** `fix(ios): count Hevy-imported sets in previous performance and PR baselines`.

### 2. Recreating an unreadable store left the old sync cursor and reference version behind

- **Bug:** `EddySchema.makeContainer` deletes and recreates a store it cannot open, for example after a
  dev-build schema change. Its comment promises "the next sync re-downloads everything", but the cursor in
  `UserDefaults` was kept.
- **Effect:** the next pull started after the old cursor, so all existing history was missing from the
  device. The kept `eddy.reference.version` also made `loadBundledIfNeeded()` skip the bundled library,
  and `/v1/reference?since=` returned nothing, so the exercise library came up empty.
- **Fix:** `makeContainer(…, defaults:)` clears `eddy.sync.cursor` and `eddy.reference.version` when it
  replaces the store. `AppModel` passes its defaults. The two keys became `nonisolated` so the factory can
  read them.
- **Tests:**
  - `EddySchemaTests.replacingUnreadableStoreResetsSyncCursorAndReferenceVersion` failed before the fix.
  - `openingHealthyStoreKeepsSyncCursor` guards the normal path.
- **Commit:** `fix(ios): reset sync cursor and reference version when the store is recreated`.

## Not fixed (Minor, or by design)

- **Hevy workout with an empty or unparseable `end_time`** (the M1a log lists this as a minor):
  - The server stores `ended_at = NULL`. On iOS that row then matches `Workout.active`, so it reopens as the
    live workout.
  - Finishing it deletes all its sets locally, because imported sets have no `completedAt`.
  - Hevy exports always carry `end_time`, so this is unlikely. If it is fixed later, the server should fall
    back to `start_time`.
- **Debug builds use `http://localhost:8787`** (contracts §10). Installing the Debug scheme on a real
  iPhone therefore never reaches D1. To meet "see it synced to D1", use a Release build (Sign in with
  Apple, which needs the portal setup from contracts §11).
- **Finishing during an in-flight sync:** `finishActiveWorkout()` triggers a sync. If a sync is already in
  flight, the finish joins that run, whose outbox was collected before the finish. The workout is then
  pushed on the next foreground or sync, not immediately.
- **Rejected rows** (for example `constraint:`) stay dirty and are re-sent on every sync. They are only
  visible as "Pending changes" in Settings.
- **iOS default settings differ from the server's:** iOS uses plates 25×4 and different band kg. The local
  defaults are stamped at the epoch and lose to the server row on the first pull. They only reach D1 if
  the user edits settings before the very first successful sync.
- **Refresh-token rotation has no grace period.** If a refresh succeeds on the server but its response is
  lost, the next refresh returns 401 and signs the user out. Local data is kept, because `sessionExpired`
  does not wipe it.
- **`IntField` traps on huge input:** `Int(Double)` traps for values of 1e19 or more typed into reps.
- **The warm-up generator rounds in kg** even for lb users.
- Previously deferred minors in `m1a.md` still stand.

## Final test results

- **Backend:** 128 tests passed (17 files).
- **Data:** 40 tests passed.
- **Typecheck:** clean.
- **iOS:** `xcodebuild test`: TEST SUCCEEDED. 140 unit tests (137 + 3 new) and the live-workout XCUITest
  passed.

## Follow-up fixes (from "Not fixed" above)

Each fix had a failing test first and has its own commit.

### 3. A Hevy import without an end time reopened as the live workout

- **Backend:** the importer stores `ended_at = started_at` when Hevy's `end_time` is empty or unparseable.
  Hevy has no per-set times, so the start time is the only fallback. Stored preview jobs are covered too,
  because the fallback is applied at commit.
- **iOS:**
  - `Workout.active`, `isInProgress` and `LiveWorkoutHoldback` only consider `source == "app"`.
  - `Workout.apply` sets `endedAt = startedAt` on an imported row that arrives without `ended_at`.
- **Tests:** `hevy-import.test.ts` "falls back to start_time when Hevy end_time is empty" and
  `WorkoutModelTests.importedWorkoutWithoutEndIsNeverLive`.
- **Commit:** `fix: never treat a Hevy import without an end time as the live workout`.
- **Still open:** a row already in a local store from before the fix keeps `endedAt == nil`. It is no
  longer live, but it stays out of History until the server sends it again.

### 4. Debug builds on a physical iPhone pointed at localhost

- **Fix:** `AppConfig.apiBaseURL()` resolves in this order:
  1. The override, from the `-eddy-api-base-url <url>` launch argument or `EDDY_API_BASE_URL`.
  2. `http://localhost:8787` for a Debug Simulator build (`#if targetEnvironment(simulator)`).
  3. `https://api.eddy.au` for everything else.
- The `API_BASE_URL` xcconfig setting and the `EddyAPIBaseURL` Info.plist key were removed.
- The dev sign-in button now needs Debug and the Simulator (`AppConfig.showsDevSignIn`).
- Contracts §10 was updated to match.
- **Tests:** `AppConfigTests`, 4 tests for the resolution order, overrides and dev sign-in gating.
- **Commit:** `fix(ios): use the real API on a physical iPhone in Debug builds`.

### 5. iOS default settings differed from the server's

- **Fix:** `UserSettings.defaultPlates` and `defaultBands` now equal `DEFAULT_PLATES` and `DEFAULT_BANDS`
  in `backend/src/auth/users.ts`. Plates are per side: 25×2, then one each of 20, 15, 10, 5, 2.5 and 1.25.
  Bands use the Rogue ratings 4/8/14/18/29/43 kg. The scalar defaults already matched migration 0001.
- The old iOS plates (25×4 per side) were also wrong for `PlateCalculator`, which reads `count` per side.
- **Test:** `SettingsModelTests.defaultsMatchTheServersFirstSignInRow` compares every column of the
  local default row with the server's first-sign-in row. It also checks the fallback values in `apply`.
- **Commit:** `fix(ios): match default user settings to the server's first-sign-in row`.

### 6. Rejected rows were re-sent on every sync

- **Fix:** when a pushed row is rejected and was not edited during the request:
  - Its `needsSync` is cleared.
  - A local-only `RejectedChange` model records `table/id`, the reason and the time.
- The row stays on the device. Editing it (`touch`) queues it again. An accepted push deletes the entry,
  and a repeat rejection updates it.
- Sign-out wipes these entries.
- Settings shows "Rejected by server: N", with a footer, when N > 0.
- **Tests:**
  - `SyncEngineTests.rejectedRowsAreKeptLocallyButNotResentUntilEdited` replaces
    `rejectedRowsStayInOutbox`.
  - `signOutWipeClearsRejections`.
- **Commit:** `fix(ios): stop re-sending rows the server rejected`.

### 7. A workout finished during an in-flight sync waited for the next sync

- **Fix:** `SyncEngine.sync(afterLocalChange: true)` sets a follow-up flag when a run is in flight. The
  in-flight task loops until no follow-up is pending, and joined callers get the merged report.
- `inFlight` is cleared in the same main-actor step as the last flag check, so no request is lost.
- `AppModel.finishActiveWorkout()` uses it.
- **Tests:**
  - `SyncEngineTests.changeMadeDuringAnInFlightSyncQueuesAFollowUpRun` uses a gated fake API. It got
    1 request instead of 2 before the fix.
  - `plainSyncDuringAnInFlightSyncJoinsIt`.
- **Commit:** `fix(ios): queue a follow-up sync when a workout finishes during a sync`.

### 8. A lost refresh response could sign the user out

- **Fix:** `APIClient.sessionIsDead` is now true only in these cases:
  - A 401 response.
  - A response with code `invalid_grant`.
  - No stored refresh token.
- Every other failure keeps the tokens: 400, 403, 429, 5xx, timeouts, a lost connection, and a 200
  refresh body that does not decode (for example a captive portal). Before the fix, 400 and 403 signed
  out, and so did an undecodable 200, because the non-`APIError` path cleared the tokens.
- **Tests:**
  - `APIClientTests.refreshFailureThatIsNotARejectionKeepsSession`, 9 cases. 4 of them failed before
    the fix.
  - `explicitRefreshRejectionSignsOut`, 401 and 400 `invalid_grant`.
- **Commit:** `fix(ios): sign out only when the server rejects the refresh token`.
- **Still open:** the server has no grace period for refresh-token rotation. If a refresh succeeds on the
  server but the client never stores the new token, the next refresh returns 401. That is still an
  explicit rejection, so it still signs out. Local data is kept.

### Final test results (after follow-up fixes)

- **Backend:** 129 tests passed (17 files).
- **Data:** 40 tests passed.
- **Typecheck:** clean.
- **iOS:** `xcodebuild test`: TEST SUCCEEDED. 150 unit tests in 35 suites and the live-workout
  XCUITest passed.
