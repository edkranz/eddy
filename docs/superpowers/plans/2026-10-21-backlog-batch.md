# Backlog Batch Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close the 18 open issues on `edkranz/eddy` in one branch and one PR, moving what the coach keeps in free-text `coach_notes` into structured data with deterministic checks.

| Issue | Short title (use in commits) |
|---|---|
| #16 | Max test reminders |
| #20 | Sticky titles |
| #26 | GTG card gap |
| #27 | Strava visibility |
| #28 | Back extension warning |
| #29 | Equipment model |
| #30 | Loaded holds |
| #31 | next_target rep range |
| #32 | Compact history |
| #33 | Edit a started plan |
| #34 | Training time per weekday |
| #35 | Coach notes safety |
| #36 | Skill §6 |
| #37 | Weekly schedule |
| #38 | Per-exercise rules |
| #39 | Exercise preferences |
| #40 | Limitations and coach tasks |
| #41 | Exclude from trends |

**Architecture:**
- **One synced per-exercise settings table** (`user_exercise_settings`) feeds the engine for:
  - rep range and load step
  - ignore next_target and suppressed codes
  - avoid/prefer
  - the lift max-test interval
- **Server-only coach tables** for the weekly schedule, limitations and coach tasks, managed over MCP and read-only in the app.
- **Equipment** gains vocabulary and alternative sets, and the catalogue stops using `other`.
- **Coach notes** get a server cap and a lint, and every coach instruction surface is rewritten around "structured first".

**Tech Stack:**
- **iOS:** iOS 26, Swift 6 strict concurrency, SwiftUI, SwiftData, Swift Testing + XCTest/XCUITest.
- **Backend:** Cloudflare Workers + Hono + D1, zod, Vitest 3 + `@cloudflare/vitest-pool-workers`, `@modelcontextprotocol/sdk`.
- **Data:** the `data/` package builds the catalogue (`reference.json`, `backend/seed/reference.sql`).

