# Eddy: cross-milestone contracts

Every milestone plan MUST follow this document. It fixes the names, schema, wire formats and file layout that more than one milestone depends on. If a plan needs to deviate, the plan must say so explicitly and update this file in the same commit.

- **Spec:** [../specs/2026-09-30-aio-fit-design.md](../specs/2026-09-30-aio-fit-design.md) (the product is **Eddy**)
- **Research:**
  - [../../research/training-science.md](../../research/training-science.md)
  - [../../research/calisthenics-progressions.md](../../research/calisthenics-progressions.md)

## 0. Deviations from the spec (decided here)

1. **Exercise muscles:** stored as a JSON column `exercises.muscles` (`[{ "muscle_id": "chest", "role": "primary" }]`), not in an `exercise_muscles` table. This keeps custom exercises syncable as a single row. The engine and substitutes load all exercises into memory (about 1k rows).
2. **API key prefix:** `eddy_`, not `aiofit_`.
3. **Web sign-in:** Sign in with Apple for the web uses Services ID `au.eddy.web` on the return URL `https://api.eddy.au/oauth/apple/callback`.
4. **Skill goal history (M5):** `user_skill_goals` has an extra `step_history` TEXT JSON column (`[{ "step_id": string, "at": iso }]`, appended on every step change). The `skill_step_jump` plan check needs advance times.
5. **Criterion JSON (M5)** extends spec §5: `{ type: 'reps', sets, target, max_rir?, per_side?, added_load_bw_pct? } | { type: 'hold', sets, target, per_side? } | { type: 'negatives', sets, target, eccentric_s, per_side? } | { type: 'measurement', metric, unit: 'cm'|'deg'|'s', comparator: 'lte'|'gte', target } | { type: 'self_assessed', description }`. `max_rir` is coaching advice only: a set that reaches the target counts whatever its RIR (reconciliation R5). The zod source of truth is `backend/src/shared/skills.ts`.

6. **GTG engine inputs (M8):** `EngineInput` gains optional `gtgPrograms` and `plannedSessions`, which `TrainingState.gtg` and the `gtg_fatigue` plan rule need. Wall-clock ↔ epoch conversion reuses `backend/src/lib/zoned.ts` and `lib/time.ts` (M4/M6), not a new `engine/zoned.ts`.
7. **foods (M9):** `source TEXT NOT NULL DEFAULT 'custom'`, `protein_per_100g REAL NOT NULL`, `servings TEXT NOT NULL DEFAULT '[]'`. `SYNC_TABLES.foods` omits `source` and `ref_version` (listed in `SERVER_ONLY_COLUMNS`), so every synced food is `custom`. Global rows (`user_id NULL`) are AFCD reference rows (`ref_version` set) or cached OFF/USDA rows (`ref_version NULL`, `server_seq 0`, IDs `off-<barcode>` / `usda-<fdcId>`); they are never pulled, and a push onto one is rejected (`invalid_id` or `forbidden`).
8. **food_logs.note (M9):** always holds the display label snapshot (food name at log time, or quick-add text), so a log renders on devices that never cached its food.
9. **saved_meals.items (M9):** JSON `[{ food_id: string|null, name, grams: number|null, protein_g, kcal: number|null }]`.
10. **TrainingState.protein (M9):** `{ today_g, target_g: number|null, avg_7d_g } | null`. `target_g` is null without a body weight; `avg_7d_g` averages the 7 complete local days before today that have at least one log (0 if none).
11. **iOS custom foods (M9):** SwiftData `CustomFood` (`id: UUID`, `SyncRecord`, table `foods`). `Food` (`id: String`) holds only AFCD and cached OFF/USDA rows and is never synced.
12. **AFCD pipeline (M9):** `data/scripts/fetch-afcd.ts` downloads only with `--accept-afcd-licence` or `AFCD_ACCEPT_LICENCE=1`; the build commits `data/derived/afcd-foods.json` (stable per-row `ref_version`) and `data/derived/AFCD-NOTICE.txt`, and reuses them when the xlsx is absent (no foods at all when neither exists).
13. **Open Food Facts User-Agent (M9):** `Eddy/1.0 (+https://api.eddy.au)` (no personal email address in the header).
14. **Access-key sign-in (post-M9):** `POST /v1/auth/key { api_key }` returns the `/v1/auth/apple` session shape for a live `eddy_` key (every failure is the same 401 `unauthorized`). An account created without Apple (`backend/scripts/bootstrap-owner.ts`) has `apple_sub = 'unlinked:<user id>'`. `GET /v1/me` → `{ user_id, apple_linked }`; `POST /v1/auth/apple/link { identity_token }` replaces an `unlinked:` sub with the verified one (same sub: no-op; sub owned by another user, or a different real sub: 409 `conflict`). iOS builds with `EDDY_FREE_SIGNING = YES` use bundle IDs `au.eddy.app.dev` / `au.eddy.app.dev.widgets` and the `FREE_SIGNING` Swift condition.
15. **Web key manager (v1.1 §4):** `GET /` (Hono `web/routes.ts`) renders the signed-out page or the user's live API keys (create, revoke, sign out); keys go through `apikeys/service.ts`. `GET /web/login` redirects to Apple with `state = 'web.' + randomToken()` bound to the `__Host-eddy_web_state` cookie (10 min). `/oauth/apple/callback` hands `web.` states to `webAppleCallback` and every other state to the OAuth provider (its states are bare base64url). The callback signs in only a user whose `apple_sub` already exists (otherwise 403 "No Eddy account for this Apple ID — sign in on the iPhone first"; no user is created) and sets `eddy_web`: an HS256 JWT signed with `SESSION_SECRET`, `aud: 'eddy-web'`, claims `sub` (user id) and `sid`, `HttpOnly; Secure; SameSite=Lax`, 30 days. `POST /web/keys { name, csrf }`, `POST /web/keys/:id/revoke { csrf }` and `POST /web/logout { csrf }` require `csrf = base64url(HMAC-SHA256(SESSION_SECRET, 'eddy-web-csrf:' + sid))`. Pages send a per-response nonce CSP (`default-src 'self'; style-src/script-src 'nonce-…'; form-action 'self'; frame-ancestors 'none'`), `X-Frame-Options: DENY` and `Cache-Control: no-store`.

## 1. Repo layout

```
aio-fit/                      (repo root; product name Eddy)
  package.json                pnpm workspace root ("private": true), scripts: test, typecheck
  pnpm-workspace.yaml         packages: [backend, data]
  .github/workflows/ci.yml
  backend/                    Cloudflare Worker (TypeScript, Hono)
  data/                       seed builders (TypeScript, run with tsx)
  ios/                        XcodeGen project (project.yml) → Eddy.xcodeproj (generated, gitignored)
  docs/
```

**Tooling:**
- pnpm 11, Node 26, TypeScript 5.x strict
- Vitest 3 with `@cloudflare/vitest-pool-workers`
- Wrangler 4 (dev dependency in backend)
- Xcode 26.2, Swift 6 (strict concurrency, `SWIFT_STRICT_CONCURRENCY=complete`)
- XcodeGen 2.45
- iOS deployment target **26.0**
- Simulator for tests: `iPhone 17 Pro` (iOS 26.2)

## 2. Backend layout

```
backend/
  package.json  tsconfig.json  wrangler.jsonc  vitest.config.ts  worker-configuration.d.ts (wrangler types)
  migrations/000N_<name>.sql
  seed/reference.sql                    (generated by data/, committed)
  src/
    index.ts                            default export { fetch, scheduled }
    app.ts                              buildApp(): Hono<AppEnv>, mounts /v1 routers
    env.ts                              type Env (bindings) and type AppEnv = { Bindings: Env; Variables: { userId: string } }
    lib/ids.ts                          uuidv7(): string; isUuid(s): boolean
    lib/errors.ts                       class ApiError; errorHandler; notFound
    lib/time.ts                         nowIso(): string; localDate(iso, tz): string
    lib/json.ts                         parseJsonColumn<T>(v): T; toJsonColumn(v): string
    db/sync-tables.ts                   SYNC_TABLES registry (§5)
    db/seq.ts                           allocateSeq(db, userId, n): Promise<number>  (returns first of n)
    auth/apple.ts                       verifyAppleIdentityToken(token, audience): Promise<{ sub, email? }>
    auth/session.ts                     issueSession, refreshSession, verifyAccessToken
    auth/middleware.ts                  requireUser: MiddlewareHandler<AppEnv>
    auth/routes.ts                      /v1/auth/*
    sync/protocol.ts                    zod schemas SyncRequest/SyncResponse
    sync/service.ts                     applyChanges, pullChanges
    sync/routes.ts                      POST /v1/sync
    reference/routes.ts                 GET /v1/reference
    exercises/repo.ts                   loadExercises(db, userId): Promise<ExerciseRow[]>
    exercises/routes.ts                 substitutes (M1), progress (M2)
    import/hevy/{parse,match,service,routes}.ts
    shared/template-doc.ts              zod TemplateDoc + type
    shared/training-state.ts            zod TrainingState + type (M3)
    engine/                             pure, no I/O (M3+). See §7
    engine/load.ts                      the only engine file that touches D1
    mcp/                                (M4)
    oauth/                              (M4)
    photos/ export/ foods/ skills/      (later milestones)
  test/
    setup.ts                            applies D1 migrations + seed via applyD1Migrations
    helpers.ts                          createTestUser(env): Promise<{ userId, accessToken }>; authed(fetch)
    *.test.ts
```

**Hono app:**
- `buildApp()` returns `new Hono<AppEnv>()`, with `app.onError(errorHandler)` and `app.notFound(notFound)`.
- Routers are mounted with `app.route('/v1/auth', authRoutes)`.
- In M1–M3, `index.ts` default-exports `{ fetch: app.fetch, scheduled }`.
- **In M4,** `index.ts` default-exports `{ fetch, scheduled }` (`scheduled` lives in `src/cron.ts`). `fetch` delegates to an `OAuthProvider` built once per `env.PUBLIC_BASE_URL` by `oauth/provider.ts` `buildOAuthOptions`: `apiRoute: '/mcp'`, `apiHandler: mcpApiHandler` (the stateless `createMcpHandler` from `agents/mcp/server`, because Cloudflare deprecated `McpAgent`), and `defaultHandler` = the Hono app, which serves `/v1/*`, `/oauth/*` and (v1.1) the web key manager at `/` and `/web/*`. `/mcp` accepts OAuth access tokens and `eddy_` API keys (through `resolveExternalToken`). OAuth endpoints: `/oauth/authorize` (ours), `/oauth/token` and `/oauth/register` (provider).

**Bindings (`wrangler.jsonc`):**

| Binding | Type | Milestone | Notes |
|---|---|---|---|
| `DB` | D1 `eddy` | M1 | |
| `MEDIA` | R2 `eddy-media` | M2 | Optional (`MEDIA?`) since M4: R2 is not enabled on the account, so `wrangler.jsonc` leaves the binding commented out and `/v1/photos` answers 503 `storage_unavailable`. Tests bind a local bucket in `vitest.config.ts` |
| `OAUTH_KV` | KV | M4 | |
| `PUBLIC_BASE_URL` | var | M4 | `"https://api.eddy.au"`; `http://localhost:8787` in `.dev.vars`; pinned to the prod value in `vitest.config.ts`. The OAuth resource origin |
| `SESSION_SECRET` | secret | M1 | |
| `APPLE_BUNDLE_ID` | var | M1 | `"au.eddy.app"` |
| `APPLE_SERVICES_ID` | var | M4 | `"au.eddy.web"` |
| `DEV_AUTH` | var | M1 | `"1"` in `.dev.vars` and tests only; never set in prod |
| `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY` | secrets | M4 | web SIWA client secret |
| `USDA_API_KEY` | secret | M9 | |

