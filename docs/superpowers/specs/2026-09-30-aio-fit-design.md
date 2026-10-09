# Eddy: system design

> Product name **Eddy** (repo folder `aio-fit`). Domain **eddy.au**: API and MCP at `https://api.eddy.au`, OAuth and web sign-in pages on the same host. iOS bundle ID `au.eddy.app`.

- **Date:** 2026-09-30
- **Status:** Draft, awaiting user review
- **Evidence base:**
  - [docs/research/training-science.md](../../research/training-science.md)
  - [docs/research/calisthenics-progressions.md](../../research/calisthenics-progressions.md)

## 1. Purpose

A personal, all-in-one training app that replaces Hevy.

**Scope:**
- Workout logging and planning. Full Hevy parity, minus the social features.
- A per-muscle recovery "digital twin", shown as a heatmap.
- Calisthenics skill progressions and flexibility goals.
- Grease-the-groove (GTG) reminders.
- Runs imported from Apple Fitness.
- Protein tracking.
- A first-class Claude integration. Claude reads history and recovery state, then writes the day's plan. The user runs Claude each morning, opens the app, and today's workout is waiting.

**Division of labour:**
- The app stays simple: it logs, syncs and displays.
- A deterministic **training engine** on the server computes recovery, volume, progression and skill progress.
- **Claude** makes the decisions: exercise choice, variety and programming.

### Users and success criteria

- **Users:** one user (the owner) now. Built so it could be released publicly later: every record is owned by a user, and sign-in uses Sign in with Apple.
- **Success looks like:**
  1. The user logs every gym, home and calisthenics session in aio-fit instead of Hevy. It works offline at the gym.
  2. Each morning, a Claude run (scheduled or chat) produces a planned workout that respects muscle recovery, weekly volume, skill goals, equipment and recent runs.
  3. The user can see whether they are progressing: e1RM trends, skill-step progress and deload flags.
  4. Running costs are about $0 beyond the Apple Developer membership the user already has.

### Non-goals

- Social features.
- Calorie or weight-loss tracking. Protein is the only nutrition metric. The food model stores kcal so it can be extended later.
- A run tracker. Runs come from Apple Fitness via HealthKit.
- Movement flows and animal-flow practice.
- An Apple Watch app. Deferred.
- Any in-app LLM. All intelligence comes through Claude over MCP.

## 2. Decisions record

| Topic | Decision | Why |
|---|---|---|
| Backend | Cloudflare Workers (TypeScript, Hono) + D1 + R2 + Durable Objects | About $0; first-class remote MCP and OAuth support. Chosen over .NET, which the user preferred but which costs more and needs more upkeep |
| Client | Native SwiftUI + SwiftData, iOS 26+ | User preference; offline-first |
| Recovery engine | Server only | One source of truth. The app shows the last snapshot, labelled "as of", when offline |
| Claude access | Remote MCP. OAuth for claude.ai connectors; personal API keys for Claude Code routines | The user wants both chat and scheduled morning runs |
| Auth | Sign in with Apple (app and OAuth web page) | The user has an Apple Developer membership; ready for public release |
| Exercise data | free-exercise-db (Unlicense) as the base; ExerciseDB v1 GIFs and wger media behind a swappable provider | MuscleWiki rejected: free keys only work in its playground, and its ToS bans storing media |
| Heatmap | MuscleMap (SwiftUI, MIT) behind `BodyMapView`; 3D (Z-Anatomy → USDZ) later | Near-ready 2D now, with a contained path to 3D |
| Health | Read body weight, heart-rate parameters and workouts (runs etc.); write Eddy workouts | User choice "B"; no Watch app |
| Routines and plans | Stored as a JSON document | Nothing queries inside them; simple sync |
| Self-calibration | Deferred to after the recovery milestone | Needs months of data |

## 3. Architecture

```
aio-fit/
  ios/        SwiftUI app (Xcode project)
  backend/    Cloudflare Worker: REST /v1, MCP /mcp, OAuth, cron (Hono + TypeScript)
  data/       seed builders: exercises, muscles, skills, AFCD foods → SQL + app bundle JSON
  docs/       specs, plans, research
```

```
 iPhone (SwiftData, offline-first)            Claude (claude.ai connector / Claude Code routine)
   │  REST /v1  (session token)                  │  MCP /mcp  (OAuth token | API key)
   ▼                                             ▼
 ┌──────────────────── Cloudflare Worker ─────────────────────┐
 │ Hono REST · McpAgent (Durable Object) · OAuth provider      │
 │ Training engine (pure TS) · Cron (nightly snapshot)         │
 └──────────┬──────────────────────────┬──────────────────────┘
            ▼                          ▼
        D1 (SQLite)                R2 (progress photos, cached exercise media)
                                   KV (OAuth grants/tokens)
```

