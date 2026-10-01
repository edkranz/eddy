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