**Spec:** [docs/superpowers/specs/2026-10-21-backlog-batch-design.md](../specs/2026-10-21-backlog-batch-design.md) (section numbers below are the spec's). **Binding contracts:** [00-contracts.md](./00-contracts.md).

## Global Constraints

- **Branch and PR.** One branch (`claude/backlog-issues-940e2e`, spec already committed) and **one PR**.
  - It closes #16, #26, #27, #28, #29, #30, #31, #32, #33, #34, #35, #36, #37, #38, #39, #40 and #41.
  - It says "Refs #20 - Sticky titles: verify on an iOS 27 device".
- **Issue references** in commit messages and the PR body: the first mention of an issue carries its short title, e.g. `(#41 - Exclude from trends)`. A bare `(#41)` is not allowed.
- **Backend tests:** `pnpm -C backend exec vitest run test/<file>`. Typecheck with `pnpm -C backend typecheck`, which also checks `embed-docs`.
  - esbuild doesn't type-check, so a missing export fails at runtime as `TypeError: (0 , x) is not a function`.
- **Data:** `pnpm -C data test` and `pnpm -C data typecheck`.
  - Rebuild the catalogue with `pnpm -C data fetch-sources && pnpm -C data build`. Sources are gitignored, and the fetch needs the network.
  - `pnpm -C data emit-sql` rebuilds the SQL from the committed JSON.
- **iOS tests:** `ios/scripts/test.sh [Target/Suite[/test] ...]`. It runs `check-design.sh`, then `xcodegen`, then `xcodebuild test` on iPhone 17 Pro, iOS 26.2. The log goes to `$TMPDIR/eddy-test.log`. New files are picked up by xcodegen.
- **UI test launch arguments:** `-eddy-ui-testing`, `-eddy-demo-data`, `-eddy-appearance book|light|dark`. Use `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryXL` for large text.
- **Migrations, in this order** (after main's deployed `0024_strava_visibility.sql`):
  - `0025_exercise_settings.sql`
  - `0026_equipment_alternatives.sql`
  - `0027_workout_exercise_trends_notes.sql`
  - `0028_plan_doc_rev.sql`
  - `0029_load_increments.sql`
  - `0030_coach_structures.sql`

  Each starts with a header comment saying why.
- **Sync contract 5 → 6.**
  - The server treats a missing `doc_rev` as 0.
  - New synced columns have defaults, and an omitted column keeps the stored value.
  - Regenerate the fixtures with `pnpm -C backend sync-tables:export`.
- **Query budget.** The snapshot path stays at or under `SNAPSHOT_QUERY_BUDGET = 40` (`backend/test/snapshots.test.ts`).
- **Values fixed by the spec:**
  - Exercise max-test interval: 7-56, null = off.
  - Weekend reminder: Saturday 09:00 local, setting default **on**.
  - Strava visibility: `feed | hidden | off`, default `feed`, kinds `strength | mobility | max_test | gtg` (main's deployed
    `0024_strava_visibility.sql` and max-test kind were adopted at the merge; spec §5).
  - Loaded-hold default cap: 45 s. Reset to the template `hold_s`, else 75% of the cap rounded to 5 s. Hold step +2 s.
  - Suppressible codes: `equipment_missing`, `e1rm_stall`, `rir_drift`, `no_deload_8w`.
  - `reason` (≤300 chars) is required when `ignore_next_target` or `suppress_warnings` is set.
  - `coach_notes` max is 3,000 characters on write.
  - Limitation `area` ≤80, `rule` ≤300. Task `title` ≤200, `condition`/`outcome` ≤300. Schedule `note` ≤200.
  - New equipment: `squat_rack`, `box`, `back_extension_bench`, `ghd`, `landmine`, `sled`, `trap_bar`, `suspension_trainer`.
  - New warning codes: `avoided_exercise`, `limitation`.
- **Design.** Grey Ledger rules apply. Toolbar items live only in `ios/Eddy/Core/Design/EddyTopBar.swift`, and `ios/scripts/check-design.sh` passes.
- **Old app builds keep working.** New request fields are optional, and new warning codes decode as strings on iOS (`PlannedWorkout.swift:10`).

## Review Focus

1. **A stale phone push must not undo a coach edit.** A phone that started a plan before pulling the coach's new doc pushes `status: started` with `doc_rev` 0. The server keeps the revised doc. Pinned in K1 `keeps a newer doc when a push carries an older doc_rev`.
2. **Existing profiles must not explode with warnings for ordinary lifts.** Barbell squat and bench on a profile without `squat_rack` don't warn. Pinned in E3 `does not require squat_rack for barbell squat or bench`.
3. **Notes over the new cap must still read, and the error must say where things go.** Pinned in N1 `reads stored notes longer than the cap; a write over 3000 fails and names the structured homes`.
4. **A suppression without a reason is rejected, and a safety code can't be suppressed.** Pinned in G1 `rejects suppress_warnings without reason` and `rejects under_recovered in suppress_warnings`.
5. **The coach-changed merge keeps everything the athlete touched, including exercises they added by hand.** Pinned in K3 `keepsTouchedAndManualExercisesAndReplacesUntouchedOnes`.

## Task order and parallelism

- **S1 first.** It owns every migration, sync registration and shared zod type.
- **Then two tracks in parallel:**
  - **Backend track**, in this worktree: E1 → E2 → E3 → G1 → G2 → G3 → F1 → I1 → J1 → K1 → L1 → M1 → D1 → C1 → N1 → N2.
  - **iOS track**, in its own git worktree, branched after S1: A1 → T1 → H1 → F2 → K2 → K3 → I2 → D2 → C2 → B1.
- The iOS track merges back before **Z** (the full test runs and the PR).
- T1 needs S1's regenerated fixtures and E1's vocabulary. E1 lands first in the backend track, then the iOS track is branched.

---

### Task S1: Schema, sync and shared types for the whole batch

**Files:**
- Create the six migrations listed in Global Constraints.
- Modify `backend/src/db/sync-tables.ts`, `backend/src/sync/service.ts` (validators), `backend/src/sync/plans.ts` (doc_rev column only; the merge rule is K1), `backend/src/account/format.ts`, `backend/src/account/tables.ts`, `backend/test/schema.test.ts`, `backend/test/sync-contract.test.ts` and `docs/superpowers/plans/00-contracts.md` (new §21).
- Create `backend/src/shared/exercise-settings.ts` and `backend/src/shared/coach.ts`.
- Regenerate `ios/EddyTests/Fixtures/sync-tables.json` and `account-export.json`.

**Interfaces:**
- **Migrations:**
  - **0025:** `user_exercise_settings(id TEXT PK, user_id, exercise_id TEXT NOT NULL, reps_min INT, reps_max INT, load_increment_kg REAL, ignore_next_target INT NOT NULL DEFAULT 0, suppress_warnings TEXT NOT NULL DEFAULT '[]', preference TEXT CHECK(preference IN ('avoid','prefer')), max_test_interval_days INT, reason TEXT, <sync columns as in user_muscle_overrides>)`, with `UNIQUE(user_id, exercise_id)`.
  - **0026:** `exercises.equipment_alternatives TEXT NOT NULL DEFAULT '[]'`.
  - **0027:** `workout_exercises.exclude_from_trends INTEGER NOT NULL DEFAULT 0` and `workout_exercises.plan_notes TEXT`.
  - **0028:** `planned_workouts.doc_rev INTEGER NOT NULL DEFAULT 0`.
  - **0029:** `user_settings.cable_increment_kg REAL` and `user_settings.machine_increment_kg REAL`, both nullable.
  - **0030** (server-only, each with `user_id`, `created_at`, `updated_at`):
    - `weekly_schedule_slots(id, user_id, weekday INT 1-7, kind TEXT CHECK IN ('strength','run','rest'), routine_id TEXT, run TEXT, start_time TEXT, note TEXT, sort INT NOT NULL DEFAULT 0)`
    - `limitations(id, user_id, area, muscle_ids TEXT NOT NULL DEFAULT '[]', exercise_ids TEXT NOT NULL DEFAULT '[]', status CHECK IN ('watch','active','resolved'), rule, started_on, resolved_on)`
    - `coach_tasks(id, user_id, title, due_on, condition, status CHECK IN ('open','done','dropped') DEFAULT 'open', outcome, done_at)`
    - Indexes on `(user_id)`.
- **`shared/exercise-settings.ts`:**
  - `SUPPRESSIBLE_CODES = ['equipment_missing','e1rm_stall','rir_drift','no_deload_8w'] as const`
  - `ExerciseSettingsRow` (zod; it requires `reason` when `ignore_next_target` is true or `suppress_warnings` is non-empty, `reps_min ≤ reps_max`, and `max_test_interval_days` in 7..56)
  - `type ExerciseSettings = { exerciseId: string; repsMin: number|null; repsMax: number|null; loadIncrementKg: number|null; ignoreNextTarget: boolean; suppressWarnings: SuppressibleCode[]; preference: 'avoid'|'prefer'|null; maxTestIntervalDays: number|null; reason: string|null }`
- **`shared/coach.ts`:** zod `WeeklySlot`, `WeeklySchedule` (`{ days: { weekday: 1..7, sessions: WeeklySlot[] }[] }`, where rest must be alone on its weekday), `Limitation`, `CoachTask`, and the length limits from Global Constraints.
- **Sync:**
  - `SYNC_TABLES` gains `user_exercise_settings`, plus the new columns on `exercises`, `workout_exercises`, `planned_workouts` and `user_settings`.
  - `ROW_VALIDATORS` validates `user_exercise_settings` with `ExerciseSettingsRow` (rejection code `invalid_exercise_settings`).
- **Account:** the three server-only tables plus `user_exercise_settings` appear in export and are deleted with the account.

- [ ] **Step 1: Write the failing tests.**
  - In `schema.test.ts`, add `user_exercise_settings` to `SYNCED` and the three server-only tables to the table list.
  - Add `sync-exercise-settings.test.ts` with these cases:
    - `accepts and pulls an exercise settings row`
    - `rejects a row that suppresses without a reason` (rejected, code `invalid_exercise_settings`)
    - `rejects under_recovered in suppress_warnings`
    - `an omitted column keeps the stored value`
  - Add `account-export.test.ts`: `exports and deletes weekly schedule, limitations, coach tasks and exercise settings`.
- [ ] **Step 2: Run the tests to confirm they fail.** `pnpm -C backend exec vitest run test/schema.test.ts test/sync-exercise-settings.test.ts test/account-export.test.ts`. Expected: FAIL (no such table).
- [ ] **Step 3: Implement.** Write the migrations, the registrations, the shared types and the validators. Add contracts §21 covering every table, column, code and value in Global Constraints.
- [ ] **Step 4: Run the tests and regenerate the fixtures.** Re-run step 2's tests, then the full `pnpm -C backend test` and `pnpm -C backend typecheck`. Then run `pnpm -C backend sync-tables:export`. Expected: all pass, and the fixture diff shows only the new table and columns.
- [ ] **Step 5: Commit.** `feat(backend): schema, sync and shared types for exercise settings, trends, plan doc_rev, load steps and coach tables (#38 - Per-exercise rules, #40 - Limitations and coach tasks)`

---

## Backend track

### Task E1: Equipment vocabulary (spec §7)

**Files:**
- Modify `data/src/vocab.ts` and `backend/src/shared/vocab.ts`.
- Modify the `search_exercises` description in `backend/src/mcp/tools/exercises.ts:16`, and `00-contracts.md` (addition 3).
- Test: `backend/test/vocab.test.ts` and `data/test/*`.

**Interfaces:**
- Produces `EQUIPMENT` with the eight new values inserted before `'other'`, in the Global Constraints order.
- `normaliseEquipment` accepts these synonyms: `power_rack`/`rack` → `squat_rack`; `step`/`plyo_box` → `box`; `hyperextension`/`45_degree_bench` → `back_extension_bench`; `glute_ham` → `ghd`; `trx`/`suspension` → `suspension_trainer`.

- [ ] **Step 1: Write the failing test.** `vocab.test.ts`: `knows the new equipment and its synonyms`, with `normaliseEquipment(['power rack','Step','TRX'])` equal to `['squat_rack','box','suspension_trainer']`.
- [ ] **Step 2: Run the test to confirm it fails.** `pnpm -C backend exec vitest run test/vocab.test.ts`. Expected: FAIL.
- [ ] **Step 3: Implement** the vocabulary and synonyms in both copies.
- [ ] **Step 4: Run the tests.** Re-run step 2, then `pnpm -C data test`. Expected: PASS.
- [ ] **Step 5: Commit.** `feat(vocab): squat rack, box, back extension bench, GHD, landmine, sled, trap bar, suspension trainer (#29 - Equipment model)`

### Task E2: Catalogue alternatives and the `other` re-tag (spec §7)

**Files:**
- Modify `data/src/validate.ts`, `data/src/emit.ts` (`EXERCISE_COLUMNS`), `data/src/versioning.ts` (content key), `data/src/transform.ts` (`FEDB_EQUIPMENT` maps nothing to `other`), and `data/curated/exercise-overrides.json` (plus `exercises-extra.json` if needed).
- Regenerate `ios/Eddy/Resources/reference.json` and `backend/seed/reference.sql`.
- Modify `backend/src/exercises/catalog.ts`, `backend/src/exercises/repo.ts` and `backend/src/engine/load.ts` (`parseEquipment`, plus alternatives).
- Test: `data/test/validate.test.ts` and `backend/test/reference-seed.test.ts`.

**Interfaces:**
- Produces `CatalogExercise.equipmentAlternatives: string[][]` (backend), and in the engine `EngineExercise.equipmentAlternatives: string[][]`.
- Overrides accept `equipment_alternatives`.

- [ ] **Step 1: Write the failing tests.**
  - `data/test/validate.test.ts`: `rejects other in a catalogue exercise` and `rejects an unknown item inside equipment_alternatives`.
  - `reference-seed.test.ts`: `no seeded exercise uses other`.
  - `reference-seed.test.ts`: `curated alternatives`, which asserts these rows:
    - `standing-calf-raises` → `equipment ['machine']`, alternatives containing `['dumbbell','box']` and `['box']`
    - `hyperextensions-back-extensions` → `['back_extension_bench']`, alternatives `[['ghd']]`
    - `inverted-row` → alternatives including `['rings']` and `['suspension_trainer']`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Re-tag and implement.** List the 123 `other` exercises with `jq '[.exercises[]|select(.equipment|index("other"))|.id]' ios/Eddy/Resources/reference.json`. Give each one an override under spec §7's rules:
  - real kit when it needs kit;
  - `[]` when it needs none;
  - an alternative set where one exists.

  Don't add `squat_rack` to barbell squats or bench. Rebuild the catalogue, then run `pnpm -C data emit-sql` if the sources can't be fetched.
- [ ] **Step 4: Run the tests.** Re-run step 1's tests, then `pnpm -C backend test` (the seed loads in setup). Expected: PASS.
- [ ] **Step 5: Commit.** `feat(data): alternative equipment sets; the catalogue no longer uses "other" (#29 - Equipment model, #28 - Back extension warning)`

### Task E3: Doable-with-profile everywhere (spec §7)

**Files:**
- Create `backend/src/exercises/doable.ts`.
- Modify `backend/src/engine/validate-plan.ts` (`ALWAYS_AVAILABLE`, `equipmentMissingRule`), `backend/src/exercises/substitutes.ts`, `backend/src/exercises/search.ts` and `backend/src/mcp/tools/exercises.ts`.
- Test: `backend/test/plan-validate.test.ts`, `backend/test/substitutes.test.ts` and `backend/test/exercise-search.test.ts`.

**Interfaces:**
- Produces `isDoable(ex: { equipment: readonly string[]; equipmentAlternatives: readonly string[][] }, available: ReadonlySet<string>): boolean` and `missingFor(ex, available): string[]` (the primary set's missing items).
- `PlanExercise` gains `equipmentAlternatives`.
- `SearchQuery.equipmentProfile?: string` (id or name, resolved with `resolveEquipmentProfile`).
- `create_custom_exercise` and `update_custom_exercise` (`backend/src/exercises/custom.ts`, `backend/src/mcp/tools/custom-exercises.ts`) accept `equipment_alternatives: string[][]`. Each set goes through `normaliseEquipment`.

- [ ] **Step 1: Write the failing tests.** Add `custom exercise stores normalised equipment_alternatives` to `mcp-custom-exercise-tools.test.ts`. In `plan-validate.test.ts`, flip "never flags the catch-all equipment 'other'" to `flags other when the profile lacks it`. Add:
  - `warns for back extensions on a Gym without back_extension_bench or ghd`. The message contains `"back_extension_bench (or ghd)"`.
  - `no warning when an alternative set is available` (standing calf raise on a profile with `dumbbell` and `box`).
  - `does not require squat_rack for barbell squat or bench`.

  Add `substitutes agree with the validator on alternatives`, and in search, `filters by equipment_profile`.
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
  - `ALWAYS_AVAILABLE` keeps only the bodyweight spellings.
  - The rule message is `"<profile> has no <items>[ (or <alt items joined ' / '>)]. Add it to the profile if the gym has one, or pick another exercise."`
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `fix(engine): equipment_missing honours alternatives and no longer treats "other" as always there; search filters by profile (#28 - Back extension warning, #29 - Equipment model)`

### Task G1: Exercise settings service and MCP tools (spec §9, §10)

**Files:**
- Create `backend/src/exercises/settings.ts` and `backend/src/mcp/tools/exercise-settings.ts`.
- Register the new tool file in `backend/src/mcp/registry.ts` (or wherever the tools are registered).
- Test: `backend/test/mcp-exercise-settings.test.ts`.

**Interfaces:**
- Consumes S1's `ExerciseSettingsRow`.
- Produces:
  - `listExerciseSettings(db, userId, exerciseId?): Promise<ExerciseSettings[]>`
  - `setExerciseSettings(db, userId, input, now): Promise<ExerciseSettings | null>` (an upsert; null fields clear; a row with only defaults left is soft-deleted; returns null when deleted)
  - `loadExerciseSettingsMap(db, userId): Promise<Map<string, ExerciseSettings>>` (one query, for the engine loader)
- MCP: `get_exercise_settings({ exercise_id? })` and `set_exercise_settings({ exercise_id, reps_min?, reps_max?, load_increment_kg?, ignore_next_target?, suppress_warnings?, preference?, max_test_interval_days?, reason? })`.
  - The `exercise_id` must exist (catalogue or the user's custom exercise).
  - The description says: "an ignore or suppress needs the athlete's confirmation and a reason naming why".

- [ ] **Step 1: Write the failing tests.**
  - `sets and reads a rep range and load step`
  - `rejects suppress_warnings without reason`
  - `rejects under_recovered in suppress_warnings`
  - `clearing every field deletes the row`
  - `unknown exercise_id is a 400 with a did-you-mean`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.** Follow `settings/muscles.ts` and `mcp/tools/muscles.ts` for the style.
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(mcp): get and set per-exercise settings (#38 - Per-exercise rules, #39 - Exercise preferences)`

### Task G2: next_target uses the plan's rep range, real load steps and exercise settings (spec §9)

**Files:**
- Modify `backend/src/engine/load.ts` (plan doc sources, exercise settings and increments into `EngineInput`) and `backend/src/engine/types.ts` (`PlateInventory` gains `cableIncrementKg?` and `machineIncrementKg?`; `EngineInput.exerciseSettings: Map<string, ExerciseSettings>`).
- Modify `backend/src/engine/template-targets.ts`, `backend/src/engine/progression.ts` (`repRange`, `loadGrid`), `backend/src/engine/state.ts` and `backend/src/shared/training-state.ts`.
- Modify `backend/src/settings/service.ts` and `backend/src/mcp/tools/settings.ts` (the two increments).
- Tests: `backend/src/engine/__fixtures__/progression.json`, `backend/test/engine/progression.test.ts`, `backend/test/engine/template-targets.test.ts`, `backend/test/engine-load.test.ts` (or the existing load test) and `backend/test/snapshots.test.ts`.

**Interfaces:**
- `NextTarget` gains `rep_range_source: 'exercise_setting'|'template'|'default'`.
- `ExerciseNext` gains `next_target_note?: string` and `suppressed?: { code: string; reason: string }[]`.
- `nextTarget(ex, sessions, template, inv, settings?: ExerciseSettings)`.
- `loadGrid(ex, inv, settings?)` uses this precedence:
  1. `settings.loadIncrementKg`
  2. cable → `inv.cableIncrementKg ?? 2.5`
  3. machine → `inv.machineIncrementKg ?? 2.5`
  4. ez_bar → barbell's plate step
  5. otherwise as today
- `UpdateSettingsInput` gains `cable_increment_kg` and `machine_increment_kg` (`z.number().positive().max(20).nullable()`).

- [ ] **Step 1: Write the failing tests.** Add these progression fixture cases:
  - `plan rep range 8-12 holds at 30x10 (no increase)`
  - `cable at 20 kg with a 5 kg stack goes to 25`
  - `exercise load step 2 kg overrides the dumbbell step`
  - `exercise setting rep range beats the template`
  - `ignore_next_target gives null with the reason as note`
  - `ez_bar uses the plate step`

  In `template-targets`/load: `a workout started from a plan feeds its doc's reps_min/reps_max`. In `snapshots.test.ts`, the existing budget assertion still passes.
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.** The loader collects `planned_workout_id`s from the window's workouts and reads their docs in one `IN (...)` query next to `loadRoutineDocs`. The newest source containing the exercise wins.
- [ ] **Step 4: Run the tests to confirm they pass.** Also run `snapshots.test.ts` and `pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.** `fix(engine): next_target reads the plan's rep range and rounds to real load steps; cable and machine steps; per-exercise overrides (#31 - next_target rep range, #38 - Per-exercise rules)`

### Task G3: Suppression and the avoided_exercise warning (spec §9, §10)

**Files:**
- Modify `backend/src/shared/plans.ts` (`WarningCode` gains `avoided_exercise` and `limitation`; `Warning` gains `projected_at?: string` and `time_source?: string` for L1), `backend/src/engine/validate-plan.ts` (`PLAN_RULES` gains `avoidedExerciseRule`, then a final suppression filter), `backend/src/plans/validation-service.ts`, `backend/src/engine/state.ts` (deload reasons filtered, `suppressed` listed), `backend/src/exercises/search.ts`, `backend/src/exercises/substitutes.ts` and `backend/src/mcp/tools/exercises.ts`.
- Tests: `backend/test/engine-validate-plan.test.ts`, `backend/test/engine/state.test.ts`, `backend/test/exercise-search.test.ts` and `backend/test/substitutes.test.ts`.

**Interfaces:**
- `ValidateContext.exerciseSettings?: Map<string, ExerciseSettings>`.
- `SearchQuery.includeAvoided?: boolean`. `SearchHit.preference: 'avoid'|'prefer'|null`.
- The MCP `search_exercises` takes `include_avoided`.

- [ ] **Step 1: Write the failing tests.**
  - `suppresses equipment_missing for that exercise only`
  - `never suppresses under_recovered even if stored`
  - `warns avoided_exercise for each avoided item`
  - `drops e1rm_stall from deload reasons and lists it under suppressed`
  - `search leaves avoided out unless include_avoided, ranks preferred first in its tier`
  - `substitutes skip avoided`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.** The preferred boost goes inside `rankExercises` as a tie-break before the history count. Update the shared search fixture `data/test-fixtures/exercise-search.json` with a preference case.
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(engine): per-exercise warning suppression with reasons; avoided exercises warn and leave search (#38 - Per-exercise rules, #39 - Exercise preferences)`

### Task F1: Loaded holds progression and descriptions (spec §8)

**Files:**
- Modify `backend/src/shared/template-doc.ts` (`TemplateSet.hold_s_max?: number` ≤36000, `TemplateSet.max_test?: boolean`, used by D1), `backend/src/engine/template-targets.ts` (`holdSMax`), `backend/src/engine/progression.ts:143-153`, `backend/src/mcp/doc-help.ts`, `backend/src/mcp/tools/workouts.ts`, `backend/src/mcp/tools/custom-exercises.ts` and `backend/src/strava/activity.ts:84-86,186-189`.
- Tests: `progression.json` and `backend/test/strava-activity.test.ts` (or the existing activity test).

**Interfaces:**
- `TemplateTarget.holdSMax?: number`.
- `LOADED_HOLD_CAP_S = 45` and `HOLD_STEP_S = 2` (existing).

- [ ] **Step 1: Write the failing tests.** Fixture cases:
  - `loaded hold_per_side below cap adds 2 s and keeps 16 kg`
  - `loaded hold at the 45 s cap increases load and resets to 35 s`
  - `template hold_s 30 / hold_s_max 45 resets to 30`
  - `bodyweight hold unchanged`

  Strava: `a weighted hold sends its weight`.
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.** A hold is loaded when any latest working set has `weightKg > 0` or the exercise has equipment. The load step comes from `loadGrid`. The descriptions say `weight_kg` on hold, hold_per_side and distance_duration sets is shown and recorded in the app.
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(engine): loaded holds add time to a cap, then load (#30 - Loaded holds)`

### Task I1: Exclude from trends (spec §11)

**Files:**
- Modify `backend/src/engine/load.ts` (the SetRow `excludeFromTrends`), `backend/src/engine/types.ts` (`EngineSet.excludeFromTrends?: boolean`), `backend/src/engine/state.ts:51-75` (filter before sessions → e1RM/deload/next_target only), `backend/src/exercises/progress-service.ts`, `backend/src/workouts/history.ts` (flag out) and `backend/src/mcp/tools/workouts.ts` (new tool).
- Create `backend/src/workouts/trends.ts`.
- Tests: `backend/test/trend-exclusion.test.ts` and `backend/test/engine/state.test.ts`.

**Interfaces:**
- Produces `setTrendExclusion(db, userId, input: { workout_exercise_ids?: string[]; exercise_id?: string; from?: string; to?: string; exclude: boolean }, now): Promise<{ updated: number }>`. It needs either ids, or `exercise_id` with an optional date range in the user's zone. It bumps the sync `updated_at`.
- MCP `set_trend_exclusion`.

- [ ] **Step 1: Write the failing tests.**
  - `an excluded session does not move next_target or e1rm_trend`
  - `excluded sets still count in weekly_hard_sets and recovery`
  - `progress skips excluded entries`
  - `exclude by exercise and date range updates only those rows`
  - `history shows excluded: true`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat: leave a logged exercise out of trends (#41 - Exclude from trends)`

### Task J1: Compact workout history (spec §12)

**Files:**
- Modify `backend/src/workouts/history.ts` and `backend/src/mcp/tools/history.ts`.
- Create `backend/src/workouts/history-summary.ts`.
- Test: `backend/test/history-summary.test.ts`.

**Interfaces:**
- Produces `summarizeHistory(workouts: HistoryWorkout[], planItemNotes: Map<string, Map<string, string>>): SummaryWorkout[]` (pure).
- `SummaryWorkout = { id, date, name, source, notes?, exercises: { workout_exercise_id, exercise_id, name, sets: string, notes?, excluded?: true, warmups?: number }[] }`.
- `HistoryExercise` gains `plan_notes` (from the column) and `excluded`.
- In full mode `omitNulls` drops null and undefined keys recursively.

The set string format:
- weight × reps is `30x10`;
- a bodyweight set is `10`;
- added load is `+10x5`;
- assistance is `-20x5`;
- a hold is `45s`;
- a loaded hold is `16kg 40s`;
- per side is `L 10 / R 9`;
- distance and duration is `400m 2:30`;
- RIR is appended as ` @2`;
- sets are joined with `, `;
- identical consecutive sets are compressed as `3×30x10 @2`.

- [ ] **Step 1: Write the failing tests.**
  - `formats each tracking type`
  - `compresses identical sets`
  - `drops notes equal to the linked plan item's notes`
  - `keeps athlete notes`
  - `nine workouts over 14 days summarise under 12000 characters` (use a fixture built from the issue's shape: 9 workouts × 6 exercises × 4 sets with plan notes)
  - `full mode omits nulls`
  - `default format is summary`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.** Plan item notes are read in one query for the linked `planned_workout_id`s.
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(mcp): get_workout_history summary format, no nulls, no echoed plan cues (#32 - Compact history)`

### Task K1: Doc edits on a started plan, and a sync merge that keeps them (spec §13)

**Files:**
- Modify `backend/src/plans/service.ts:320-380` (the lock matrix and the `doc_rev` bump), `backend/src/sync/plans.ts` (the merge), `backend/src/shared/plans.ts` (`PlannedWorkoutDto.doc_rev`), `backend/src/mcp/tools/plans.ts:53` (description) and `backend/src/mcp/instructions.ts:10` (the lock line).
- Tests: `backend/test/planned-service.test.ts` and `backend/test/sync-plans.test.ts`.

**Interfaces:**
- On a `started` plan, `updatePlannedWorkout` allows `doc` (and `name`, `rationale`). It rejects date, kind, status, equipment profile and variant changes with the existing 409 text.
- A `done` plan is fully locked.
- Every doc change sets `doc_rev = doc_rev + 1`.
- The result gains `note: "The app applies this to exercises with no logged sets; exercises already started keep what was logged."` when the plan is started.

- [ ] **Step 1: Write the failing tests.**
  - `a started plan accepts a doc change and bumps doc_rev`
  - `a started plan still rejects a date change`
  - `a done plan rejects a doc change`
  - `keeps a newer doc when a push carries an older doc_rev` (the push's status `done` is applied, and the doc and doc_rev stay the server's)
  - `a push without doc_rev counts as 0`
  - `a push with an equal or higher doc_rev updates the doc`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(plans): the coach can change a started plan's untouched exercises; sync keeps the newer doc (#33 - Edit a started plan)`

### Task L1: Weekly schedule and the time fallback (spec §14)

**Files:**
- Create `backend/src/coach/schedule.ts` and `backend/src/mcp/tools/coach.ts` (shared with M1).
- Modify `backend/src/plans/settings.ts` (`PlanSettings.slotTime(date, kind): { time: string; source: 'weekly_schedule'|'preferred_training_time' }`), `backend/src/plans/validation-service.ts:69,79,136,150`, `backend/src/engine/validate-plan.ts:93-95` and `backend/src/engine/run-spacing.ts:38,56` (message and fields), `backend/src/plans/service.ts` (`start_time_suggestion`), `backend/src/mcp/tools/training.ts` (`weekly_schedule`) and `backend/src/mcp/tools/settings.ts` (`get_settings`).
- Test: `backend/test/weekly-schedule.test.ts`.

**Interfaces:**
- Produces:
  - `getWeeklySchedule(db, userId): Promise<WeeklySchedule>`
  - `setWeeklySchedule(db, userId, input: WeeklySchedule, now): Promise<WeeklySchedule>` (replaces the whole week in one batch; validates routine ids, `RunFields` and `StartTime`; rest alone, else 400 `rest_conflict`)
- MCP `set_weekly_schedule`.
- Warnings that depend on a time (`under_recovered`, `run_leg_spacing`, `gtg_fatigue`) carry `projected_at` (local HH:MM) and `time_source` (`start_time` | `weekly_schedule` | `preferred_training_time`). Their message names the source: `"at 18:00 (weekly schedule)"`.

- [ ] **Step 1: Write the failing tests.**
  - `replaces the week and reads it back`
  - `rejects rest with another session on the same weekday`
  - `rejects an unknown routine_id`
  - `an untimed Tuesday plan is projected at the schedule's 18:00, not 07:00`
  - `a plan with start_time ignores the schedule`
  - `warnings carry projected_at and time_source`
  - `create returns start_time_suggestion when the schedule has a time`
  - `get_training_state returns weekly_schedule`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(coach): a weekly schedule with per-weekday times drives recovery checks for untimed plans (#37 - Weekly schedule, #34 - Training time per weekday)`

### Task M1: Limitations, coach tasks and `GET /v1/coach` (spec §15)

**Files:**
- Create `backend/src/coach/limitations.ts`, `backend/src/coach/tasks.ts` and `backend/src/coach/routes.ts` (mounted in `backend/src/app.ts`).
- Create `backend/src/engine/limitation-rule.ts` and add it to `PLAN_RULES`.
- Modify `backend/src/mcp/tools/coach.ts` and `backend/src/mcp/tools/training.ts`.
- Test: `backend/test/coach-structures.test.ts`.

**Interfaces:**
- Produces:
  - `upsertLimitation(db, userId, input, now)`, `deleteLimitation`, `listLimitations(db, userId, { includeResolved })`
  - `upsertCoachTask`, `deleteCoachTask`, `listOpenCoachTasks(db, userId, todayLocal): (CoachTask & { due: boolean })[]` (due first, then by `due_on`)
- `ValidateContext.limitations?: Limitation[]`. The `limitation` warning fires for an `active` limitation on every exercise listed, or whose primary muscles meet `muscle_ids`. The message is `"<exercise> conflicts with the active limitation <area>: <rule>"`.
- MCP: `upsert_limitation`, `delete_limitation`, `upsert_coach_task`, `delete_coach_task`.
- `get_training_state` gains `limitations` (not resolved) and `coach_tasks` (open).
- `GET /v1/coach` returns `{ weekly_schedule, limitations, coach_tasks, coach_notes }` (auth required).

- [ ] **Step 1: Write the failing tests.**
  - `an active lower-back limitation warns on a deadlift and not on a curl`
  - `a watch limitation does not warn`
  - `a task due today is due: true and listed first`
  - `a task needs due_on or condition`
  - `resolved limitations are left out of training state`
  - `GET /v1/coach returns all four`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(coach): structured limitations that plans respect, and dated coach tasks (#40 - Limitations and coach tasks)`

### Task D1: Lift max tests in training state (spec §6)

**Files:**
- Create `backend/src/engine/max-tests.ts`.
- Modify `backend/src/engine/state.ts`, `backend/src/shared/training-state.ts` and `backend/src/engine/load.ts` (`isMaxTest` already loaded; confirm).
- Test: `backend/test/engine/max-tests.test.ts`.

**Interfaces:**
- Produces `maxTestsState(settings: Map<string, ExerciseSettings>, sets: EngineSet[], now: number): MaxTestEntry[]`.
- `MaxTestEntry = { exercise_id, interval_days, last_tested_at: string|null, last: { weight_kg: number|null, reps: number, e1rm: number|null } | null, due: boolean }`.
- `TrainingState.max_tests: MaxTestEntry[]`. The shared schema has a default of `[]`, so the iOS decoder tolerates it.

- [ ] **Step 1: Write the failing tests.**
  - `opted-in squat never tested is due`
  - `tested 10 days ago with a 14-day interval is not due`
  - `tested 15 days ago is due`
  - `not opted in is absent`
  - `last carries weight, reps and e1rm of the newest max-test set`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(engine): max-test due for lifts the athlete opts into (#16 - Max test reminders)`

### Task C1: Strava visibility per kind (spec §5)

> **Merged with main's #27 (2026-10-22).** Main deployed its own #27 first: `0024_strava_visibility.sql` (`hide_from_home`
> and `hidden` on both outboxes), `visibility.ts` (`visibilityFor`, kinds `strength | mobility | max_test | gtg`) and
> `hideActivity`. The merge keeps those and this task's retry and never-hide-others logic; `stravaVisibility` and
> `updateActivity` below are gone, a failed hide records `hidden` = `failed` with `last_error` `hide failed: …`, and a
> GTG day turned off is queued and skipped (`gtg_off`) as main does, not left unqueued. See spec §5.

**Files:**
- Modify `backend/src/strava/api.ts` (`updateActivity(token, id, { hide_from_home })`, PUT `/activities/{id}`), `backend/src/strava/connection.ts` (`stravaVisibility(prefs): Record<'strength'|'mobility'|'gtg', 'feed'|'hidden'|'off'>`), `backend/src/strava/uploads.ts` (enqueue and `sendOne`: `off` skips; after `settle`, `hidden` calls `updateActivity`; failure records `hide_failed`) and `backend/src/mcp/tools/settings.ts` (description).
- Test: `backend/test/strava-visibility.test.ts`.

**Interfaces:**
- The upload kind of a workout is `sportType(exercises) === 'Workout' ? 'mobility' : 'strength'`. A GTG day is `gtg`.

- [ ] **Step 1: Write the failing tests.**
  - `hidden strength upload calls PUT hide_from_home true after settle`
  - `feed makes no PUT`
  - `off for gtg enqueues no GTG day`
  - `mobility off skips a stretch-only workout but uploads strength`
  - `a failed hide does not re-upload`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.** Use the existing fake Strava gateway in the tests. Keep the subrequest and query budgets (the existing E6-style assertions still pass).
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(strava): choose feed, hidden or off per kind of upload (#27 - Strava visibility)`

### Task N1: Coach notes cap and lint (spec §16)

**Files:**
- Create `backend/src/settings/coach-notes-lint.ts`.
- Modify `backend/src/settings/preferences.ts` (cap 3000 on write), `backend/src/settings/service.ts` (`update_settings` preferences path), `backend/src/mcp/tools/preferences.ts` and `backend/src/mcp/docs.ts` (`get_planning_instructions` adds `coach_notes_length` and the lint result).
- Test: `backend/test/coach-notes.test.ts`.

**Interfaces:**
- Produces `lintCoachNotes(text: string): { line: number; text: string; home: string }[]`. Patterns and homes:
  - load with reps (`\d+(\.\d+)?\s?kg\b.*\b\d+\s?[x×]\s?\d+`, or `\d+\s?[x×]\s?\d+` with kg anywhere on the line) → "workout history and next_target"
  - `ignore\b.*\b(warning|next_target|equipment_missing|e1rm_stall)` → "set_exercise_settings (with a reason)"
  - `^\s*[-*]?\s*\**(Mon|Tue|Wed|Thu|Fri|Sat|Sun)[a-z]*\b[^:]*:` → "set_weekly_schedule"
  - `\b(gym|park|home)\b.*\b(has no|has a|no )\b` → "equipment profiles"
  - `\b(injur|sore|tweak|strain|pain)\w*` → "upsert_limitation"
  - `\b(retest|re-test|check again|revisit)\b.*\b(\d{1,2} \w{3}|\d{4}-\d{2}-\d{2}|next week)` → "upsert_coach_task"
- `COACH_NOTES_MAX = 3000`.

- [ ] **Step 1: Write the failing tests.**
  - `reads stored notes longer than the cap; a write over 3000 fails and names the structured homes` (the error message contains `set_exercise_settings`, `set_weekly_schedule`, `upsert_limitation` and `equipment profiles`)
  - `lint flags each pattern with its home` (one line per pattern)
  - `lint passes the lean sample in docs/coach/coach-notes-initial.md` (zero warnings; written in N2, so this test is added in N2 if N2 runs later; otherwise inline the sample)
  - `set_training_preferences returns coach_notes_warnings`
  - `get_planning_instructions includes coach_notes_length and warnings`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(settings): coach_notes capped at 3,000 characters and linted for structured data (#35 - Coach notes safety, #36 - Skill §6)`

### Task N2: Coach instructions, skill, routine prompt and docs (spec §16)

**Files:**
- Modify `backend/src/mcp/instructions.ts`, `backend/src/mcp/morning-plan.ts`, `skills/eddy-coach/SKILL.md`, `docs/coach/scheduled-prompt.md`, `docs/coach/coach-notes-initial.md`, `docs/claude-setup.md` (the routine prompt block) and `backend/src/agent-setup/content.ts` (only if it repeats the old rules; then run `pnpm -C backend agent-setup:export`).
- Tests: `backend/test/mcp-docs.test.ts` (or the existing instructions test) and `coach-notes.test.ts` (the lean-sample case).

**Content requirements:**
- **The principle sentence**, verbatim in `instructions.ts`, `morning-plan.ts` and SKILL.md: "Structured data first: if Eddy has a field or a check for it, put it there. coach_notes holds only judgement that has no field and no check."
- **The "Where things live" table** (spec §16) in SKILL.md and `morning-plan.ts`.
- **`morning-plan.ts`:**
  - drop "they override the generic rules below";
  - steps read `weekly_schedule`, `exercise_settings`, `limitations`, `coach_tasks` and `max_tests`;
  - step 5 uses `get_workout_history` with the summary format;
  - step 2's started-plan rule follows K1;
  - a final step: "check coach_notes against settings and structured data, fix mismatches; keep coach_notes under 3,000 characters; never write equipment facts, ignore rules, loads or reps into it; file report_bug kind feature for missing structure".
- **SKILL.md:**
  - §1 reads the new structures and checks notes against them (#35 d).
  - §4 uses the schedule's time.
  - §5:
    - template changes go to `set_weekly_schedule` and routines;
    - lift max tests go in as a `max_test: true` set when `max_tests[].due`;
    - improvised setups are asked about once (#35 b);
    - only ask the athlete to log a value the plan prefills (#35 c).
  - §6 is rewritten per #36 and absorbs the live routine's override paragraph:
    - a fixed-size document, about 3,000 characters;
    - replace lines, don't append;
    - no dated history;
    - delete triggers once they're resolved;
    - most days unchanged;
    - drop the "progression milestone" example.
- **`docs/coach/scheduled-prompt.md`:** "Run the eddy-coach morning check-in for today. Use the Eddy connector for everything; Strava is not used. Follow the eddy-coach skill. If it isn't available, call get_planning_instructions and follow it. Write today's session into Eddy as a planned workout, or a rest plan, so it shows on the Today screen. Reply with the short output only."
- **`coach-notes-initial.md`:** a lean sample under 3,000 characters with no lint warnings. Its prose says where the template, equipment and numbers now live.

- [ ] **Step 1: Write the failing tests.**
  - `server instructions carry the structured-first principle`
  - `planning instructions no longer say coach notes override the rules`
  - `planning instructions name weekly_schedule, exercise_settings, limitations, coach_tasks and max_tests`
  - `the lean sample has no lint warnings and is under 3000 characters`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Write the content.**
- [ ] **Step 4: Run the tests.** Re-run step 1's tests, then `pnpm -C backend typecheck`. Expected: PASS.
- [ ] **Step 5: Commit.** `docs(coach): structured data first; coach_notes is lean judgement only, in the skill, the planning instructions and the routine prompt (#35 - Coach notes safety, #36 - Skill §6)`

---

## iOS track (own worktree, branched after S1 and E1)

### Task A1: The GTG card header no longer squeezes its title (spec §3)

**Files:**
- Modify `ios/Eddy/Core/Design/EddyComponents.swift:834-853` (`EddyListHeader`) and `ios/Eddy/Features/GTG/GTGTodayCard.swift:124-174`.
- Test: `ios/EddyTests/EddyListHeaderLayoutTests.swift` (new) and `ios/EddyUITests/GTGUITests.swift`.

**Interfaces:**
- `EddyListHeader` lays out as `ViewThatFits(in: .horizontal) { HStack(title fixedSize, Spacer(minLength: 8), trailing) ; VStack(alignment: .leading, spacing: 4) { title; trailing } }`. The title never wraps.
- With exactly one program, the GTG header's over text is "Done for today", and the program row's progress text gains " · N of M planned".

- [ ] **Step 1: Write the failing tests.**
  - Unit (render with `ImageRenderer` or a hosting controller, size proposed at 393 pt width): `headerWithLongTrailingStaysUnderTwoLinesAtXL` and `headerWithLongTrailingStaysUnderTwoLinesAtXXXL`. The header height is ≤ 2 × the label line height + 4.
  - UI: `gtgCardHeaderSitsAboveTheProgramRowAtXL` (`-eddy-demo-data` at XL; the Pushups row's minY − the header's maxY < 80).
- [ ] **Step 2: Run the tests to confirm they fail.** `ios/scripts/test.sh EddyTests/EddyListHeaderLayoutTests EddyUITests/GTGUITests`
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.** Also run `EddyTests/GTGTodayCardTests`.
- [ ] **Step 5: Commit.** `fix(ios): a long section status moves under the title instead of squeezing it into a column (#26 - GTG card gap)`

### Task T1: Models, sync and vocabulary for contract 6

**Files:**
- Create `ios/Eddy/Core/Models/ExerciseSettings.swift`.
- Modify `ios/Eddy/Core/Models/Exercise.swift` (`equipmentAlternatives: [[String]]`), `WorkoutExercise.swift` (`excludeFromTrends: Bool`, `planNotes: String?`), `PlannedWorkout.swift` (`docRev: Int`), `UserSettings.swift` (`cableIncrementKg: Double?`, `machineIncrementKg: Double?`), `ModelTypes.swift` (`EquipmentCatalog` with the new items, titles and descriptions), `ios/Eddy/Core/Template/TemplateDoc.swift` (`TemplateSet.maxTest: Bool?`, `holdSMax: Int?`), `ios/Eddy/Core/Sync/SyncEngine.swift` (`contractVersion = 6`, a new table registered), `ios/Eddy/Core/API/AccountService.swift:128` (list), `ios/Eddy/Features/Settings/SettingsStore.swift:140` (default Gym includes the new items, not `other`) and the model container schema list.
- Tests: `ios/EddyTests/SyncContractTests.swift`, `EquipmentCatalogTests.swift` and `ios/EddyTests/ExerciseSettingsSyncTests.swift` (new).

**Interfaces:**
- `@Model final class ExerciseSettings { id, exerciseId, repsMin: Int?, repsMax: Int?, loadIncrementKg: Double?, ignoreNextTarget: Bool, suppressWarnings: [String], preference: ExercisePreference?, maxTestIntervalDays: Int?, reason: String?, sync fields }`, with `enum ExercisePreference: String { case avoid, prefer }`.
- `Exercise.isDoable(with available: Set<String>) -> Bool` (same rule as the backend's `isDoable`).
- Local doc edits of a plan increment `docRev`.

- [ ] **Step 1: Write the failing tests.**
  - The contract test passes against the regenerated `sync-tables.json`.
  - `exerciseSettingsRoundTripsThroughSync`
  - `catalogueHasTheNewEquipment`
  - `defaultGymIncludesNewItemsButNotOther`
  - `doableThroughAnAlternativeSet`
  - `templateSetDecodesMaxTestAndHoldSMax`
  - `localDocEditBumpsDocRev`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(ios): contract 6 models for exercise settings, alternatives, trend flags, plan notes, doc_rev and load steps (#38 - Per-exercise rules, #29 - Equipment model)`

### Task H1: Exercise page settings, avoid/prefer markers, search and substitutes (spec §9, §10, §7)

**Files:**
- Modify the exercise page (`ExercisePageView`) with a new "Your settings" section in `ios/Eddy/Features/Library/ExerciseSettingsSection.swift`.
- Modify `ios/Eddy/Features/Library/ExerciseLibraryView.swift` (marker), `ExerciseSearch.swift` (preference ranking and hiding avoided, through the shared fixture), `ios/Eddy/Features/Workout/Substitutes.swift` (`isDoable`, skip avoided) and the custom exercise editor `ExerciseEditorView.swift:40` (an "Or with…" list of alternative equipment sets).
- Tests: `ios/EddyTests/ExerciseSearchTests.swift` (shared fixture), `SubstitutesTests.swift`, `ExerciseSettingsSectionTests.swift` and `ios/EddyUITests/ExerciseSettingsUITests.swift`.

**Interfaces:**
- The section has rows:
  - Rep range (two steppers or "Default")
  - Load step (kg or "Default")
  - Avoid / Prefer / Neither (`EddyChips`)
  - Max test reminder (Off / 7…56 days)
  - Coach's switches (read-only text: "Ignores next target: <reason>", "Suppresses <codes>: <reason>", each with a Clear action)
- Writes go through a `SettingsStore`-style store, `ExerciseSettingsStore.save(_:)`.
- Clearing every field deletes the row.

- [ ] **Step 1: Write the failing tests.**
  - The search fixture preference case passes.
  - `substitutesSkipAvoidedAndHonourAlternatives`
  - `savingDefaultsDeletesTheRow`
  - UI `setAvoidFromTheExercisePageShowsTheMarkerInTheLibrary`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(ios): per-exercise settings on the exercise page; avoided and preferred exercises in the library, search and substitutes (#38 - Per-exercise rules, #39 - Exercise preferences)`

### Task F2: Weight on hold and carry sets, plan cues, and the max-test toggle (spec §8, §12, §6)

**Files:**
- Modify `ios/Eddy/Features/Workout/SetRowView.swift:19-26,194-212`, `ios/Eddy/Features/Workout/WorkoutSession.swift:133-159` (`planNotes` instead of `notes`; `isMaxTest` from `TemplateSet.maxTest`), `ios/Eddy/Features/Workout/LiveWorkoutView.swift:159-161,351,415` (plan cue above the athlete note), `ios/Eddy/Features/Workout/SetAim.swift:28` (weight target for holds), `PreviousPerformance.swift:77-83`, `WorkoutActivityController.swift:129-134`, `RoutineDraft.swift:43-44` and the set row menu (Max test toggle).
- Tests: `ios/EddyTests/SetRowInputsTests.swift` (new or existing), `WorkoutSessionTests.swift` and `ios/EddyUITests/LiveWorkoutUITests.swift`.

**Interfaces:**
- `SetTable.showsWeight(tracking:exerciseEquipment:target:previous:) -> Bool`. It's true for `weight_reps` (as today), and for hold, hold_per_side, duration and distance_duration when the equipment is non-empty, the target has a weight, or the previous set had one.

- [ ] **Step 1: Write the failing tests.**
  - `holdPerSideWithDumbbellShowsKg`
  - `bodyweightPlankHasNoKg`
  - `planNotesGoToPlanNotesNotNotes`
  - `maxTestTemplateSetStartsAsMaxTest`
  - UI `logWeightOnASuitcaseCarry` (demo data gets a Suitcase Carry custom exercise if it's missing)
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(ios): kg on loaded holds and carries; plan cues kept apart from your notes; mark a set as a max test (#30 - Loaded holds, #32 - Compact history, #16 - Max test reminders)`

### Task K2: Pull before starting a plan (spec §13)

**Files:**
- Modify `ios/Eddy/Features/Today/TodayActions.swift:51-58` and `ios/Eddy/App/AppModel+LiveWorkout.swift:118-131` (`await model.syncNow(timeout: 3)` before reading `plan.templateDoc`; it's best-effort).
- Test: `ios/EddyTests/TodayActionsTests.swift`.
- [ ] **Step 1: Write the failing test.** `startingAPlanUsesTheDocPulledJustBefore` (a fake sync that updates the plan's doc).
- [ ] **Step 2: Run the test to confirm it fails.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the test to confirm it passes.**
- [ ] **Step 5: Commit.** `feat(ios): pull before starting a planned workout (#33 - Edit a started plan)`

### Task K3: Apply a coach's change to the live workout (spec §13)

**Files:**
- Create `ios/Eddy/Features/Workout/PlanRevisionMerge.swift` (pure) and `ios/Eddy/Features/Workout/CoachChangedBanner.swift`.
- Modify `WorkoutSession.swift` (observe the linked plan's `docRev`; apply the merge), `WorkoutExercise.swift` (`fromPlan: Bool`, persisted locally; `coachChanged: Bool`, transient) and `LiveWorkoutView.swift` (marker and banner).
- Tests: `ios/EddyTests/PlanRevisionMergeTests.swift` and `ios/EddyUITests/LiveWorkoutUITests.swift`.

**Interfaces:**
- `PlanRevisionMerge.apply(live: [LiveItem], newDoc: TemplateDoc) -> [MergeStep]`.
  - `LiveItem = { id, exerciseId, fromPlan, hasCompletedSet }`.
  - `MergeStep = .keep(id) | .remove(id) | .insert(TemplateItem, at: Int, coachChanged: true)`.
  - Kept items: `hasCompletedSet || !fromPlan`.
  - Untouched plan items are removed and replaced by the new doc's items whose `exercise_id` doesn't match a kept item, in the new doc's order. Kept items keep their relative order. Inserted items go at their new-doc index among the non-kept slots.

- [ ] **Step 1: Write the failing tests.**
  - `keepsTouchedAndManualExercisesAndReplacesUntouchedOnes`
  - `noChangeWhenTheDocIsTheSame`
  - `aRemovedUntouchedExerciseGoes`
  - `aTouchedExerciseIsNeverDuplicated`
  - UI `coachChangeMidWorkoutShowsTheBannerAndMarker` (through a demo seam `-eddy-ui-plan-revision` that bumps the doc after 2 s)
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(ios): a coach's change to a started plan reaches the live workout, marked "Coach changed" (#33 - Edit a started plan)`

### Task I2: Leave out of trends in the app (spec §11)

**Files:**
- Modify the workout detail exercise menu (`ios/Eddy/Features/History/…WorkoutDetailView.swift`), `ios/Eddy/Features/History/Data/HistoryStore.swift:67-90`, `PRDetector.swift` and `LivePRDetector.swift`.
- Tests: `ios/EddyTests/TrendExclusionTests.swift` and `ios/EddyUITests/HistoryUITests.swift`.
- [ ] **Step 1: Write the failing tests.**
  - `excludedEntryIsNotInProgressOrPRs`
  - `excludedEntryStillCountsInHistoryList`
  - UI `leaveOutOfTrendsShowsTheLabel`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.** The menu item is "Leave out of trends" / "Include in trends", and the label is "Not in trends".
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(ios): leave a logged exercise out of trends (#41 - Exclude from trends)`

### Task D2: Lift max tests due on Today, and the weekend reminder (spec §6)

**Files:**
- Create `ios/Eddy/Core/Training/LiftMaxTests.swift` (the pure due rule, same as D1) and `ios/Eddy/Features/Today/MaxTestDueRow.swift` (reuse `GTGMaxTestDueRow`'s style).
- Modify the Today view (the row under the plan card), `ios/Eddy/Core/Notifications/NotificationScheduler.swift` (the weekend reminder), `ios/Eddy/Features/Notifications/…` (the "Max test reminders" toggle, default on) and the notification settings model.
- Tests: `ios/EddyTests/LiftMaxTestsTests.swift`, `ios/EddyTests/WeekendMaxTestReminderTests.swift` and `ios/EddyUITests/TodayUITests.swift`.

**Interfaces:**
- `LiftMaxTests.due(settings: [ExerciseSettings], sets: [WorkoutSet], now: Date) -> [String]` (exercise ids).
- `NotificationScheduler.weekendMaxTestRequest(dueLifts:dueGTG:plans:now:calendar:) -> UNNotificationRequest?`. It returns the request for the coming Saturday 09:00 local, or nil when nothing is due or a weekend plan already covers every due item (a `maxTest` set for lifts, or an item noted "Max test" for GTG). The identifier is `eddy.maxtest.weekend`.

- [ ] **Step 1: Write the failing tests.**
  - `dueWhenOptedInAndUntested`
  - `notDueWithinInterval`
  - `reminderIsSaturdayNineLocal`
  - `noReminderWhenAWeekendPlanCoversIt`
  - `noReminderWhenSettingOff`
  - UI `maxTestDueRowOpensTheExercise`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(ios): max-test due rows for opted-in lifts and a Saturday reminder (#16 - Max test reminders)`

### Task C2: Settings for cable and machine steps, Strava visibility, and the Coach screen (spec §9, §5, §15)

**Files:**
- Modify `ios/Eddy/Features/Settings/SettingsView.swift:102-106` (Cable step and Machine step next to Dumbbell step; "Default" when nil) and `ios/Eddy/Features/Settings/StravaSettingsSection.swift` (three pickers and the footer copy).
- Create `ios/Eddy/Features/Settings/CoachView.swift`, `ios/Eddy/Core/API/CoachService.swift` (`GET /v1/coach`) and the UI-test fake.
- Tests: `ios/EddyTests/StravaVisibilityTests.swift`, `ios/EddyTests/CoachServiceTests.swift` and `ios/EddyUITests/SettingsUITests.swift`.

**Copy:**
- Picker values: "Show in feed", "Hide from home feed", "Don't upload".
- Picker rows: "Workouts", "Mobility and stretching", "Grease the groove".
- Footer: "Who can see your activities follows your Strava privacy setting."
- Coach screen sections: "Week", "Limitations", "Coach tasks", "Coach notes". When the week is empty: "Your coach hasn't set a weekly schedule."

- [ ] **Step 1: Write the failing tests.**
  - `visibilityWritesPreferencesStravaVisibility`
  - `coachServiceDecodesTheResponse`
  - UI `coachScreenShowsWeekLimitationsAndTasks`
  - UI `cableStepStepperSavesHalfKiloSteps`
- [ ] **Step 2: Run the tests to confirm they fail.**
- [ ] **Step 3: Implement.** The Coach screen lives under Settings → Agent.
- [ ] **Step 4: Run the tests to confirm they pass.**
- [ ] **Step 5: Commit.** `feat(ios): cable and machine steps, Strava visibility per kind, and a read-only Coach screen (#31 - next_target rep range, #27 - Strava visibility, #40 - Limitations and coach tasks)`

### Task B1: Re-check sticky titles (spec §4)

- [ ] **Step 1: Run the checks.** `ios/scripts/test.sh EddyUITests/TabBarUITests` plus the screenshot suite from the last batch (I2/I3) on iOS 26.2. Expected: PASS.
- [ ] **Step 2: Record the result.** Write it in `docs/superpowers/logs/backlog-batch.md`. Make no code change unless it fails.

---

### Task Z: Merge, full runs, review and PR

- [ ] **Step 1: Merge the tracks.** Merge the iOS track branch into `claude/backlog-issues-940e2e`. Regenerate the fixtures if the backend track changed them after the branch point.
- [ ] **Step 2: Run everything.** `pnpm -r typecheck && pnpm -r test`, then `ios/scripts/test.sh`. Expected: all green. Record the counts in the log.
- [ ] **Step 3: Review.** Run a whole-branch review (superpowers:requesting-code-review) and fix what it finds.
- [ ] **Step 4: Push and open the PR.** The body:
  - names each issue with its title;
  - closes the 17 issues;
  - says "Refs #20 - Sticky titles: verify on an iOS 27 device";
  - lists the deploy steps: apply migrations 0024-0030 (0024 is main's, already applied in production) and re-seed the reference catalogue;
  - lists the post-deploy steps: a one-off coaching run that moves the live coach notes into the new structures; Ed updates the claude.ai skill and approves the new routine prompt.