**Worker modules** (each one testable on its own):
- `api/`: Hono REST handlers. Validation is done with Zod.
- `mcp/`: MCP tool definitions. These are thin wrappers over the same services the REST API uses.
- `engine/`: pure functions with no I/O. `(sets, activities, params, now) → state`.
- `sync/`: the change-log protocol.
- `auth/`: Sign in with Apple verification, sessions, API keys, and OAuth (`@cloudflare/workers-oauth-provider`).
- `import/`: the Hevy CSV importer.
- `foods/`: Open Food Facts and USDA lookup, with caching.
- `db/`: D1 access and migrations (`wrangler d1 migrations`).

**MCP hosting:** the `agents` package `McpAgent` runs on a Durable Object, which is in Cloudflare's free tier.

**Free-tier fit:**
- Workers: 100k requests/day.
- D1: 5 GB and 5M reads/day.
- R2: 10 GB.

Personal use is orders of magnitude below these limits.

**Domain:** the user owns `eddy.au`. The Worker is served at `api.eddy.au` as a Workers custom domain. The same host serves the web return URL for Sign in with Apple.

## 4. Data sources and licensing

| Data | Source | Licence / obligations | How it is used |
|---|---|---|---|
| Exercises | yuhonas/free-exercise-db (876) | Unlicense | Seeded into D1 and bundled in the app |
| Exercise GIFs | ExerciseDB v1 (oss.exercisedb.dev) | AGPL code. Media is free for non-commercial use with attribution | Fetched by the seed builder, cached in R2. **Must be replaced or licensed before any commercial release** |
| Exercise photos and videos | wger | CC-BY-SA, attribution per item | Optional per exercise |
| Calisthenics and flexibility ladders | Our own curation (see the research doc) | Our own text | `data/skills/*.json` |
| Whole foods | AFCD Release 3 (FSANZ) | CC BY-SA 3.0 AU + FSANZ terms (licence link, limitation statement) | Converted to SQL. Seeded into D1 and bundled in the app (~1.6k rows) |
| Barcodes | Open Food Facts API | ODbL; send the `User-Agent: Eddy/1.0 (+https://api.eddy.au)` header | Looked up through the Worker, cached in `foods` |
| Fallback foods | USDA FoodData Central | CC0 | Searched through the Worker when OFF misses |
| Heatmap | MuscleMap (SPM) | MIT | `BodyMapView` implementation |

- **Rejected:** MuscleWiki (terms and cost) and Nutritionix or FatSecret (paid).
- **Acknowledgements:** Settings → Acknowledgements lists every attribution.

### Canonical muscle list

free-exercise-db's 17 muscles are too coarse (for example, "shoulders"). We use about 22 canonical muscles:

- **Upper:** chest, front_delts, side_delts, rear_delts, serratus, lats, upper_back, traps, lower_back, neck
- **Arms:** biceps, triceps, forearms
- **Core:** abs, obliques, hip_flexors
- **Lower:** glutes, quads, hamstrings, adductors, abductors, calves

The seed builder maps free-exercise-db muscles onto this list. A curated override file refines the ~150 most-used exercises. For example, face pull → rear_delts and traps; overhead press → front_delts and side_delts. Each canonical muscle stores its MuscleMap region IDs. The exact IDs are confirmed against the package at implementation.

## 5. Data model (D1; mirrored in SwiftData for user-owned tables)

**Conventions:**
- **IDs:** UUIDv7, generated on the client.
- **Standard columns:** every user-owned table has `user_id`, `created_at`, `updated_at`, `deleted_at` (a tombstone) and `server_seq` (assigned on write, used by sync).
- **Units:** metric only (kg, m, s). Timestamps are UTC ISO-8601. The user has an IANA `timezone`, and planned dates are local dates.

### Reference data (global; the `user_id` column is null, or set for custom rows)

- **`muscles`:** id, name, region, `musclemap_ids` (JSON), `tau_h` (24/30/36), `capacity_c` (8), `weekly_target_min` (10), `weekly_target_max` (20).
- **`exercises`:**
  - id, `user_id?`, name, `source`, category (`strength | calisthenics | stretch | mobility | cardio`), equipment (JSON), mechanic, force, level, instructions (JSON);
  - `tracking_type`: `weight_reps | bodyweight_reps | hold | reps_per_side | hold_per_side | duration | distance_duration`;
  - `bw_factor` (e.g. push-up 0.64, pull-up 1.0), `eccentric_heavy`, `straight_arm`, `media` (JSON), `aliases` (JSON).