**Compatibility flags (M4):** `nodejs_compat` (the Agents SDK uses `node:async_hooks`) and `global_fetch_strictly_public` (needed for OAuth Client ID Metadata Documents).

**Routes:** `routes: [{ "pattern": "api.eddy.au", "custom_domain": true }]`. **Cron:** `"triggers": { "crons": ["0 17 * * *"] }` (03:00 AEST nightly snapshot, M3).

**Errors:**
- JSON shape: `{ "error": { "code": string, "message": string, "details"?: unknown } }`.
- `ApiError(status: number, code: string, message: string, details?: unknown)`.
- Codes: `bad_request` (400), `unauthorized` (401), `forbidden` (403), `not_found` (404), `conflict` (409), `upstream_error` (502), `storage_unavailable` (503, photos without R2; M4).
- Zod failures map to `bad_request`, with `details = issues`.

## 3. Wire conventions

- **JSON keys:** snake_case, in both REST bodies and sync rows.
- **Timestamps:** ISO-8601 UTC with milliseconds, `2026-09-30T21:04:05.123Z`. Local dates are `YYYY-MM-DD`.
- **IDs:** lowercase UUIDv7 strings. Reference IDs are human-readable slugs, e.g. `barbell-bench-press` for exercises and `chest` for muscles.
- **Booleans:** stored as INTEGER 0/1 in D1, and `true`/`false` on the wire.
- **JSON columns:** stored as TEXT in D1, and as real JSON values on the wire.
- **Units:** metric only on the wire and in storage (kg, m, s). Conversion to lb happens only in iOS display code.

## 4. D1 schema (migrations are owned by the milestone listed)

**Every synced table has these standard sync columns (SC):**

```sql
user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0
```

**Every synced table has this index:** `CREATE INDEX idx_<table>_sync ON <table>(user_id, server_seq);`

### 0001_core.sql (M1)

```sql
CREATE TABLE users (id TEXT PRIMARY KEY, apple_sub TEXT NOT NULL UNIQUE, email TEXT, created_at TEXT NOT NULL);
CREATE TABLE sessions (id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id), refresh_hash TEXT NOT NULL UNIQUE,
  created_at TEXT NOT NULL, expires_at TEXT NOT NULL, revoked_at TEXT);
CREATE TABLE sync_counters (user_id TEXT PRIMARY KEY, value INTEGER NOT NULL);
CREATE TABLE reference_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);           -- ('version', '<int>')

CREATE TABLE muscles (id TEXT PRIMARY KEY, name TEXT NOT NULL, region TEXT NOT NULL,  -- upper|arms|core|lower
  musclemap_ids TEXT NOT NULL, tau_h REAL NOT NULL, capacity_c REAL NOT NULL,
  weekly_target_min REAL NOT NULL, weekly_target_max REAL NOT NULL, ref_version INTEGER NOT NULL);

CREATE TABLE exercises (id TEXT PRIMARY KEY, user_id TEXT,                          -- NULL = global reference row
  name TEXT NOT NULL, source TEXT NOT NULL,                                          -- free-exercise-db|curated|custom
  category TEXT NOT NULL,                                                            -- strength|calisthenics|stretch|mobility|cardio
  equipment TEXT NOT NULL, mechanic TEXT, force TEXT, level TEXT, instructions TEXT NOT NULL,
  tracking_type TEXT NOT NULL,  -- weight_reps|bodyweight_reps|hold|reps_per_side|hold_per_side|duration|distance_duration
  bw_factor REAL, eccentric_heavy INTEGER NOT NULL DEFAULT 0, straight_arm INTEGER NOT NULL DEFAULT 0,
  muscles TEXT NOT NULL, media TEXT NOT NULL, aliases TEXT NOT NULL, ref_version INTEGER,
  created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_exercises_sync ON exercises(user_id, server_seq);

CREATE TABLE user_settings (id TEXT PRIMARY KEY,  -- id == user_id
  units TEXT NOT NULL DEFAULT 'metric', timezone TEXT NOT NULL DEFAULT 'Australia/Sydney',
  sex TEXT, birth_year INTEGER, training_status TEXT NOT NULL DEFAULT 'trained',
  preferred_training_time TEXT NOT NULL DEFAULT '07:00', hr_rest REAL, hr_max REAL,
  protein_g_per_kg REAL NOT NULL DEFAULT 1.6, bar_kg REAL NOT NULL DEFAULT 20,
  plates TEXT NOT NULL,            -- JSON [{ "kg": 25, "count": 2 }, ...] per side
  bands TEXT NOT NULL,             -- JSON [{ "color": "red", "kg": 8 }, ...]
  default_rest_s INTEGER NOT NULL DEFAULT 120, preferences TEXT NOT NULL,  -- JSON object
  <SC>);
CREATE TABLE equipment_profiles (id TEXT PRIMARY KEY, name TEXT NOT NULL, equipment TEXT NOT NULL,
  default_weekdays TEXT NOT NULL, sort INTEGER NOT NULL DEFAULT 0, <SC>);
CREATE TABLE routine_folders (id TEXT PRIMARY KEY, name TEXT NOT NULL, sort INTEGER NOT NULL DEFAULT 0, <SC>);
CREATE TABLE routines (id TEXT PRIMARY KEY, folder_id TEXT, name TEXT NOT NULL, notes TEXT, doc TEXT NOT NULL,
  sort INTEGER NOT NULL DEFAULT 0, <SC>);
CREATE TABLE workouts (id TEXT PRIMARY KEY, name TEXT NOT NULL, started_at TEXT NOT NULL, ended_at TEXT,
  routine_id TEXT, planned_workout_id TEXT, equipment_profile_id TEXT, source TEXT NOT NULL DEFAULT 'app',
  notes TEXT, external_ref TEXT, <SC>);
CREATE UNIQUE INDEX idx_workouts_external ON workouts(user_id, external_ref) WHERE external_ref IS NOT NULL;
CREATE INDEX idx_workouts_started ON workouts(user_id, started_at);
CREATE TABLE workout_exercises (id TEXT PRIMARY KEY, workout_id TEXT NOT NULL, exercise_id TEXT NOT NULL,
  sort INTEGER NOT NULL, superset TEXT, notes TEXT, <SC>);
CREATE INDEX idx_wex_workout ON workout_exercises(workout_id);
CREATE TABLE sets (id TEXT PRIMARY KEY, workout_exercise_id TEXT NOT NULL, sort INTEGER NOT NULL,
  type TEXT NOT NULL,              -- warmup|normal|drop|failure|negative
  side TEXT,                       -- left|right|NULL
  weight_kg REAL, added_kg REAL, assist_kg REAL, reps INTEGER, hold_s REAL, duration_s REAL, distance_m REAL,
  rir INTEGER, rir_estimated INTEGER NOT NULL DEFAULT 0, completed_at TEXT, is_max_test INTEGER NOT NULL DEFAULT 0, <SC>);
CREATE INDEX idx_sets_wex ON sets(workout_exercise_id);
CREATE TABLE hevy_exercise_map (user_id TEXT NOT NULL, hevy_name TEXT NOT NULL, exercise_id TEXT NOT NULL,
  PRIMARY KEY (user_id, hevy_name));
CREATE TABLE import_jobs (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, payload TEXT NOT NULL, created_at TEXT NOT NULL);
```

(Expand `<SC>` literally to the five standard sync columns in the migration file, and add the `_sync` index for every synced table.)

### 0002_history.sql (M2)

- `body_measurements (id, kind TEXT, value REAL, unit TEXT, source TEXT, at TEXT, <SC>)`. `kind`: weight|body_fat|waist|chest|hips|neck|arm|thigh|calf. `unit`: `kg` (weight), `cm` (circumferences), `%` (body_fat); values are always stored in these units (M2 deviation from "kg, m, s": circumferences use cm).
- `progress_photos (id, r2_key TEXT, pose TEXT, at TEXT, <SC>)`

### 0003_recovery.sql (M3)

- `user_muscle_overrides (id, muscle_id TEXT, tau_h REAL, capacity_c REAL, weekly_target_min REAL, weekly_target_max REAL, <SC>)`
- `recovery_snapshots (id TEXT PK, user_id TEXT, at TEXT, params_version INTEGER, state TEXT)`. Not synced.

### 0004_claude.sql (M4)

- `planned_workouts (id, date TEXT, name TEXT, status TEXT, created_by TEXT, rationale TEXT, equipment_profile_id TEXT, variant_group TEXT, doc TEXT, engine_warnings TEXT, <SC>)`
- `api_keys (id TEXT PK, user_id TEXT, name TEXT, prefix TEXT, key_hash TEXT UNIQUE, created_at TEXT, last_used_at TEXT, revoked_at TEXT)`. Not synced.

### 0005_skills.sql (M5)

- `skills (id TEXT PK slug, name, kind, straight_arm INTEGER, description, ref_version INTEGER)`
- `skill_steps (id TEXT PK slug, skill_id, sort INTEGER, exercise_id TEXT, name, criterion TEXT, ref_version)`
- `skill_step_prereqs (step_id, requires_step_id, PRIMARY KEY(step_id, requires_step_id))`
- `user_skill_goals (id, skill_id, current_step_id, active INTEGER, started_at TEXT, step_history TEXT JSON DEFAULT '[]', <SC>)`
- `skill_measurements (id, skill_id, step_id, metric TEXT, value REAL, unit TEXT, at TEXT, <SC>)`

### 0006_health.sql (M6)

- `activities (id, hk_uuid TEXT, type TEXT, started_at, ended_at, distance_m REAL, hr_avg REAL, hr_max REAL, ascent_m REAL, descent_m REAL, intensity_override TEXT, <SC>)`
- Unique index on `(user_id, hk_uuid)`.

### 0011_activity_dedupe.sql (v1.1 §2)

- `activities` gains `meta TEXT JSON` (synced, client-written: `source_bundle_id`, `source_name`, `device_name`,
  `device_model`, `product_type` from HealthKit) and `duplicate_of TEXT` (server-owned, in `SERVER_ONLY_COLUMNS`:
  never accepted from a push, always pulled). See §14a.

### 0008_gtg.sql (M8)

- `gtg_programs (id, exercise_id, reps_per_set INTEGER, window_start TEXT 'HH:MM', window_end TEXT, interval_min INTEGER, weekdays TEXT JSON [1..7 ISO], active INTEGER, current_max INTEGER, max_tested_at TEXT, <SC>)`
- `gtg_sets (id, program_id, exercise_id, reps INTEGER, status TEXT, at TEXT, <SC>)`

### 0009_protein.sql (M9)

- `foods (id TEXT PK, user_id TEXT NULL, source TEXT NOT NULL DEFAULT 'custom', name, brand, barcode, protein_per_100g REAL NOT NULL, kcal_per_100g REAL, servings TEXT NOT NULL DEFAULT '[]', ref_version INTEGER, created_at, updated_at, deleted_at, server_seq)` + `idx_foods_barcode`
- `food_logs (id, at TEXT, food_id TEXT, grams REAL, protein_g REAL NOT NULL, kcal REAL, note TEXT, <SC>)` + `idx_food_logs_at (user_id, at)`
- `saved_meals (id, name, items TEXT, <SC>)`
- Food wire object: `{ id, source, name, brand, barcode, protein_per_100g, kcal_per_100g, servings: [{ label, grams }] }` (+ `ref_version` for reference rows)