- **`exercise_muscles`:** exercise_id, muscle_id, role (`primary | secondary`).
- **`skills`:** id, name, kind (`strength | flexibility`), `straight_arm`, description.
- **`skill_steps`:** id, skill_id, order, exercise_id?, name, `criterion`.
  - `criterion` is JSON: `{type: reps|hold|negatives|measurement|self_assessed, sets?, target, max_rir?, metric?, comparator?}`.
- **`skill_step_prereqs`:** step_id, requires_step_id.
- **`foods`:** id, `user_id?`, source (`afcd | off | usda | custom`), name, brand, barcode, `protein_per_100g`, `kcal_per_100g`, `servings` (JSON).

### User configuration

- **`user_settings`:**
  - units, timezone, sex (for TRIMP), `training_status` (`untrained | trained`), `preferred_training_time`;
  - `hr_rest`, `hr_max` (from Health, or 208 − 0.7 × age);
  - `protein_g_per_kg` (1.6);
  - `bands` (JSON: colour → kg; Rogue defaults);
  - `preferences` (JSON: goals, days per week, free text for Claude).
- **`user_muscle_overrides`:** muscle_id, `tau_h?`, `capacity_c?`, `weekly_target_min?`, `weekly_target_max?`.
- **`equipment_profiles`:** id, name (Gym / Home / Nothing), equipment (JSON), `default_weekdays` (JSON).
- **`api_keys`:** id, name, `key_hash` (SHA-256), prefix, `last_used_at`, `revoked_at`.

### Plans

- **`routine_folders`:** id, name, order.
- **`routines`:** id, folder_id?, name, notes, `doc` (TemplateDoc).
- **`planned_workouts`:**
  - id, `date` (local), name, `status` (`planned | started | done | skipped`), `created_by` (`claude | user`);
  - `rationale` (Claude's explanation);
  - `equipment_profile_id?`, `variant_group?` (alternatives for different profiles on the same day);
  - `doc` (TemplateDoc), `engine_warnings` (JSON, set on write).

```ts
TemplateDoc = {
  v: 1,
  guided?: boolean,                     // follow-along player mode (mobility routines)
  blocks: {
    kind: 'warmup' | 'main' | 'cooldown',
    items: {
      exercise_id: string, superset?: string, rest_s?: number, notes?: string,
      sets: { type: 'warmup'|'normal'|'drop'|'failure'|'negative',
              reps_min?, reps_max?, weight_kg?, added_kg?, assist_kg?,
              hold_s?, duration_s?, distance_m?, rir_target? }[]
    }[]
  }[]
}
```

### Logged training

- **`workouts`:** id, name, `started_at`, `ended_at`, `routine_id?`, `planned_workout_id?`, `equipment_profile_id?`, `source` (`app | hevy_import`), notes, `external_ref?` (for import dedupe).
- **`workout_exercises`:** id, workout_id, exercise_id, order, `superset?`, notes.
- **`sets`:**
  - id, workout_exercise_id, order, `type`, `side?` (`left | right`);
  - `weight_kg?`, `added_kg?`, `assist_kg?`, `reps?`, `hold_s?`, `duration_s?`, `distance_m?`;
  - `rir?` (0–5; 5 means "5+"), `rir_estimated`, `completed_at`, `is_max_test`.
- **`activities`** (imported from Health):
  - id, `hk_uuid` (unique), type (`run | walk | cycle | swim | yoga | flexibility | other`);
  - `started_at`, `ended_at`, `distance_m?`, `hr_avg?`, `hr_max?`, `ascent_m?`, `descent_m?`;
  - `intensity_override?` (`light | moderate | hard`).
- **`gtg_programs`:** id, exercise_id, `reps_per_set`, `window_start`, `window_end` (local times), `interval_min`, `weekdays` (JSON), `active`, `current_max`, `max_tested_at`.
- **`gtg_sets`:** id, program_id, exercise_id, reps, `status` (`done | skipped`), `at`.
- **`user_skill_goals`:** skill_id, `current_step_id`, active, `started_at`.
- **`skill_measurements`:** id, skill_id, step_id?, metric, value, unit, `at`. Used for flexibility metrics such as cm and degrees.

### Body and nutrition

- **`body_measurements`:** id, kind (`weight | waist | chest | arm | thigh | …`), value, source (`healthkit | manual`), `at`.
- **`progress_photos`:** id, `r2_key`, pose, `at`. R2 is private; photos are served through a Worker endpoint that checks auth.
- **`food_logs`:** id, `at`, food_id?, grams?, `protein_g`, `kcal?`, note. `protein_g` is always stored, which enables quick-add.
- **`saved_meals`:** id, name, items (JSON of food_id and grams).

### Engine and import

- **`recovery_snapshots`:** `at`, `params_version`, `state` (JSON). Written nightly by cron.
- **`hevy_exercise_map`:** `hevy_name`, exercise_id.

**Derived, not stored:** PRs, e1RM, weekly volume, skill progress and next targets. At single-user scale these are computed per request from indexed queries.

## 6. Sync protocol

- **Client outbox:** the client keeps an outbox of changed rows in user-owned tables.
- **Request:** `POST /v1/sync { cursor, changes: [{ table, row }] }`.
  - For each row, the server upserts if `row.updated_at >= stored.updated_at` (last write wins; fine for one user), assigns `server_seq`, and returns `{ cursor: max_seq, changes: rows with server_seq > cursor }`.
  - Client-generated IDs make retries idempotent.
  - Rows the server rejects are returned with a reason and kept in the outbox.
- **When the app syncs:**
  - on app open and foreground;
  - on workout finish;
  - after logging a GTG set, food or measurement;
  - on a Health import;
  - on a BGAppRefresh background task.
- **Workout in progress:** kept locally only and synced when finished. It survives a crash because it is in SwiftData.
- **Reference data:**
  - Bundled as JSON in the app (exercises, muscles, skills and AFCD foods), so it works on first launch with no network.
  - Deltas arrive through `GET /v1/reference?since=<version>`.
  - Foods looked up online are cached locally after first use.
- **Engine output:** `GET /v1/training-state` is cached on the device with an `as_of` timestamp. The UI shows "as of 7:02am" when it is stale or the device is offline.

## 7. Training engine

The engine is pure TypeScript in `backend/src/engine/`. Formulas and evidence are in the research docs. Constants are parameters, stored per muscle with user overrides, and carry a `params_version`.

### 7.1 Fatigue and recovery

- **Two pools per muscle m:**
  - **Pool A:** decays with `τ_m` (24/30/36h × 1.3 if untrained or × 0.85 if trained).
  - **Pool B (damage):** decays with τ = 60h.
- **Strength and calisthenics set:** `f = role(1 | 0.5) × E(RIR) × M_fail(1.2 if type = failure or RIR 0)`.
  - `E`: RIR0 1.0, 1 0.9, 2 0.8, 3 0.65, 4 0.5, 5+ 0.15.
  - A missing RIR is treated as 2, and the set is flagged as estimated.
  - `f` goes into pool A.
  - For `eccentric_heavy` exercises, negative sets, or exercises new to the user (no sets in the last 28 days), an extra `0.3 × f` goes into pool B.
- **Holds:** hold RIR means "could have held about N more seconds", mapped onto the same E scale.
- **GTG set:** `f = role × 0.15` when `reps ≤ 0.6 × estimated_max` (`GTG_EASY_FRACTION`), whatever the RIR; above that, `f = role × E(RIR_est)` with the same `E` table, where `RIR_est = estimated_max − reps`.
  - Why 60%: 40–60% of max is the GTG protocol band (Tsatsouline). Those sets are spread hours apart and stop far from failure, but with a low max the absolute RIR reads as hard (4 of 8 is RIR 4), which would count every easy prompt as a hard set.
  - `estimated_max` is the higher of (a) the latest max test at or before the set (the program's `current_max`, or a workout set logged as a max test) and (b) the most reps in one set in the 14 days up to the set: workout normal/failure sets of the same exercise at body weight (no added, assisting or bar load) and done GTG sets.
  - The window is 14 days so every GTG set in the 7-day volume window sees its whole look-back in the data the engine already loads (22 days of GTG sets, 56 of workout sets).
  - GTG sets alone never set a max: without a max test or a comparable workout set, `f = role × 0.15` (also for exercises that are not rep-tracked, since GTG logs reps only).
  - No `M_fail` and nothing into pool B: GTG sets are sub-maximal by prescription and have no eccentric overload.
  - Future prompts (the pre-session `gtg_fatigue` projection) use the program's `reps_per_set` with the same estimate.
- **Activity** (runs and rides):
  - `SE = TRIMP/30`, using Banister TRIMP from `hr_avg`, `hr_rest` and `hr_max` with sex constants.
  - Without HR: `SE = (min/10) × IF`, where IF comes from `intensity_override` or pace (easy 0.3, steady 0.5, tempo 0.75, intervals 1.0).
  - ×1.25 if longer than 90 min.
  - Distributed with per-activity muscle weights: running (calves 1.0, quads 0.8, glutes 0.6, hamstrings 0.5, hip_flexors 0.5) and cycling (the cycling weights × 0.7). The result goes into pool A.
  - Descent adds `0.5 × descent_m/100` SE to pool B (quads 0.7, calves 0.3), scaled down by up to 50% after 3 or more hilly runs in 14 days.
  - If `descent_m` is missing, descent is assumed to equal ascent.
- **Stretch and mobility sets:** no fatigue.
- **Recovery:**
  - `recovery_m(t) = 100 × max(0, 1 − (A_m(t) + B_m(t)) / C_m)`, with `C_m` = 8 by default.
  - `ready_at_m` = the earliest t at which recovery ≥ 90%. It is solved numerically (bisection).
- **Window:** only events from the last 21 days are summed. Older events have decayed to negligible.

### 7.2 Volume

- **Weekly hard sets per muscle** over a rolling 7 days: fractional counting (primary 1, secondary 0.5), and only sets with RIR ≤ 4 and type ≠ warm-up.
- **Holds** count as sets.
- **GTG sets** count (fractionally by role, like other sets) only when they are above 60% of the estimated max and their estimated RIR (§7.1) is ≤ 4. Sets at or below 60%, or without an estimate, are excluded.
- **Stretch and warm-up sets** are excluded.
- The 8-week no-deload fallback rule reads workout sets only: GTG sets are loaded for 22 days, not 8 weeks.
- Each muscle's total is compared with its weekly target range.

**Stretching dose:** for muscles targeted by an active flexibility goal, stretch minutes over a rolling 7 days are compared with a target of 10 min.

### 7.3 Progression

- **e1RM (Epley):** `load × (1 + (reps + RIR)/30)`, from sets of 10 reps or fewer.
  - `load = weight_kg`, or for bodyweight exercises `BW × bw_factor + added_kg − assist_kg`, where BW is the latest body weight.
  - Band-assisted e1RM is flagged as approximate.
- **Next targets (double progression)** per exercise:
  - The rep range comes from the most recent routine or plan. The default is 6–10 for compounds and 10–15 for isolation.
  - If every working set hit `reps_max` at or above the target RIR (default 2), the engine suggests +2.5% load for upper body or +5% for lower body, rounded to the plate or dumbbell increment. For weighted calisthenics it suggests adding load.
  - Otherwise it suggests +1 rep on the lowest set.
- **Deload flags:**
  - e1RM flat or falling over the last 2 or more sessions of an exercise;
  - RIR drift: for the same load and reps, logged RIR is at least 1 lower than in the previous session;
  - a muscle's recovery below 70% at the start of 2 consecutive sessions that trained it;
  - fallback: no volume reduction in 8 weeks.
- **Plan checks (straight-arm guardrails):**
  - straight-arm skill sessions less than 48h apart;
  - a skill step advanced more than once in 14 days.
- **Plan checks (interference):**
  - a hard or long run (SE ≥ 3 or more than 90 min) within 6h of a planned heavy leg session (≥ 6 fractional hard sets across quads, hamstrings and glutes): warning;
  - within 24h: soft warning.

### 7.4 Skills

For each active skill goal, the engine reports:
- the current step;
- the best recent performance against the criterion (for example, "tuck planche: 3 × 11 s of 3 × 15 s → 73%");
- the trend;
- `ready_to_advance` when the criterion has been met in 2 sessions;
- `stalled` when there is no improvement in 3 or more weeks.

Flexibility steps use `skill_measurements` for measurement criteria and a user tick for self-assessed steps.

### 7.5 Protein

- `target_g = protein_g_per_kg × latest body weight`.
- The engine reports today's total (local day) and a 7-day average.

### 7.6 Output: `TrainingState`

```ts
{
  as_of, params_version,
  muscles: [{ id, recovery_pct, ready_at, weekly_hard_sets, target_min, target_max, stretch_min_7d? }],
  exercises_next: [{ exercise_id, last_performed_at, e1rm_trend, next_target, deload_flag? }],
  skills: [{ skill_id, current_step, progress_pct, ready_to_advance, stalled }],
  activities_7d: { run_km, run_min, last_hard_run_at },
  protein: { today_g, target_g, avg_7d_g },
  gtg: [{ program_id, sets_today, reps_today }],
  equipment_profile_today
}
```

### 7.7 Plan validation

`validatePlan(doc, date, profile)` projects recovery to `date` at `preferred_training_time`, including already-planned sessions before it. It returns warnings and never blocks the plan. The warnings are:
- a muscle below 85% recovered;
- a muscle over its weekly max;
- equipment not in the profile;
- the straight-arm and interference rules.

## 8. API

REST endpoints are under `/v1`. They use a bearer session token issued after Sign in with Apple, and every request is validated with Zod.

| Endpoint | Purpose |
|---|---|
| `POST /auth/apple` | Verify the Apple identity token and issue access and refresh tokens |
| `POST /auth/refresh` | Refresh the session |
| `POST /sync` | Sync protocol (§6) |
| `GET /reference?since=` | Reference data deltas |
| `GET /training-state` | TrainingState (§7.6) |
| `GET /exercises/:id/progress` | e1RM series, PRs, history |
| `GET /skills/:id/progress` | Skill progress |
| `POST /plans/validate` | Plan validation; also used by the in-app plan editor |
| `GET /exercises/:id/substitutes?profile=` | Substitutes: same primary muscles, equipment available |
| `GET /foods/search?q=` | Search foods |
| `GET /foods/barcode/:code` | Barcode lookup: D1 cache → OFF → USDA |
| `POST /import/hevy/preview` | Hevy import preview |
| `POST /import/hevy/commit` | Hevy import commit |
| `POST /photos` | Upload a progress photo |
| `GET /photos/:id` | Fetch a progress photo |
| `POST /api-keys` | Create an API key; the plaintext is shown once |
| `DELETE /api-keys/:id` | Revoke an API key |
| `DELETE /account` | Delete the account and all its data; body `{"confirm":"DELETE"}` |
| `GET /account/export` | Every row of the account as one JSON document ([docs/export-format.md](../../export-format.md)) |
| `POST /account/import` | Merge an export document into the account |

**Errors:**
- All errors use the shape `{ error: { code, message, details? } }`.
- Unknown exercise IDs return up to 3 closest-name suggestions.

## 9. Claude integration (MCP)

**Endpoint:** `/mcp` (streamable HTTP), served by `McpAgent`.

**Auth:**
- **OAuth 2.1** (`workers-oauth-provider`): the authorize page uses Sign in with Apple for the web. This is for claude.ai connectors.
- **`Authorization: Bearer aiofit_…`:** API keys, for Claude Code routines.

**Tools:**

| Read | Write |
|---|---|
| `get_training_state` | `create_planned_workout` (returns warnings from `validatePlan`) |
| `get_workout_history(from, to, exercise_id?)` | `update_planned_workout`, `delete_planned_workout` |
| `get_exercise_progress(exercise_id)` | `create_routine`, `update_routine` |
| `search_exercises(q?, muscle?, equipment?, category?)` | `create_gtg_program`, `update_gtg_program` |
| `list_routines`, `get_planned_workouts(from, to)` | `set_skill_goals` |
| `get_skill_progress(skill_id?)` | `log_food(description or items)` |
| `get_activities(from, to)` | `set_training_preferences` |
| `get_protein_log(from, to)`, `get_body_measurements` | |
| `get_gtg_summary`, `list_equipment_profiles` | |

**Server instructions** tell Claude:
- to call `get_training_state` first;
- to follow the rules in `training-science.md`, which is exposed as an MCP resource;
- to create one plan per equipment profile when the day's location is uncertain, as a `variant_group`;
- to always write a `rationale`.

**Prompt `morning_plan(date?)`:** a saved planning prompt stored on the server. It is used by scheduled Claude Code routines so that the planning logic lives in one place.

**Errors:** tool errors return actionable text, for example "exercise 'bench-pres' not found; did you mean 'barbell-bench-press'?", so Claude can correct itself.

## 10. iOS app

- **Stack:** SwiftUI and SwiftData, targeting iOS 26+. Other frameworks:
  - HealthKit;
  - ActivityKit (Live Activities);
  - UserNotifications;
  - VisionKit `DataScannerViewController` (barcodes);
  - AuthenticationServices (Sign in with Apple);
  - AVSpeechSynthesizer (guided cues).
- **Structure:** feature folders (`Today`, `Train`, `Body`, `History`, `Fuel`, `Settings`), plus a `Core` module containing:
  - SwiftData models, `SyncEngine` and `APIClient`;
  - `HealthService` and `NotificationScheduler`;
  - `BodyMapView` protocol (MuscleMap implementation) and `ExerciseMediaProvider` protocol.

### Tabs

1. **Today:**
   - today's planned workout, with Claude's rationale and a variant picker by equipment profile;
   - a mini heatmap, the protein ring, and the next GTG;
   - a "Start" button, which turns the plan into a live workout.
2. **Train:** routines and folders (create, edit, reorder), starting an empty workout, and the exercise library (search and filter, custom exercises with muscle mapping, and exercise detail with media, instructions and history).
3. **Body:** three segments:
   - **Recovery:** a MuscleMap front and back view, coloured red → green by recovery %. Tapping a muscle shows its recovery %, ready-at time, weekly sets against target, and recent contributing sessions and runs.
   - **Skills:** skill trees with the current step highlighted, progress toward the next step, and measurement logging for flexibility goals.
   - **Measurements:** body weight (from Health), other measurements, and progress photos.
4. **History:**
   - a calendar;
   - workouts and imported activities;
   - per-exercise charts (e1RM, best set, volume) and a PR list;
   - weekly stats: sets per muscle and training days.
5. **Fuel:** a protein ring, quick-add grams, search (bundled AFCD, online OFF and USDA), barcode scanning, saved meals, and today's log.

**Settings:**
- units, timezone and training status;
- equipment profiles and bands;
- muscle overrides;
- GTG programs;
- Health permissions and HR parameters;
- API keys;
- Hevy import;
- acknowledgements.

### Live workout

- **Layout:** full screen, with a row per set showing the previous performance inline, weight/reps/hold inputs by tracking type, a RIR quick picker (0–5+), a set-type toggle and a per-side toggle.
- **Grouping:** supersets, and notes per exercise.
- **Changing exercises:** swapping an exercise uses the substitutes endpoint, falling back to local muscle matching when offline. Exercises can be added or reordered.
- **Rest timer:** auto-starts after each set with a per-exercise default. It shows as a **Live Activity** on the lock screen and Dynamic Island, and fires a local notification when it ends.
- **Tools:** a plate calculator (bar and plate inventory in settings) and a warm-up generator (a ramp to the working weight).
- **Finish:** a summary with PRs hit, then the workout is saved to HealthKit and synced.

### Guided player

Used when `doc.guided` is set or when the user taps "Follow along". It runs a timed sequence of holds with per-side switching, a countdown, spoken or haptic cues, and auto-advance. It logs `hold_per_side` sets as it goes.

### GTG

- **Scheduling:** `NotificationScheduler` builds local `UNCalendarNotificationTrigger`s from active programs. The notification category offers **Done** (logs the target reps), **Skip**, and **Other reps…** (a text-input action).
- **Rolling window:** iOS allows 64 pending notifications. The scheduler keeps a rolling 2–3 days, refilled on app open and background refresh.
- **During a workout:** notifications in the active window are removed when a workout starts and rescheduled when it finishes.
- **Max test:** logs a set with `is_max_test`. The engine suggests `reps_per_set ≈ 50% of max`, and the user confirms.

### HealthKit

- **Reads:**
  - `bodyMass` (the latest value, plus a history import);
  - `restingHeartRate`;
  - date of birth and biological sex (for HRmax and TRIMP defaults);
  - `HKWorkout`s via an anchored query.

  Workouts whose source is Eddy are excluded, so Eddy's own writes are never re-imported. Imported workouts become `activities` with a route-derived descent where available.
- **Writes:** `HKWorkout` of type traditionalStrengthTraining or functionalStrengthTraining (calisthenics) or flexibility (guided mobility), with start and end times.

### Hevy import

1. The user exports a CSV from Hevy and selects it in Settings.
2. The app calls `preview`. The server parses the file (the column set is verified against the user's real export at implementation; expected columns are `title, start_time, end_time, description, exercise_title, superset_id, exercise_notes, set_index, set_type, weight_kg, reps, distance_km, duration_seconds, rpe`).
3. The server matches exercise names in order: exact name or alias, then `hevy_exercise_map`, then fuzzy match (trigram), with a confidence value.
4. The server returns unmatched and low-confidence names. The user maps each to a library exercise or creates a custom one, and these answers are saved to `hevy_exercise_map`.
5. The app calls `commit`.

**Conversion rules:**
- `RIR = 10 − RPE`. When RPE is missing, the importer uses RIR 2 with `rir_estimated = true`.
- The importer skips any workout whose `external_ref` (start_time and title) already exists, so re-running an import is safe.

## 11. Security and privacy

- Session tokens are short-lived access tokens plus refresh tokens, stored in the iOS Keychain.
- API keys are stored as SHA-256 hashes, shown once, and revocable.
- OAuth tokens are handled by `workers-oauth-provider`, with its storage in Workers KV.
- Every query is scoped by `user_id` at the data-access layer.
- R2 is private. Photos are only served through an authenticated endpoint.
- Settings › Account deletes the account in the app (App Store guideline 5.1.1(v)): every user-owned row, the R2 photos, the MCP OAuth grants and the Strava link, at once. Sessions, API keys and OAuth tokens stop working immediately.
- Nothing is sent to third parties except OFF and USDA lookups, which carry only the barcode or query and no user identifiers.

## 12. Testing

| Area | Approach |
|---|---|
| Engine | Vitest, table-driven. Hand-calculated fixtures for each formula (decay, ready_at, TRIMP, e1RM, next targets, deload flags, skill progress, plan validation). Fixtures live in `engine/__fixtures__/*.json` |
| API and sync | Vitest with `@cloudflare/vitest-pool-workers` against local D1. Covers the sync round trip, last write wins, tombstones, idempotent retries and user scoping |
| MCP | Integration tests that use an MCP client against the local Worker. They exercise every tool, including error-suggestion paths |
| Hevy import | A fixture CSV (anonymised from the user's export) plus mapping and dedupe tests |
| Seed builders | Schema validation. Every exercise has ≥1 primary muscle, every muscle maps to MuscleMap, and skill steps form an acyclic graph |
| iOS | Swift Testing for SyncEngine (with a mocked API), unit conversion, the notification scheduler window, the guided player state machine and TemplateDoc coding. XCUITest for the live-workout happy path |

## 13. Deployment and cost

- **Backend:**
  - GitHub Actions runs on every push: typecheck, tests, then `wrangler d1 migrations apply` and `wrangler deploy` on `main`.
  - `wrangler dev` runs everything locally.
  - There are two environments: local and prod.
- **iOS:** Xcode Cloud (included with the developer membership, 25 h/month) runs tests and delivers builds to TestFlight.
- **Cost:**
  - The Apple Developer membership, which the user already has.
  - Cloudflare's free tier.
  - The `eddy.au` domain, which the user already owns.

## 14. Milestones

Each milestone gets its own implementation plan.

| # | Milestone | Done when |
|---|---|---|
| 1 | **Core logging:** repo scaffold, Worker + D1, Sign in with Apple, sync, seed data (exercises, muscles), exercise library with custom exercises, routines and folders, live workout (all tracking types, set types, supersets, rest timer with Live Activity, plate calculator, warm-up generator), equipment profiles, Hevy import, units | The user can import Hevy history, log a full gym session offline, and see it synced to D1 |
| 2 | **History:** calendar, per-exercise charts, PRs, weekly stats, measurements, progress photos, CSV export | The user can answer "am I progressing on bench?" in the app |
| 3 | **Recovery:** engine (fatigue, volume, e1RM, next targets, deload flags), `/training-state`, MuscleMap heatmap, nightly snapshots | The heatmap reflects logged sessions and matches the engine fixtures |
| 4 | **Claude connector:** MCP server, OAuth + API keys, planned workouts and plan validation, Today tab, `morning_plan` prompt | A scheduled Claude Code routine creates today's plan, and it appears in Today with its rationale |
| 5 | **Skill trees:** skills seed (strength + flexibility), skill goals and progress, Skills UI, measurements, straight-arm guardrails, skill MCP tools | The user can follow the planche ladder and see "ready to advance" |
| 6 | **Apple Health:** activity import (runs etc.) with fatigue and damage pool, body weight and HR params, writing workouts, interference warnings | A run from Apple Fitness appears in History and turns calves orange |
| 7 | **Mobility:** stretch exercises and routines, guided follow-along player, stretch minutes against the 10 min/week target | The user can do a guided 10-minute hip routine hands-free |
| 8 | **GTG:** programs, actionable notifications, max tests, fatigue contribution | The user gets hourly pull-up prompts and logs them from the lock screen |
| 9 | **Protein:** food search (AFCD bundled, OFF, USDA), barcode scan, quick add, saved meals, protein ring, `log_food` MCP tool | The user can scan a protein bar and see the ring update |

## 15. Deferred (explicitly out of scope for milestones 1–9)

- **Self-calibration:** fit τ and C per muscle from performance changes against the recovery % at session start. Uses `recovery_snapshots`.
- **3D body:** Z-Anatomy muscles, decimated to USDZ, as a RealityKit `BodyMapView`.
- **Other deferred features:**
  - an Apple Watch app;
  - APNs push when Claude writes a plan;
  - an optional loaded-stretch hypertrophy mode;
  - a MuscleWiki streaming media provider.
- **Public release checklist:**
  - replace or license the ExerciseDB GIFs;
  - multi-user onboarding;
  - a privacy policy and App Store health-data disclosures;
  - a rate-limit review for OFF.