M7 (mobility) has no migration. Its data lives in `exercises`, `routines.doc.guided` and `sets`.

## 5. Sync

**Registry:** `backend/src/db/sync-tables.ts`:

```ts
export interface SyncTableDef { columns: readonly string[]; json: readonly string[]; bool: readonly string[]; naturalKey?: readonly string[] }
export const SYNC_TABLES: Record<string, SyncTableDef> = { /* one entry per synced table; each milestone adds its own */ };
```

- `columns` lists every column except the SC columns, which the service handles itself.
- M1 registers `user_settings`, `equipment_profiles`, `exercises` (custom rows only), `routine_folders`, `routines`, `workouts`, `workout_exercises`, `sets`.

**Protocol:** `POST /v1/sync`.

```ts
SyncRequest  = { cursor: number /* int >= 0 */, changes: { table: string, row: Record<string, unknown> }[] /* max 500 */,
                 contract?: number /* client sync contract version; absent = 3 (§19) */ }
SyncResponse = { cursor: number, has_more: boolean,
                 changes: { table: string, row: Record<string, unknown> }[],   // max 250 per page
                 rejected: { table: string, id: string, reason: string }[] }
```

**Server rules:**
1. Unknown tables are rejected, and unknown columns are ignored.
2. `row.user_id` is always overwritten with the authenticated user's ID.
3. If the `id` exists and belongs to another user, the row is rejected (`forbidden`).
3a. **Natural keys (M6):** if the table's `naturalKey` columns match another row of the same user with a different `id` (on the server, or earlier in the same push), the row is rejected with reason `duplicate: <cols> already used by <id>`. `activities` uses `naturalKey: ['hk_uuid']`.
4. **Upsert** when no row exists, or when `incoming.updated_at >= existing.updated_at`. Otherwise the change is skipped, which is not a rejection: the newer server row is returned by the pull.
5. Every applied row gets a fresh `server_seq` from `allocateSeq`.
6. The pull runs after the push. It returns rows with `server_seq > cursor` across all tables, ordered by `server_seq`, with a limit of 250 (Workers Free allows 10 ms of CPU per request), and `cursor = max server_seq returned`. It includes the client's own just-pushed rows, which is harmless and confirms the push.
7. **Tombstones:** rows with `deleted_at` set are synced like any other row, and are never hard-deleted in M1–M9.

**Client loop:**
1. Push dirty rows in batches of up to 500. A `user_settings` row that has never been pulled is held back until step 2 is done, then sent merged with the server's row.
2. Pull while `has_more`.
3. Save `cursor` to `UserDefaults` key `eddy.sync.cursor`. It only counts for the store it was saved with: when the store's own id (`StoreMark`) differs from `eddy.store.mark`, the app clears the cursor and the reference version at launch and downloads everything again.

## 6. REST endpoints (all under `/v1`, all require `Authorization: Bearer <access>` except `/auth/*`)

| Milestone | Method + path | Body / query | Response |
|---|---|---|---|
| M1 | POST `/auth/apple` | `{ identity_token, email? }` | `{ access_token, refresh_token, expires_in, user_id }` |
| M1 | POST `/auth/refresh` | `{ refresh_token }` | same (rotates the refresh token) |
| M1 | POST `/auth/dev` | `{ apple_sub }` (404 unless `DEV_AUTH=1`) | same |
| M1 | POST `/sync` | §5 | §5 |
| M1 | GET `/reference?since=<int>` | | `{ version, muscles: [...], exercises: [...], skills?, skill_steps?, skill_step_prereqs?, foods? }`. Returns `{ version }` only when `since >= version` |
| M1 | GET `/exercises/:id/substitutes?profile=<id>` | | `{ substitutes: [{ exercise_id, name, score }] }` (max 10) |
| M1 | POST `/import/hevy/preview` | `text/csv` body | `{ import_id, workouts: n, sets: n, unmatched: [{ hevy_name, suggestions: [{ exercise_id, name, score }] }] }` |
| M1 | POST `/import/hevy/commit` | `{ import_id, mappings: { [hevy_name]: exercise_id } }` | `{ imported_workouts, skipped_duplicates, updated_workouts, remapped_exercises }` |
| M2 | GET `/exercises/:id/progress` | | `{ exercise_id, tracking_type, e1rm: [{ at, value, approximate }], best_sets: [{ at, workout_id, set_id, weight_kg, reps, hold_s, e1rm }], prs: [{ kind: heaviest_weight\|best_e1rm\|best_volume_set\|longest_hold\|most_reps_at_weight, value, at, workout_id, set_id, weight_kg, reps, hold_s }], volume: [{ week /* local Monday */, kg }] }` (404 `not_found` with `details.suggestions`) |
| M2 | POST `/photos` (multipart), GET `/photos/:id` | | |
| M2 | GET `/export/workouts.csv` | | CSV |
| M3 | GET `/training-state` | | `TrainingState` (§7) |
| M4 | POST `/plans/validate` | `{ date, doc, equipment_profile_id? }` | `{ warnings: Warning[] }` |
| M4 | GET/POST `/api-keys`, DELETE `/api-keys/:id` | | |
| M5 | GET `/skills/:id/progress` | | `SkillProgress` (zod in `backend/src/shared/skills.ts`); 404 `not_found` with `details.suggestions` for unknown skills |
| M9 | GET `/foods/search?q=`, GET `/foods/barcode/:code` | | `{ foods: (Food & { confidence: 'high' \| 'low', warning? })[] }` (confident custom/AFCD first, low last) / `{ food: Food \| null }` |

**Import preview state:** the parsed import is held in D1 table `import_jobs (id, user_id, payload TEXT, created_at)`, which is part of the M1 migration and not synced. It is deleted on commit, or when older than 24h.

## 7. Engine contracts (M3 defines; M5, M6, M7, M8 and M9 extend)

```ts
// engine/types.ts
export interface MuscleParams { id: string; tauH: number; capacityC: number; weeklyMin: number; weeklyMax: number }
export interface FatigueEvent { at: number /* epoch ms */; muscleId: string; poolA: number; poolB: number; hardSets: number /* fractional, for volume */ }
export type ActivityType = 'run'|'walk'|'cycle'|'swim'|'yoga'|'flexibility'|'other';                     // M6
export interface EngineActivity { id: string; type: ActivityType; startedAt: number; endedAt: number;    // M6
  distanceM: number | null; hrAvg: number | null; hrMax: number | null; ascentM: number | null; descentM: number | null;
  intensityOverride: 'light'|'moderate'|'hard' | null }
export interface EngineInput {
  now: number; timezone: string; trainingStatus: 'trained' | 'untrained';
  muscles: MuscleParams[]; exercises: Map<string, EngineExercise>;
  sets: EngineSet[]; gtgSets: EngineGtgSet[]; activities: EngineActivity[];
  bodyweightKg: number | null; hrRest: number | null; hrMax: number | null; sex: 'male' | 'female' | null;
  proteinGPerKg: number; foodLogs: { at: number; proteinG: number }[];
  skillGoals: EngineSkillGoal[]; skillMeasurements: EngineSkillMeasurement[];
  gtgPrograms?: EngineGtgProgram[]; plannedSessions?: EnginePlannedSession[];   // M8, optional
}
// M8: EngineGtgSet { id, at, programId, exerciseId, reps, status: 'done'|'skipped' }
//     EngineGtgProgram { id, exerciseId, repsPerSet, windowStart, windowEnd, intervalMin, weekdays, active,
//                        pausedUntil?, scheduleMode?, minSpacingMin? }   // notifications §9.4, §9.8
//     EnginePlannedSession { id, at /* epoch ms */, mainExerciseIds }
// Each source maps to events; recovery and volume are computed only from events:
export function setEvents(input: EngineInput): FatigueEvent[]        // M3
export function gtgEvents(input: EngineInput): FatigueEvent[]        // M8
export function activityEvents(input: EngineInput): FatigueEvent[]   // M6
export function recoveryAt(events: FatigueEvent[], m: MuscleParams, t: number, status): number  // 0..100
export function readyAt(events, m, from: number, status, threshold = 90): number | null
export function computeTrainingState(input: EngineInput): TrainingState
```

`TrainingState` is exactly the shape in spec §7.6, as a zod schema in `shared/training-state.ts`. Later milestones fill fields that M3 returns as empty arrays or null (`skills`, `activities_7d`, `protein`, `gtg`).

**M8 extension:** each `gtg` entry is `{ program_id, exercise_id, sets_today, reps_today, sets_planned, sets_still_fit, warning: string | null }` (zod `GtgStateEntry`, which replaces M3's `GtgState`). One entry per active program. `warning` is the first `gtg_fatigue` message for a planned session within 48h.

**Stretch dose (M7):**
- `EngineInput.flexibilityGoalMuscles?: string[]` is filled by `engine/load.ts`. It holds, for each active goal on a
  `kind = 'flexibility'` skill:
  - the primary muscles of exercises referenced by the skill's steps;
  - plus `FLEX_SKILL_MUSCLES[skill_id]` (`engine/stretch.ts`).
- `TrainingState.muscles[].stretch_min_7d` is present **only** for those muscles, and is 0 when nothing was done.
- It measures minutes of `stretch`/`mobility` time in (now − 7 d, now] on primary muscles, at full time:
  - `hold_s`, else `duration_s`;
  - per-side tracking with `side` NULL counts ×2;
  - one set is capped at 600 s;
  - all set types count.
- Target is `STRETCH_TARGET_MIN_7D = 10`.
- Stretch and mobility sets add no fatigue events and no weekly hard sets (M3's `isFatiguingSet`).

**Warnings (M4):** `{ code: 'under_recovered'|'over_weekly_max'|'equipment_missing'|'straight_arm_spacing'|'skill_step_jump'|'interference'|'gtg_fatigue', muscle_id?, exercise_id?, message }`. M8 adds `gtg_fatigue`: GTG work (logged plus remaining prompts) leaves a main-session primary muscle below 85%. `validatePlan` drops a `gtg_fatigue` for a muscle that already has `under_recovered` (R6).

**M3 additions (decided in the M3 plan):**
- `EngineInput` also has `templateTargets: Map<string, TemplateTarget>` (`{ repsMin, repsMax, holdS, rirTarget }`, all `number | null`, from the most recent routine; M4 adds plans) and `plateInventory: { barKg: number; plates: { kg: number; count: number }[] }`.
- `readyAt` returns `null` when recovery is already ≥ threshold at `from`. On the wire `ready_at: null` means "ready now".
- `exercises_next[]`: `e1rm_trend: 'up'|'flat'|'down'|null`; `next_target: { action: 'increase_load'|'add_rep'|'add_hold'|'reduce_assist'|'repeat'|'next_progression', weight_kg, added_kg, assist_kg: number|null, reps: int[]|null, hold_s: number[]|null, reps_min, reps_max: int|null, rir_target: int } | null`; `deload_flag?: { reasons: ('e1rm_stall'|'rir_drift'|'recovery_not_rebounding'|'no_deload_8w')[] }`.
- `equipment_profile_today` is the id of the first live equipment profile (order: `sort`, `name`) whose `default_weekdays` include today's ISO weekday in `user_settings.timezone`, else `null` (final review; same rule as iOS `AppModel.todaysProfileId`).
- New fatigue sources are appended in `engine/events.ts` `allEvents(input)`; `computeTrainingState` only reads events from there.
- `engine/load.ts` loads 56 days of sets (8-week deload rule, 28-day novelty look-back). `recoveryAt` sums only events with `0 ≤ t − at ≤ 21 d`.
- `muscles.musclemap_ids` entries are `"<front|back>:<MuscleMap.Muscle rawValue>"`, e.g. `"front:front-deltoid"`.
- `recovery_snapshots` has `UNIQUE (user_id, at)`.
- `SetType` and `TrackingType` are M2's (`engine/e1rm.ts`); `engine/types.ts` re-exports them.

## 8. TemplateDoc

Stored in `routines.doc` and `planned_workouts.doc`:

```ts
export const TemplateSet = z.object({
  type: z.enum(['warmup','normal','drop','failure','negative']),
  reps_min: z.number().int().optional(), reps_max: z.number().int().optional(),
  weight_kg: z.number().optional(), added_kg: z.number().optional(), assist_kg: z.number().optional(),
  hold_s: z.number().optional(), duration_s: z.number().optional(), distance_m: z.number().optional(),
  rir_target: z.number().int().min(0).max(5).optional(),
});
export const TemplateItem = z.object({ exercise_id: z.string(), superset: z.string().optional(),
  rest_s: z.number().int().optional(), notes: z.string().optional(), sets: z.array(TemplateSet).min(1) });
export const TemplateBlock = z.object({ kind: z.enum(['warmup','main','cooldown']), items: z.array(TemplateItem) });
export const TemplateDoc = z.object({ v: z.literal(1), guided: z.boolean().optional(), blocks: z.array(TemplateBlock).min(1) });
```

The Swift mirror lives in `ios/Eddy/Core/Template/TemplateDoc.swift`. It is a `Codable` struct with snake_case `CodingKeys`.

## 9. Seed data (`data/`)

```
data/
  package.json  tsconfig.json
  scripts/fetch-sources.ts        downloads free-exercise-db dist/exercises.json → data/sources/ (gitignored)
  scripts/build.ts                builds everything below; bumps data/version.json { "version": N }
  curated/muscles.json            canonical 22 muscles + params + musclemap_ids
  curated/fedb-muscle-map.json    free-exercise-db muscle name → [{ muscle_id, weight }] (e.g. "shoulders" → front_delts, side_delts)
  curated/exercise-overrides.json per-exercise overrides (muscles, tracking_type, bw_factor, eccentric_heavy, category)
  curated/exercises-extra.json    curated exercises missing from free-exercise-db (calisthenics steps M5, stretches M7)
  skills/*.json                   (M5)
  src/*.ts                        pure transform functions, unit-tested with vitest
  test/*.test.ts
outputs:
  backend/seed/reference.sql      INSERT OR REPLACE for muscles, exercises (user_id NULL), skills…, reference_meta version
  ios/Eddy/Resources/reference.json   { version, muscles, exercises, skills, skill_steps, skill_step_prereqs, foods, routine_templates }
```

- **Exercise IDs:** the slug of the free-exercise-db `id` (lowercase, `_` → `-`), e.g. `barbell-bench-press-medium-grip`. Curated IDs are hand-written slugs.
- **Media:** `media` is a JSON array; every item has `kind`, `source`, an absolute `url` and `credit` (v1.1 spec §5; validated by `data/src/media.ts`):
  - `{ kind: 'image', source: 'fedb_img', url, credit: 'free-exercise-db', license: 'Unlicense' }`: free-exercise-db stills at `https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/<path>`.
  - `{ kind: 'gif', source: 'edb_gif', url, credit: 'ExerciseDB', license: 'non-commercial' }`: hotlinked `https://static.exercisedb.dev/media/<id>.gif`, from the reviewed `data/curated/exercisedb-matches.json` (hand decisions in `exercisedb-review.json`, misses listed in `exercisedb-unmatched.json`).
  - `{ kind: 'video', source: 'youtube', video_id, start_s?, end_s?, url, title, credit }`: hand-picked clips from `data/curated/youtube-media.json`; `credit` is the channel, `url` is `https://www.youtube.com/watch?v=<video_id>` (plus `&t=<start_s>s`) as a fallback link; `start_s`/`end_s` are whole seconds and present only when the demo is a segment.
  - Order in the array is stills, GIF, clip; clients choose the clip, then stills, then the GIF (too low quality to lead; never a thumbnail).
  - **iOS (v1.1 §5):** `MediaItem.decodeList` decodes element by element (unknown `kind`/`source` kept, junk dropped;
    `MediaItem.Kind` is an open string set). `DefaultExerciseMediaProvider` picks YouTube (`source` youtube with
    a valid 11-character `video_id`) > image > GIF and skips anything else. `ExerciseMediaView` (exercise detail and the
    guided player, keyed by the step's exercise) animates GIFs in a `UIImageView` and plays clips through
    `YouTubePlayerView`: a `WKWebView` (non-persistent store, muted inline autoplay looping the start_s–end_s segment, tap to unmute) that loads the IFrame
    Player wrapper from `YouTubeEmbed.html` with base URL `https://api.eddy.au` (origin/Referer, avoiding errors
    152/153), at least 200×200 with YouTube's controls; navigations outside YouTube's frames open outside the app.
- **Routine templates (M7):**
  - `data/curated/routine-templates.json` is built into `reference.json.routine_templates: [{ id, name, description, focus_muscles, doc: TemplateDoc }]`.
  - Bundle-only: not stored in D1 and not returned by `GET /v1/reference`. They are not versioned (`version` does not change when only templates change); the app reads them from the bundle each time.
  - The app copies a template into `routines` only when the user taps "Add to my routines".

## 10. iOS layout and conventions

```
ios/
  project.yml                              XcodeGen: targets Eddy (app), EddyWidgets (widget ext: Live Activity), EddyTests, EddyUITests
  Config/Base.xcconfig                     bundle IDs, simulator signing
  Config/Local.xcconfig                    (gitignored) DEVELOPMENT_TEAM = XXXXXXXXXX
  Shared/RestTimerAttributes.swift         ActivityAttributes shared by app + widget
  Eddy/
    App/EddyApp.swift  App/RootView.swift  App/AppModel.swift (@Observable, owns services)
    Core/Models/*.swift                    SwiftData @Model types
    Core/Sync/{JSONValue,SyncRecord,SyncRegistry,SyncEngine}.swift
    Core/API/{APIClient,APIError,Endpoints}.swift
    Core/Auth/{AuthManager,Keychain}.swift
    Core/Reference/ReferenceLoader.swift
    Core/Template/TemplateDoc.swift
    Core/Units/UnitFormatter.swift
    Core/Util/UUIDv7.swift  Core/Util/ISO8601.swift
    Features/{Today,Train,Library,Workout,Body,History,Fuel,Settings,Import}/...
    Resources/reference.json  Assets.xcassets
  EddyWidgets/RestTimerLiveActivity.swift  EddyWidgetsBundle.swift
  EddyTests/  EddyUITests/
```

**Identifiers:**
- Bundle IDs: `au.eddy.app` and `au.eddy.app.widgets`.
- App group: `group.au.eddy.app`.
- Capabilities: Sign in with Apple, HealthKit (M6), and Push is not needed.

**SwiftData models** (the class name maps to the D1 table):

| Model | Table | Model | Table |
|---|---|---|---|
| `Muscle` | muscles | `Exercise` | exercises (`userId == nil` means reference) |
| `UserSettings` | user_settings | `EquipmentProfile` | equipment_profiles |
| `RoutineFolder` | routine_folders | `Routine` | routines |
| `Workout` | workouts | `WorkoutExercise` | workout_exercises |
| `WorkoutSet` | sets | `BodyMeasurement`, `ProgressPhoto` | M2 tables |
| `MuscleOverride` | user_muscle_overrides | `PlannedWorkout` | planned_workouts |
| `Skill`, `SkillStep`, `SkillGoal`, `SkillMeasurement` | M5 tables | `ImportedActivity` | activities |
| `GTGProgram`, `GTGSet` | M8 tables | `Food`, `FoodLog`, `SavedMeal` | M9 tables |

**Model fields:**
- Properties are the camelCase of the columns.
- `id: UUID` for synced rows (`@Attribute(.unique)`), and `id: String` for reference rows.
- Every synced model has `updatedAt: Date`, `createdAt: Date`, `deletedAt: Date?`, `serverSeq: Int`, `needsSync: Bool`.
- Relationships are **not** SwiftData `@Relationship`s. Foreign keys are stored as `UUID`/`String` fields, which keeps sync generic and mirrors the server. Queries use `#Predicate` on the FK.
- `Skill.skillDescription` maps the `skills.description` column (Core Data reserves `description`). `SkillStep.criterionData` holds the criterion JSON and `SkillStep.requiresStepIds` holds the `skill_step_prereqs` edges. `SkillGoal.stepHistoryData` holds `step_history`.

**Sync protocol on iOS:**

```swift
protocol SyncRecord: PersistentModel {
  static var tableName: String { get }
  var syncId: String { get }            // lowercase wire id; UUID models return id.wireString, Exercise returns its String id
  var createdAt: Date { get set }
  var updatedAt: Date { get set }
  var deletedAt: Date? { get set }
  var serverSeq: Int { get set }
  var needsSync: Bool { get set }
  func toRow() -> [String: JSONValue]
  static func apply(row: [String: JSONValue], in context: ModelContext) throws   // upsert by id, last-writer-wins
  static func fetchDirty(in context: ModelContext) throws -> [Self]              // concrete #Predicate per model
}
enum SyncRegistry { static let types: [any SyncRecord.Type] }   // each milestone appends
```

- **Deviation (M1b):** the identity requirement is `syncId: String`, not `id: UUID`, because `Exercise` is synced (custom rows) yet keeps `id: String` so reference slugs and custom UUIDv7 ids share one model. `fetchDirty(in:)` exists because SwiftData cannot evaluate a `#Predicate` through a protocol requirement.

- Every local mutation sets `updatedAt = .now` and `needsSync = true` through `func touch()` in a `SyncRecord` extension.
- Deleting sets `deletedAt` and calls `touch()`. SwiftData rows are never deleted.

**Other conventions:**
- **Units:** `UnitFormatter` converts kg ↔ lb for display and input only. Stored values are always kg.
- **API base URL:** resolved in `AppConfig.apiBaseURL()`: `http://localhost:8787` for Debug Simulator builds, `https://api.eddy.au` otherwise (including Debug on a physical iPhone). Override with the launch argument `-eddy-api-base-url <url>` or env `EDDY_API_BASE_URL`. The dev sign-in button shows only in Debug Simulator builds.
- **Tests:**
  - `xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2'`
  - run `xcodegen generate --spec ios/project.yml` first.
- **Dev auth:** the Debug build shows a "Dev sign-in" button that calls `/v1/auth/dev`, so the simulator works without SIWA provisioning.

## 11. Manual prerequisites (the user must do these; plans must not block on them)

1. **Apple Developer portal:**
   - App ID `au.eddy.app` with Sign in with Apple, HealthKit and App Groups.
   - Widget ID `au.eddy.app.widgets`.
   - Services ID `au.eddy.web` (M4) with return URL `https://api.eddy.au/oauth/apple/callback`.
   - A Sign in with Apple key (.p8) for the web client secret (M4).
2. **Cloudflare:** the `eddy.au` zone added to the account (for the custom domain), then `wrangler secret put SESSION_SECRET`, and (M2) `wrangler r2 bucket create eddy-media` once before the first M2 deploy. (M4) The `OAUTH_KV` namespace (title `eddy-api-OAUTH_KV`) exists and its id is in `backend/wrangler.jsonc`; for web Sign in with Apple, `wrangler secret put APPLE_TEAM_ID`, `APPLE_KEY_ID` and `APPLE_PRIVATE_KEY` (the .p8 contents).
3. **Local:** put the Team ID in `ios/Config/Local.xcconfig` for device builds.

Plans deliver code that runs and is tested locally, on the simulator with dev auth and with `wrangler dev`. Deployment steps check these prerequisites and skip with a clear message when they are missing.

## 12. Additions from M1a (backend foundation)

1. **Tooling pin:** Vitest 3 requires `@cloudflare/vitest-pool-workers` 0.12.21 (the last Vitest 3 release). Its workerd is dated 2026-03-10, so `compatibility_date` is `2026-03-01`. Upgrading to Vitest 4 moves both.
2. **Error code** `internal` (500) for unexpected exceptions.
3. **Equipment vocabulary** (`exercises.equipment`, `equipment_profiles.equipment`): `barbell, ez_bar, dumbbell, kettlebell, cable, machine, bands, medicine_ball, exercise_ball, foam_roller, bench, pull_up_bar, dip_bars, rings, parallettes, squat_rack, box, back_extension_bench, ghd, landmine, sled, trap_bar, suspension_trainer, other`. `[]` means bodyweight. `parallettes` was added for M5 (reconciliation R2); the eight before `other` were added by the backlog batch (#29 - Equipment model). Synonyms accepted by `normaliseEquipment`: `power_rack`/`rack` → `squat_rack`, `step`/`plyo_box` → `box`, `hyperextension`/`45_degree_bench` → `back_extension_bench`, `glute_ham` → `ghd`, `trx`/`suspension` → `suspension_trainer`. Source of truth: `data/src/vocab.ts`.
4. **Reference rows** (`GET /v1/reference`, `reference.json`) carry every table column in wire format. Exercises include `user_id: null, created_at, updated_at, deleted_at: null, server_seq: 0`. Rows keep the `ref_version` in which they last changed.
5. **Sync:**
   - A column missing from a pushed row is left unchanged on update (DEFAULT on insert).
   - Rejection reasons: `unknown_table`, `invalid_id`, `invalid_updated_at`, `invalid_created_at`, `invalid_deleted_at`, `invalid_value:<column>`, `invalid_doc`, `forbidden`, `constraint: <message>`.
   - `routines.doc` must parse as `TemplateDoc`.
6. **First sign-in** creates `user_settings` (id = user id) with defaults: Rogue band ratings, and plates 25×2, 20, 15, 10, 5, 2.5, 1.25 per side.
7. **Hevy import:**
   - `mappings` is optional.
   - A Hevy superset becomes `workout_exercises.superset = "hevy-<superset_id>"`.
   - Imported cardio sets have `rir = null`.
   - `external_ref = "hevy:<start UTC ISO>|<title>"`.
   - `import_jobs.payload` is gzip+base64 JSON.
   - Matching order: `data/curated/hevy-aliases.json` (Hevy title → exercise id), exact name, alias, saved `hevy_exercise_map`, base name with the qualifier's equipment, then trigram ≥ 0.9 only for an exercise with that equipment and every movement word.
   - Re-import: a workout whose `external_ref` already exists (and is live) is not inserted again; its `workout_exercises` are re-pointed at the current matches with `writeSyncedRows` (sets re-converted when the tracking type changes), unless its live exercises are no longer exactly sorts 0..n-1. `updated_workouts` counts those workouts; `skipped_duplicates` counts the unchanged ones.
8. **Exercise search:** one algorithm in `backend/src/exercises/ranking.ts` (`search_exercises`) and its Swift port `ios/Eddy/Features/Library/ExerciseSearch.swift` (library, swap, Hevy-mapping and GTG pickers via `ExerciseFilter`). Normalise (lowercase, strip diacritics/punctuation, split push-ups/pull-ups/chin-ups/sit-ups/step-ups, singularise, synonyms such as rdl/ohp/db/bb/kb/hspu, two-word forms like "pull down" → "pulldown"); rank exact name, id or alias › name starts with query › whole words › word prefixes › fuzzy (OSA distance 0/1/2 by length) › alias-only; ties by times logged (a logged exercise also moves up one tier, never to exact), fewer words, level, shorter name. Both test suites run `data/test-fixtures/exercise-search.json`; change the two implementations and the fixture together. Lexical only: no semantic search.

## 13. M4 extension points (later milestones extend these; do not fork them)

- **MCP tools:** add one file per tool group under `backend/src/mcp/tools/<group>.ts` that exports `register<Group>Tools(server: McpServer, ctx: ToolContext): void`, then append it to `MCP_REGISTRARS` in `backend/src/mcp/registry.ts`. Tools call services, wrap their bodies in `run(async () => …)` from `mcp/result.ts`, declare `inputSchema: z.object({...})` (zod 4 with `@modelcontextprotocol/server@2.0.0`), and read the user from `ctx.userId`. There is no `McpAgent`, no `this.props` and no MCP Durable Object.
- **MCP tests:** `backend/test/mcp-harness.ts` provides `connectDirect(userId)`, `connectWithToken(token)`, `callJson(client, name, args)` and `callError(client, name, args)`.
- **Plan rules:** append a `PlanRule` to `PLAN_RULES` in `backend/src/engine/validate-plan.ts` (M5: `straight_arm_spacing`, `skill_step_jump`; M6: `interference`). Rules receive a `PlanRuleContext` (`engine`, `exercises` with `straightArm`, `profile`, `plan`, `earlierPlans`, `eventsBefore`, `eventsWithPlan`, `trainedMuscles`, `muscleParams`, `timezone`). `eventsBefore` never contains the candidate plan's own sets (R6).
- **Projection event sources:** there is no separate list. `projectEvents` calls M3's `allEvents(input)` in `backend/src/engine/events.ts`, so M6 (`activityEvents`) and M8 (`gtgEvents`) append there once and both the training state and plan validation see the new source. A plan that says "append to `PROJECTION_EVENT_SOURCES`" means this.
- **Server-side writes to synced tables:** use `writeSyncedRow(db, userId, table, fullRow)` from `backend/src/db/server-write.ts` (it reserves the `server_seq` inside the write, like M1's sync).
- **Actionable errors:** throw `ApiError` with a message that says how to fix the call. Unknown exercise ids go through `assertKnownExercises` / `requireExercise` in `backend/src/exercises/resolve.ts`.
- **Request bodies:** parse with M1's `readJson(c, schema)` (`backend/src/lib/http.ts`); there is no `lib/body.ts`.

## 14. M6 additions (Apple Health)

- **Engine:** `engine/cardio.ts` (TRIMP, SE, muscle weights, descent damage into pool B, `activityEvents`,
  `activitiesSummary7d`) feeds M3's `allEvents`, so both the training state and plan projection see activities.
  `activities_7d` is always an object: `run_km`/`run_min` over runs started in the last 7 × 24 h (UTC instants, no
  time-zone bucketing) and `last_hard_run_at` = start of the latest hard (SE ≥ 3) or long (> 90 min) run in the 90 loaded
  days. `hr_max` defaults to `208 − 0.7 × age` from `birth_year`.
- **Plan rules:** `PlanValidationInput.otherPlanned?: PlannedSessionRef[]` (planned/started sessions from the day before
  to the day after, never before today, excluding the candidate's own `variant_group`) is read only by
  `interferenceRule`; it never enters the projection. Interference compares a heavy leg candidate with imported runs,
  neighbouring planned runs and runs in the same doc, and a candidate containing a hard run with neighbouring planned
  and logged heavy leg sessions. Soft warnings start with `Soft warning: `.
- **MCP:** `get_activities(from, to)` (`mcp/tools/activities.ts`, local dates, at most 366 days).
- **iOS:** `HealthService` protocol (`Core/Health/`) with `HealthKitService` as the only HealthKit code and
  `DisabledHealthService` for UI tests. `ImportedActivity` syncs `activities`; a pulled row merges a local row with the
  same `hk_uuid` (local copy becomes a local-only tombstone). Finished Eddy sessions are written to Health once (tagged
  with `HKMetadataKeyExternalUUID` = workout id), only for `source == 'app'` workouts that end after Health was
  connected. `WorkoutSession.finish()` posts `.eddyWorkoutFinished`.

## 14a. v1.1 §2 additions (cross-source activity de-duplication, Apple Health sources only)

- **Rule:** `backend/src/activities/dedupe.ts` (`computeDuplicates`, pure). (1) A live activity of type `other` that
  overlaps a finished, live Eddy workout (any `source`, incl. `hevy_import`) by ≥ 50% of the shorter duration gets
  `duplicate_of = <workout id>`. (2) Remaining activities with the same family (run, walk, cycle, swim,
  yoga+flexibility = mobility, other), starts within ±5 min and durations within 20% of the longer one: the best
  source is kept (Apple Watch: `product_type` `Watch…`, `device_model` `Watch` or a device name containing "Apple
  Watch"; then a `source_bundle_id` starting `com.strava.`; then others; ties → earlier `created_at`, then smaller id)
  and the others get `duplicate_of = <kept activity id>`.
- **When:** `applyChanges` (after pushed `activities`/`workouts` rows land, before the pull), `writeSyncedRow` on
  those two tables, and a Hevy commit. Re-evaluation covers activities starting within 24 h of the changed rows and
  of the rows they hide (so a deleted winner or workout releases its duplicates). Only `duplicate_of` and
  `server_seq` change; `updated_at` keeps the client's value.
- **Readers:** `loadActivityRows` skips duplicates unless `includeDuplicates`, so the engine, training state and
  interference never count them. MCP `get_activities(from, to, include_duplicates?)` adds `duplicate_of` and
  `source_name`.
- **iOS:** `HealthKitService` fills `HealthWorkout.meta` (`ActivityMeta`: `HKSource` bundle id and name,
  `HKSourceRevision.productType`, `HKDevice` name and model); `ImportedActivity.metaData` keeps the JSON verbatim and
  pushes it as `meta`. `duplicateOf` is read on pull and never pushed. History › Runs & activities hides duplicates
  (`ImportedActivity.listed`) and shows a "Show duplicates" toggle only when some exist. No on-device math reads
  activities (recovery, load and volume come from the server's training state). Strava-app Health workouts are
  imported (no Strava API: they are the only copy).


## 15. M8 additions (grease the groove)

- **Engine:** `engine/gtg.ts` — `gtgEvents` (done sets; above `GTG_EASY_FRACTION` (0.6) of the estimated max,
  `role × E(estimated max − reps)` into pool A and `hardSets = role` when that RIR ≤ 4; at or below 0.6 of the max, or
  when no max is known, `role × GTG_FALLBACK_EFFORT` (0.15) and `hardSets: 0`;
  pool B 0; see spec §7.1 and `gtgEstimatedMax`, which reads `EngineGtgProgram.currentMax`/`maxTestedAt`) is appended to
  `allEvents`; `gtgPromptTimes` (wall-clock grid in the user's zone, nonexistent DST times skipped, repeated ones once;
  adaptive to the day's logged sets since the notifications §9.8 change, see §18);
  `gtgSessionWarnings`/`gtgState` (`TrainingState.gtg`, one entry per active program); `suggestRepsPerSet = max(1,
  round(0.5 × max))`. `engine/load.ts` loads GTG programs, 22 days of GTG sets and planned sessions in the next 2 local
  days, plus the exercises of all three (they may never have been logged in a workout). GTG windows never cross
  midnight (`window_end > window_start`); such programs produce no prompts.
- **Plan rule:** `gtgFatigueRule` (last in `PLAN_RULES`).
- **MCP:** `create_gtg_program`, `update_gtg_program` (current_max returns `suggested_reps_per_set`, never changes
  `reps_per_set`), `get_gtg_summary(days)` in `mcp/tools/gtg.ts`. Limits: reps 1–100, interval 15–480 min.
- **iOS:** `GTGProgram`/`GTGSet` (synced; wiped on sign-out). `GTGNotificationService` keeps a rolling 72 h of
  `UNCalendarNotificationTrigger` requests (`gtg.<epoch>`, merged per instant) within
  `min(56, 60 − other pending)`, serialised so overlapping reschedules cannot interleave; an unfinished app workout or
  a guided session suppresses prompts until local midnight. `GTGNotificationDelegate` is the app's only
  `UNUserNotificationCenterDelegate`; its actions (Done / Skip / Other reps…, no `.foreground`) write through the
  `GTGLogStore` `@ModelActor` and then sync. The BGAppRefresh task is M6's `au.eddy.app.refresh`.

## 16. M9 additions (protein)

- **Foods:** `backend/src/foods/` — `types.ts` (zod `Food` wire object), `barcode.ts` (`normalizeBarcode` 8–14
  digits, `barcodeVariants` UPC-A ⇄ EAN-13 ⇄ GTIN-14, `barcodeKey`), `rank.ts` (mirrored by iOS `FoodRanker`),
  `repo.ts` (D1 search over global rows plus the caller's live custom foods; barcode cache across variants;
  `cacheFoods` writes only `off`/`usda` global rows), `off.ts` (product v2 + search-a-licious, UA
  `Eddy/1.0 (+https://api.eddy.au)`), `usda.ts` (`USDA_API_KEY` or `DEMO_KEY`), `service.ts` (local first; OFF, then
  USDA only while fewer than 8 results; 502 `upstream_error` only when nothing was found and every attempted upstream
  failed; barcode: cache → OFF → USDA, a clean miss is `{ food: null }`), `routes.ts`, `protein-service.ts`.
  Upstream calls time out after 5 s and send only the query or barcode.
- **Engine:** `engine/protein.ts` `proteinSummary` fills `TrainingState.protein` (local days in the user's zone);
  `engine/load.ts` `loadFoodLogs` (9 days) and `loadProteinContext`.
- **MCP:** `log_food(items[{ name, grams?, protein_g?, kcal?, food_id? }], at?, dry_run?)` (atomic; quick add when
  `protein_g` without `food_id`; seqs reserved in the write batch) and `get_protein_log(from?, to?)` (≤ 92 days),
  in `mcp/tools/protein.ts`.
- **Data:** `data/src/foods/` + `scripts/fetch-afcd.ts`. AFCD rows are versioned with the rest of the reference
  (`BuildInputs.foods`); `reference.sql` gets the FSANZ notice as `--` comments and one INSERT per food.
- **iOS:** `Food` (reference/cached, local `lastUsedAt`), `CustomFood`/`FoodLog`/`SavedMeal` (synced; wiped on
  sign-out, which also clears `lastUsedAt`). `ProteinMath` mirrors the engine for the instant ring. `FoodCatalog`
  searches offline on every keystroke; online search only on submit. `BarcodeLookup` is local first, then the
  Worker. Settings → Protein (1.2–2.2 g/kg) writes through `SettingsStore.setProteinGPerKg`.

## 17. v1.1 additions (Claude controls everything: MCP parity)

Spec: [../specs/2026-10-05-eddy-v1.1-design.md](../specs/2026-10-05-eddy-v1.1-design.md) §3. Strava is withdrawn, so `get_strava_status` is not built.

- **Migration `0010_today_profile.sql`:** `user_settings.today_profile TEXT` (JSON `{ "date": "YYYY-MM-DD", "profile_id": "<equipment_profiles.id>" }` or NULL), a JSON column in `SYNC_TABLES.user_settings`. `TrainingState.equipment_profile_today` uses it when `date` is today in the user's timezone and the profile is live; otherwise the `default_weekdays` rule. Malformed values read as unset (`engine/load.ts parseTodayProfile`, `engine/state.ts equipmentProfileToday`).
- **iOS contract fixture:** `SYNC_TABLES` columns not yet modelled by iOS are listed in `IOS_PENDING_COLUMNS` (`db/sync-tables.ts`; now empty) and left out of `ios/EddyTests/Fixtures/sync-tables.json` by `pnpm sync-tables:export`. Pushes that omit the column leave it unchanged (§12.5).
- **iOS today_profile:** `UserSettings.todayProfileDate`/`todayProfileId` (the wire `{ date, profile_id }`; malformed reads as unset). The Today variant picker writes it through `AppModel.pickTodaysProfile` (user's local date) and syncs; `AppModel.todaysProfileId` prefers a live picked profile for today's date, then the weekday rule. The old UserDefaults key `eddy.today.profileId` is no longer read.
- **Server writes:** `writeSyncedRows(db, userId, [{ table, row }])` (`db/server-write.ts`) upserts up to 200 full rows in one D1 batch with their seqs reserved in it; `writeSyncedRow` delegates to it. `liveRowsWhere` and `requireLiveRow` are the user-scoped reads. Deletes are tombstones (`deleted_at`); a deleted workout tombstones its `workout_exercises` and `sets`.
- **Id-or-name lookups:** `resolveNamed` (`lib/resolve-named.ts`) for custom foods, saved meals, routines, routine folders and custom exercises; unknown values answer with did-you-mean names and ids. Equipment profiles keep `resolveEquipmentProfile`; exercises keep `requireExercise`/`assertKnownExercises`; equipment names go through `shared/vocab.ts normaliseEquipment` (a copy of `data/src/vocab.ts`, kept equal by `test/vocab.test.ts`).
- **`get_workout_history`** sets now carry `id` and exercises carry `workout_exercise_id`.
- **New MCP tools** (one file per group under `mcp/tools/`, all appended to `MCP_REGISTRARS`):

  | Group (file) | Tools |
  |---|---|
  | Workouts (`workouts.ts`, `workouts/service.ts`) | `log_workout` (exercises → sets; every tracking type, `side` left/right/both with per-side default both, set types, `rir`, `rir_estimated`, `is_max_test`, `completed_at`; `started_at`/`ended_at` default to a session ending now at 3 min per set, min 10; `source = 'claude'`, `ended_at` never NULL; `planned_workout_id` marks the plan `done`), `update_workout`, `delete_workout` (reopens a done plan no other workout fulfils), `add_sets`, `update_set`, `delete_set` (removes an emptied exercise entry) |
  | Settings (`settings.ts`, `settings/service.ts`) | `get_settings` (every field + `equipment_profile_today: { id, name, source: picked\|weekday }`), `update_settings` (IANA timezone, `units` metric\|imperial, `sex` male\|female\|null, `birth_year` 1900–now−5, `training_status`, `preferred_training_time` HH:MM, `hr_rest` 30–120, `hr_max` 100–230 with rest < max, `protein_g_per_kg` 1.2–2.2, `bar_kg` 0–50, `plates [{kg,count}]`, `bands [{color,kg}]`, `default_rest_s` 0–900, `preferences` merged with null deleting a key) |
  | Equipment (`equipment.ts`) | `create_equipment_profile`, `update_equipment_profile`, `delete_equipment_profile`, `set_today_equipment_profile(profile \| null, date?)` |
  | Body (`body.ts`, `workouts/body.ts`) | `get_body_measurements(kind?, from?, to?, limit?)`, `log_body_measurement` (lb/in converted; weight 20–400 kg, body_fat 2–70 %, lengths 10–300 cm; `source = 'claude'`), `delete_body_measurement` |
  | Food (`food.ts`, `foods/manage-service.ts`) | `update_food_log` (grams recompute protein/kcal), `delete_food_log`, `create_custom_food`, `update_custom_food`, `delete_custom_food`, `list_saved_meals`, `create_saved_meal` (items resolved like `log_food`), `delete_saved_meal`, `log_saved_meal(meal, at?, servings?)` |
  | Skills and GTG (`skill-logging.ts`, `skills/manage.ts`) | `log_skill_measurement` (metric/unit/step default from the goal's current step), `delete_skill_goal`, `log_gtg_set(program_id \| exercise_id, reps?, skipped?, at?)` |
  | Muscles (`muscles.ts`, `settings/muscles.ts`) | `get_muscle_params`, `set_muscle_override` (`OVERRIDE_BOUNDS`, null resets a field, one live row per muscle), `reset_muscle_override(muscle_id \| "all")` |
  | Routines (`routines.ts`) | `delete_routine`, `create_routine_folder`, `rename_routine_folder`, `delete_routine_folder(folder, delete_routines?)` |
  | Custom exercises (`custom-exercises.ts`, `exercises/custom.ts`) | `create_custom_exercise` (UUID id, `source = 'custom'`), `update_custom_exercise`, `delete_custom_exercise` |
  | Activities (`activity-edits.ts`) | `set_activity_intensity(activity_id, light\|moderate\|hard\|null)` |

- **Tests:** `test/mcp-*-tools.test.ts`, one file per group, each with a second-user isolation test.
- **Migration `0012_dumbbell_increment.sql`:** `user_settings.dumbbell_increment_kg REAL NOT NULL DEFAULT 2` (kg per
  dumbbell; synced; MCP `get_settings`/`update_settings`, 0 < value ≤ 10; iOS Settings → Workout → Dumbbell step).
  Dumbbell weights are logged as the **total** of both dumbbells, so `loadGrid` gives exercises whose equipment
  includes `dumbbell` (and not `barbell`) the grid `{ base: 0, step: 2 × dumbbell_increment_kg }` (32 → 36 at 2 kg);
  `PlateInventory.dumbbellIncrementKg`. The iOS weight field of those exercises shows the placeholder `kg total`.
- **next_target inputs:** working sets with no reps (holds: no hold time), e.g. Hevy negatives logged as timed sets,
  are ignored; a session with none falls back to the previous session (`progression.ts latestWorkingSets`).

## 18. Notifications additions (docs/superpowers/specs/2026-10-06-notifications-design.md)

- **Migration `0013_notifications.sql`:** `user_settings.notifications TEXT` (JSON `NotificationPrefs`, NULL = every
  default; the zod source of truth is `backend/src/settings/notifications.ts`, mirrored by iOS `NotificationPrefs`
  with the same ranges). Unknown keys are kept at every level. Sync rejects invalid prefs with `invalid_notifications`.
  `gtg_programs.paused_until TEXT` (ISO; prompts before it are skipped by the app and by the engine's prompt
  projection, `EngineGtgProgram.pausedUntil`; validator `invalid_paused_until`). `gtg_sets.prompt_at TEXT` (ISO of the
  answered prompt; `SYNC_TABLES.gtg_sets.naturalKey = ['program_id', 'prompt_at']`, rows with a null key are never
  compared; validator `invalid_prompt_at`; backed by the partial UNIQUE index `idx_gtg_sets_prompt`, and a unique-index
  failure on a natural-key table is reported as the same `duplicate:` rejection). The key is live-only
  (`SyncTableDef.naturalKeyLiveOnly`): tombstones neither block nor claim it, a winning tombstone in the same push
  frees its row's key for the rest of that push (and is written first), and the index is
  `WHERE prompt_at IS NOT NULL AND deleted_at IS NULL`. `activities.hk_uuid` still counts tombstones (a deleted
  HealthKit workout stays deleted when re-imported under a new id). Both ISO columns are normalised on
  push, so the key compares across devices.
- **Migration `0014_plan_start_time.sql`:** `planned_workouts.start_time TEXT` ('HH:MM' local in
  `user_settings.timezone`) and `remind_before_min INTEGER` (0–1440, requires `start_time`). Sync reasons
  `invalid_start_time` and `invalid_reminder` (a non-null reminder must be pushed with a start time in the same row;
  a row pushing `start_time: null` without `remind_before_min` also clears the stored reminder).
  `PlannedWorkoutDto` adds both plus the derived `starts_at` and `remind_at` (never stored). `ValidatePlanRequest` adds
  `start_time`. `update_planned_workout(start_time: null)` also clears the reminder; started/done plans reject changes.
- **Migration `0015_gtg_schedule_mode.sql` (adaptive GTG schedule, spec §9.8):** `gtg_programs.schedule_mode TEXT NOT
  NULL DEFAULT 'rest'` (`'rest'` | `'fit_window'`, reason `invalid_schedule_mode`) and `min_spacing_min INTEGER NOT NULL
  DEFAULT 30` (10–240, reason `invalid_min_spacing`); a pushed row that omits them keeps the stored values. One
  algorithm in `backend/src/engine/gtg-schedule.ts` (`gtgDaySchedule`) and iOS `GTGSchedule.day`, both tested against
  `ios/EddyTests/Fixtures/gtg-schedule-cases.json`: before the day's first answer (a done or skipped set, any source)
  the wall-clock grid; `rest` = latest answer + n × interval inside the window; `fit_window` = the grid's count minus
  done sets spread evenly from the latest answer (or window start) to window end, never closer than
  `min(min_spacing_min, interval_min)` (then fewer, `short`). Anchored prompts are integer ms floored to the minute.
  `gtgPromptTimes(program, from, to, tz, sets = [])` uses it (`EngineGtgProgram.scheduleMode`/`minSpacingMin`, absent
  = rest/30), so `gtg_fatigue` projects the prompts left after the last set. `create_gtg_program`/`update_gtg_program`
  take `schedule_mode` and `min_spacing_min`; `get_gtg_summary` returns both plus `next_prompt_at`, and (open-issues batch) `planned`, `still_fit` and `due_since`.
  **Answered prompts (spec §9.3):** besides the natural key, sync rejects a new `gtg_sets` row with a `prompt_at` when
  a live set of the same program already answered that slot (`gtgAnswersConflict`: another answer whose
  prompt-to-answer span overlaps, or a set without a prompt logged between the prompt and the answer) with reason
  `duplicate: prompt already answered by <id>`; iOS drops its copy as for any `duplicate:`. iOS:
  `GTGProgram.scheduleMode`/`minSpacingMin`, `NotificationScheduler.prompts(…, sets:)` is the single schedule (pending
  prompts, `GTGScheduleInput.nextPrompt`, the GTG day Live Activity), `NotificationCenterClient.deliveredRequests()`
  feeds the stale-prompt cleanup, `GTGLogStore` refuses superseded answers, `SyncEngine.contractVersion` is 3.
- **Session time:** `planStartEpoch(date, hhmm, tz)` (DST gap → later by the gap, repeat → first occurrence; shared
  fixtures `ios/EddyTests/Fixtures/plan-time-cases.json`) places a plan at its `start_time`, else at
  `preferred_training_time` (validation only; no notification uses it). Used by plan validation, interference
  neighbours and GTG upcoming sessions.
- **MCP:** `get_settings` returns `notifications` (defaults applied) and `notifications_note`; `update_settings`
  takes a strict deep-partial `notifications` patch (null leaf resets). `create/update_planned_workout` take
  `start_time` and `remind_before_min`. `update_gtg_program` takes `paused_until` (ISO, `"tomorrow"` = next local
  midnight, null; a past instant is rejected). `create_gtg_program` uses `notifications.gtg.default_window` when the
  window is omitted. `get_gtg_summary` returns `paused_until`.
- **iOS:** `UserSettings.notifications` (raw JSON bytes, empty = null), `PlannedWorkout.startTime`/`remindBeforeMin`,
  `GTGProgram.pausedUntil`, `GTGSet.promptAt`. A `duplicate:` rejection of a `gtg_sets` row that has a `promptAt`
  deletes the local copy instead of recording a `RejectedChange` (other sets keep the `RejectedChange`).
  **Upgrade re-pull:** `SyncEngine.contractVersion` (UserDefaults `eddy.sync.contractVersion`, now 3) names the
  synced columns the build reads. When the stored value differs, the next sync pulls every row again from cursor 0
  before pushing (local rows with newer unsynced edits are kept), then records the version; a fresh store only
  records it. Bump it whenever a build starts reading columns the server already had. Remaining gap: a row edited
  offline in the old build and first pushed by the new one still sends nulls for the new columns.
  Reminder ids are `plan.remind.<plan id>`, or `plan.remind.<date>.<variant_group>` for two or more planned variants. `GTGNotificationDelegate` is now `EddyNotificationDelegate` (typealias
  kept), `GTGNotificationCenter` is `NotificationCenterClient` (typealias kept), `RestTimerAttributes` is replaced by
  `WorkoutActivityAttributes` (the old type stays only to end leftover activities), `AppModel.shared` exists, and the
  GTG hold before planned sessions is computed on the device (`GTGHoldPlanner`). Notification identifiers live in
  `NotificationIdentifiers`; `NotificationPermissionService` is the only caller of `requestAuthorization`.

## 19. Rest days and planned runs (docs/superpowers/specs/2026-10-08-rest-and-run-plans-design.md)

- **Migration `0016_plan_kinds.sql`:** `planned_workouts.kind TEXT NOT NULL DEFAULT 'strength'` (`strength` | `run` |
  `rest`), `activity_id TEXT` (a run plan's matched or hand-linked `activities.id`, NULL = none) and
  `match_locked INTEGER NOT NULL DEFAULT 0` (1 = the user linked or unlinked a run by hand; auto-matching leaves it
  alone). Existing rows read as unmatched, unlocked strength plans. All three are sync columns;
  `match_locked` is an INTEGER 0/1 on the wire (not in `bool`). Until the iOS models add them they are listed in
  `IOS_PENDING_COLUMNS` (pushes that omit them keep the stored value). `SyncTableDef.defaults` gives server-side writes
  (`writeSyncedRows`) `kind = 'strength'` and `match_locked = 0` for a row that leaves them out.
- **`doc` by kind** (`backend/src/shared/plan-docs.ts`): strength keeps the TemplateDoc (§8). Run and rest:

  ```ts
  RunDoc = { v: 1,
    type: 'easy' | 'recovery' | 'tempo' | 'intervals' | 'long' | 'race',
    distance_km?: number,            // 0.1–100
    duration_min?: number,           // 1–600
    pace?: { from: 'm:ss', to: 'm:ss' },  // per km, from <= to; not with hr_zone
    hr_zone?: 1 | 2 | 3 | 4 | 5,
    description?: string,            // <= 500
    notes?: string }                 // <= 500; needs distance_km, duration_min or description
  RestDoc = { v: 1, note?: string }  // <= 300
  ```
  Both are strict: a doc with any other key (e.g. a TemplateDoc's `blocks`) is neither a RunDoc nor a RestDoc.
- **Rules (§3.4):** a rest plan is the only live, non-skipped plan on its date; `create/update_planned_workout`
  return `409 rest_conflict` (ApiError details `{ other_plans }`) either way. Run and rest plans have no variant group
  and no equipment profile; rest plans have no start time or reminder. Engine warning `run_leg_spacing`
  (`engine/run-spacing.ts`): a hard run (tempo, intervals, long, race) less than 24 h from a planned (planned/started,
  at `planStartEpoch`, else preferred_training_time) or logged heavy leg session (>= 6 hard leg sets), on whichever plan is
  written last. Strength-only readers (recovery projection, interference neighbours, GTG upcoming sessions,
  `log_workout(planned_workout_id)`) ignore or refuse run and rest plans.
- **Sync (§6):** reasons `invalid_kind` (an unknown kind, or any change or delete of a stored run or rest plan from a
  client below contract 4), `invalid_match_locked`, `invalid_doc` (the doc does not fit the row's kind, or the stored
  kind when the row omits kind or the client is below contract 4), `invalid_variant_group` (run or rest in a group),
  `invalid_activity` (a newly set `activity_id` that is not the user's live `run` activity on the plan's local date,
  stored or pushed in the same request, or any `activity_id` on a plan that is not a run) and `rest_conflict` (a row that
  becomes live, i.e. new, restored from skipped, undeleted, or moved to another date or kind, on a date with another
  live plan where one of the two is a rest plan; edits to a plan that was already live on its date are accepted). A null
  `kind` or `match_locked` keeps the stored value. User actions are plain pushes: Unlink = `activity_id: null,
  match_locked: 1, status: 'planned'`; Mark done = `status: 'done', match_locked: 0` (activity_id stays null, so a Health
  run that syncs later still attaches); Mark not done = `status: 'planned', match_locked: 1, activity_id: null`; Link =
  `activity_id: <run>, match_locked: 1` (and `status: 'done'`).
- **Run matching (§3.5, `plans/run-matching.ts`):** after every push that writes activities or plans (after the
  duplicate refresh), and after `create/update_planned_workout` of a run (its new and old date), the run plans on the
  touched local dates are reconciled: an unlocked plan whose activity is deleted, a duplicate, not a run or on another
  date loses it (`activity_id` NULL, `done` back to `planned`); then eligible plans (status planned/started/done, no
  activity, not locked) and free live non-duplicate runs of that date are paired: a timed plan only with runs starting
  within 3 h of its `planStartEpoch`, an untimed plan with any run that day (12:00 local for distance); the nearest pair
  is taken first (tie = earlier-created plan, then earlier run), and the plan gets `activity_id` and `status = 'done'`.
  Only `activity_id`, `status` and `server_seq` change; `updated_at` stays the client's (like `duplicate_of`). Each
  UPDATE is guarded by the state it read (match: live run plan, same date, unlocked, no activity, matchable status;
  unmatch: same activity, unlocked), so a concurrent change wins.
- **Contract version 4:** `SyncRequest.contract` (optional int, absent = 3). Pulls for `contract < 4` leave out run and
  rest plans (the cursor still moves past them), and pushes from them cannot change stored run or rest plans (above). iOS `SyncEngine.contractVersion` becomes 4 and sends it on every sync;
  the bump re-pulls from cursor 0, so rows skipped while the build was older arrive then.
- **MCP:** `create/update_planned_workout` take `kind` (default strength), `run` (RunDoc fields, `v` optional) and
  `rest` (`{ note }`); `doc` and `name` are needed only for strength (run names default to the type, rest to "Rest").
  Responses add top-level `kind`; `PlannedWorkoutDto` adds `kind`, `activity_id`, `match_locked` (boolean) and, from
  `get_planned_workouts`, `actual: { activity_id, distance_km, duration_min, pace, pace_min_per_km, hr_avg }` for runs
  (`pace` is `"m:ss"` per km rounded to the second; `pace_min_per_km` the same in decimal minutes, kept for older callers)
  holding a live activity. `get_training_state` adds `upcoming` (today + 6 days, by date and start time, with kind,
  the run doc and activity_id for runs, the note for rest days); `GET /v1/training-state` is unchanged.
- **Prefs:** `NotificationPrefs.gtg.pause_on_rest_days` (bool, default false): the app suppresses GTG prompts, snoozes
  and the GTG day Live Activity on dates with a rest plan.

## 20. Open issues batch (docs/superpowers/specs/2026-10-19-open-issues-batch-design.md)

- **Bug reports (migration 0021):** `bug_reports.kind` (`bug` | `feature`, default `bug`). `POST /v1/bug-reports` and MCP
  `report_bug` take an optional `kind`; a feature is labelled `enhancement` instead of `bug`. The issue's Source line
  follows `telemetry.trigger` (`shake` | `settings`).
- **GTG day state (§4):** a due prompt holds until a set or a skip answers it (the earliest delivered prompt after the
  latest answer, while the window is open). `gtgDayState` (backend) and `GTGSchedule.dayState` (iOS) share the fixture's
  `states`. Training-state `gtg[]` adds `sets_planned` and `sets_still_fit`; `get_gtg_summary` adds `planned`,
  `still_fit` and `due_since`. Notifications schedule only the due-or-next prompt per program and day.
- **Max-test reminders (migration 0022):** `gtg_programs.max_test_interval_days` INTEGER NOT NULL DEFAULT 14, 7..60
  (sync rejects other values with `invalid_max_test_interval`; an omitted column keeps the stored value). Training-state
  `gtg[]` adds `max_test_due` and `max_tested_at` (the later of the program's test and a workout max test);
  `get_gtg_summary` adds `max_test_interval_days` and `max_test_due`; MCP `create/update_gtg_program` take
  `max_test_interval_days`.
- **Contract version 5:** nothing changes on the server; the app bumps it so its re-pull brings intervals an older
  build dropped.
- **GTG days on Strava (migration 0023):** `strava_gtg_uploads` (server-only, `UNIQUE(user_id, gtg_day)`, the same
  columns and outbox semantics as `strava_uploads`). The 15-minute cron first queues every connected user's ended GTG
  days (`enqueueEndedGtgDays`, at most `GTG_ENQUEUE_QUERIES` = 2 queries): a local day is due 60 min
  (`GTG_UPLOAD_GRACE_MS`) after the latest window end of the programs that ran (or the last set, if later), when it
  ended after `connected_at`, looking back `GTG_LOOKBACK_DAYS` = 2. The sweep claims workouts first, then GTG days
  (`GTG_OUTBOX`) with the slots left (`CLAIM_QUERIES` = 2). The activity: every done set with reps > 0 of that day,
  grouped by exercise in first-set order, name "Grease the Groove: Pull-up 6×5, …", WeightTraining, 60 s per set
  (`GTG_SECONDS_PER_SET`), `external_id` `eddy-gtg-<YYYY-MM-DD>`, start = the first set. Auto-upload off at send time
  records the day as skipped. Sets logged after the upload are never added. Disconnecting skips pending GTG rows.
- **Strava visibility per kind (migration 0024, #27 - Strava visibility per type; deployed from main).**
  `user_settings.preferences.strava_visibility` is `{ strength, mobility, max_test, gtg }`, each `feed` | `hidden` |
  `off`; a missing kind or an unknown value is `feed` (`visibilityFor`, `backend/src/strava/visibility.ts`;
  `VISIBILITY_PREF`). A workout's kind is known once its sets are read (`buildWorkoutActivity`): `max_test` when every
  working set (warm-ups aside) is a max test, `mobility` for an all-stretch session (sport type `Workout`), else
  `strength`; a GTG day is `gtg`. `strava_auto_upload` false stays the master switch.
  - `off`: the row is skipped when it comes up (`last_error` `<kind>_off`, e.g. `strength_off`, `gtg_off`); a workout
    queued while all three workout kinds are off is recorded skipped at once (`visibility_off`).
  - `hidden`: the row is sent with `hide_from_home` = 1 (the write before each send, with `sent_at`). Once the activity
    is known, whichever run learns it, `PUT /activities/:id` `{ hide_from_home: true }` (Strava's "mute") runs just
    before the row is marked done, from the stored `hide_from_home`, not the preferences. Eddy never hides the activity
    Strava names as a duplicate of the file (`dedupe_check` `strava_duplicate`), nor a lookup match whose
    `external_id` is not Eddy's (a manual activity has none): such a match on a row sent to be hidden ends done with
    `hidden` `failed` and `last_error` `hide failed: match not Eddy's`.
  - Disconnecting (`forgetConnection`) skips pending rows, but a row with only its hide left ends `done` with `hidden`
    `failed` and `last_error` `hide failed: <reason>`.
  - `hidden` (column): `done`, `failed`, or NULL (not asked for, Strava's duplicate, or not yet). A hide that fails
    with a 5xx or a network error keeps the row pending with its `strava_activity_id`; the next attempt only hides
    (counted and backed off; a 429 waits for Strava's window, uncounted). A 401, 403 or 404, a token the gateway no
    longer gives, `MAX_ATTEMPTS` or `MAX_AGE_MS` ends it `done` with `hidden` `failed` and `last_error`
    `hide failed: …`. Such a row is never `failed` and never sent again.
  - Strava's API cannot make an activity "Only Me": who can see it follows the athlete's own Strava privacy setting.
  - Budgets: `EXTERNAL_CALLS_PER_ROW` = 5 + `POLLS_AFTER_UPLOAD` (the PUT); `D1_QUERIES_PER_ROW` = 8 (the sender reads
    the connection and the preferences in one query, and the hide adds none), so `CRON_BATCH` = 5 and `HOOK_BATCH` = 2.

## 21. Backlog batch (docs/superpowers/specs/2026-10-21-backlog-batch-design.md)

**Sync contract 6** (the app declares it; iOS `SyncEngine.contractVersion` 5 → 6). The server needs nothing from the
number: a missing `doc_rev` is 0, new synced columns have defaults, and a column a push leaves out keeps its stored
value (a null for a NOT NULL column with a default also keeps it). Older clients keep syncing on their contract; an
older client ignores a table it does not know. Migrations, in this order (after `0024_strava_visibility.sql`, below), each with a header comment saying why:

| Migration | Change |
|---|---|
| `0025_exercise_settings.sql` | synced table `user_exercise_settings` |
| `0026_equipment_alternatives.sql` | `exercises.equipment_alternatives` TEXT JSON `string[][]` NOT NULL DEFAULT `'[]'`; synced |
| `0027_workout_exercise_trends_notes.sql` | `workout_exercises.exclude_from_trends` INTEGER NOT NULL DEFAULT 0 (bool on the wire) and `plan_notes` TEXT; synced |
| `0028_plan_doc_rev.sql` | `planned_workouts.doc_rev` INTEGER NOT NULL DEFAULT 0; synced |
| `0029_load_increments.sql` | `user_settings.cable_increment_kg` and `machine_increment_kg` REAL, nullable (null = the engine's default); synced. Sync refuses a value not above 0 or over 20 (`invalid_load_increment`) |
| `0030_coach_structures.sql` | server-only `weekly_schedule_slots`, `limitations`, `coach_tasks` |

**`user_exercise_settings`** (synced; `SYNC_TABLES`, validator `ROW_VALIDATORS.user_exercise_settings`, rejection
`invalid_exercise_settings`). Columns: `id`, `exercise_id` (TEXT NOT NULL), `reps_min`, `reps_max` (INTEGER, null = no
range), `load_increment_kg` (REAL, null), `ignore_next_target` (INTEGER 0/1 NOT NULL DEFAULT 0, `true`/`false` on the
wire), `suppress_warnings` (TEXT JSON array NOT NULL DEFAULT `'[]'`), `preference` (`'avoid'` | `'prefer'` | null),
`max_test_interval_days` (INTEGER, null = off), `reason` (TEXT, null), and the standard sync columns. One *live* row per
user and exercise (a partial unique index on `(user_id, exercise_id)` where `deleted_at IS NULL`; the natural key
`exercise_id`, live rows only, so a tombstone never blocks a new row).
- Rules (`backend/src/shared/exercise-settings.ts` `ExerciseSettingsRow`): `reps_min` ≤ `reps_max` (each 1-100),
  `load_increment_kg` > 0, `max_test_interval_days` a whole number 7-56, `reason` at most 300 characters and **required**
  when `ignore_next_target` is true or `suppress_warnings` is not empty.
- `suppress_warnings` holds only the suppressible codes `equipment_missing`, `e1rm_stall`, `rir_drift`, `no_deload_8w`
  (`SUPPRESSIBLE_CODES`). A safety code such as `under_recovered` or `limitation` is refused.
- Shared type `ExerciseSettings` (camelCase): `exerciseId`, `repsMin`, `repsMax`, `loadIncrementKg`, `ignoreNextTarget`,
  `suppressWarnings`, `preference`, `maxTestIntervalDays`, `reason`.

**Server-only coach records** (`backend/src/shared/coach.ts`; each has `user_id`, `created_at`, `updated_at`; an index
on `user_id`; hard-deleted, no tombstones). In the account export and deleted with the account; the export pages them by
`id`, and an import adds, updates (newer `updated_at` only) or refuses an id of another account.
- `weekly_schedule_slots`: `id`, `weekday` (ISO 1-7), `kind` (`strength` | `run` | `rest`), `routine_id` (strength only),
  `run` (JSON in the RunDoc fields, run only), `start_time` (`HH:MM`), `note` (at most 200 characters), `sort`
  (default 0). A weekday may hold several sessions, but a `rest` slot is alone on its weekday (`WeeklySchedule`).
- `limitations`: `id`, `area` (at most 80), `muscle_ids` (JSON, default `[]`), `exercise_ids` (JSON, default `[]`),
  `status` (`watch` | `active` | `resolved`), `rule` (at most 300), `started_on` (date), `resolved_on` (date, null).
- `coach_tasks`: `id`, `title` (at most 200), `due_on` (date, null), `condition` (at most 300, null), `status`
  (`open` | `done` | `dropped`, default `open`), `outcome` (at most 300, null), `done_at`. At least one of `due_on` and
  `condition` is required (`CoachTask`).
- Account export: `DOCUMENT_SECTIONS` gains `user_exercise_settings` (a synced table, after `saved_meals`), then after
  `hevy_exercise_map` the sections `weekly_schedule_slots`, `limitations`, `coach_tasks`. The iOS fixture
  `account-export.json` lists them.

**Values fixed by the spec**
- Exercise max-test interval: 7-56 days, null = off. Weekend max-test reminder: Saturday 09:00 local, setting default on.
- Strava visibility: `feed` | `hidden` | `off`, default `feed`, kinds `strength` | `mobility` | `max_test` | `gtg` (main's deployed
  0024 and its max-test kind; see the Strava visibility bullet above §21).
- Loaded-hold default cap 45 s; after a progression the hold resets to the template `hold_s`, else 75% of the cap
  rounded to 5 s; the hold step is +2 s.
- `coach_notes` is at most 3,000 characters on write (a stored longer text still reads). `reason` (at most 300) is
  required when `ignore_next_target` or `suppress_warnings` is set.
- New equipment ids: `squat_rack`, `box`, `back_extension_bench`, `ghd`, `landmine`, `sled`, `trap_bar`,
  `suspension_trainer`.
- New plan-warning codes: `avoided_exercise`, `limitation` (both outside `SUPPRESSIBLE_CODES`). New codes decode as
  strings on iOS.
- Snapshot path budget: `SNAPSHOT_QUERY_BUDGET` = 40 queries.
