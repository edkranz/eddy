# Milestone 4: Claude Connector Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A scheduled Claude Code routine (API key) or a claude.ai connector (OAuth + Sign in with Apple) calls Eddy's remote MCP server, reads training state and history, writes today's planned workout with a rationale and engine warnings, and the plan appears in the iOS Today tab ready to start.

**Architecture:** The Worker's default export becomes an `@cloudflare/workers-oauth-provider` `OAuthProvider`. It protects `/mcp` (OAuth access tokens, or `eddy_` API keys through `resolveExternalToken`) and forwards everything else (`/v1/*`, `/oauth/*`) to the existing Hono app. `/mcp` is served by the Agents SDK's **stateless** `createMcpHandler` with an MCP SDK v2 `McpServer` built per request from a registry of tool groups (`backend/src/mcp/registry.ts`). Every tool is a thin wrapper over a service that the REST API also uses. Plan validation is a pure engine function (`engine/validate-plan.ts`) that projects M3's fatigue events forward to the planned session time and runs a registry of rules that M5 and M6 extend.

**Tech Stack:** Cloudflare Workers, Hono, D1, Workers KV, `@cloudflare/workers-oauth-provider@1.2.x`, `agents@0.24.0` (`agents/mcp/server`), `@modelcontextprotocol/server@2.0.0` and `@modelcontextprotocol/client@2.0.0` (tests), zod 4, Vitest with `@cloudflare/vitest-pool-workers`; SwiftUI + SwiftData (iOS 26), Swift Testing.

**Spec:** [docs/superpowers/specs/2026-09-30-aio-fit-design.md](../specs/2026-09-30-aio-fit-design.md) (§5 planned_workouts and api_keys, §7.7, §8, §9, §10 Today, §11, §14 row 4). **Contracts (binding):** [00-contracts.md](00-contracts.md).

## Global Constraints

- Product name **Eddy**. API and MCP host `https://api.eddy.au`; MCP endpoint `/mcp` (streamable HTTP).
- API keys: prefix `eddy_` (contracts §0.2), stored only as a SHA-256 hash, plaintext shown once, revocable (spec §11).
- Web Sign in with Apple: Services ID `au.eddy.web`, return URL `https://api.eddy.au/oauth/apple/callback` (contracts §0.3).
- Wire format: snake_case JSON keys; timestamps ISO-8601 UTC with milliseconds (`2026-09-30T21:04:05.123Z`); local dates `YYYY-MM-DD`; metric units only (kg, m, s) (contracts §3).
- Errors: `{ "error": { "code", "message", "details"? } }`, codes `bad_request` 400, `unauthorized` 401, `forbidden` 403, `not_found` 404, `conflict` 409, `upstream_error` 502 (contracts §2).
- Unknown exercise IDs return up to 3 closest-name suggestions (spec §8); MCP tool errors return actionable text (spec §9).
- Every query is scoped by `user_id` at the data-access layer (spec §11).
- Synced tables carry `user_id, created_at, updated_at, deleted_at, server_seq` and an `idx_<table>_sync` index; every server-side write allocates a fresh `server_seq` with `allocateSeq` (contracts §4, §5). Rows are tombstoned, never hard-deleted.
- Plan validation returns warnings and never blocks a plan (spec §7.7).
- Warning shape: `{ code: 'under_recovered'|'over_weekly_max'|'equipment_missing'|'straight_arm_spacing'|'skill_step_jump'|'interference', muscle_id?, exercise_id?, message }` (contracts §7).
- `DEV_AUTH` is `"1"` only in `.dev.vars` and tests; never set in prod (contracts §2).
- Tooling: pnpm 11, Node 26, TypeScript 5.x strict, Vitest 3 + `@cloudflare/vitest-pool-workers`, Wrangler 4, Xcode 26.2, Swift 6 with `SWIFT_STRICT_CONCURRENCY=complete`, iOS deployment target 26.0, test simulator `iPhone 17 Pro` (iOS 26.2) (contracts §1).
- Running cost about $0: M4 adds only a KV namespace (free tier). It adds no Durable Object.

## Review Focus

1. **A morning routine that runs twice for the same day** (a retry, or chat plus schedule). Expected: no silent duplicate. `create_planned_workout` returns `other_plans_on_date`, and the instructions tell Claude to update the existing plan instead. Pinned by a test in Task 16.
2. **Validating today's plan after the preferred training time has passed** (for example 07:00 preference, run at 10:00). Expected: recovery is projected to *now*, not to a time in the past. Pinned by a test in Task 8.
3. **A revoked API key, a random bearer string, or an expired token in the provider's own `user:grant:secret` format.** Expected: `401` with a `WWW-Authenticate` challenge; the MCP handler never runs. Pinned by tests in Task 11.
4. **Local-day boundaries in the user's timezone** (a session at 23:30 local time, and DST changes). Expected: the session belongs to its local date in history, and the preferred training time converts correctly across DST. Pinned by tests in Task 2 and Task 13.
5. **Claude editing or deleting a plan the user already started or finished.** Expected: `409 conflict` with an actionable message; the user's status is kept. Pinned by tests in Task 9.

## Deviations from the contracts (decided here; Task 11 writes them into 00-contracts.md)

1. **No `McpAgent` and no `MCP_OBJECT` Durable Object.** Cloudflare's docs (MCP handler APIs, updated 2026-07-28) say: "`McpAgent` is deprecated and feature-frozen. Migrate existing `McpAgent` servers to a stateless handler." M4 uses `createMcpHandler` from `agents/mcp/server` with an MCP SDK v2 server factory. The default `legacy: "stateless"` mode still serves 2025-protocol clients (claude.ai, Claude Code): each POST gets a fresh server, and `GET`/`DELETE` return `405`. Eddy's tools need no protocol session, so nothing is lost. Contracts §2 said `apiHandler: EddyMcp.serve('/mcp')`; it becomes `apiHandler: mcpApiHandler`.
2. **The `OAuthProvider` is built lazily per base URL.** workers-oauth-provider 1.2 requires `resourceMetadata.resource` and checks that token audiences match the request URL, so the resource must be `https://api.eddy.au/mcp` in prod and `http://localhost:8787/mcp` under `wrangler dev`. `index.ts` builds one provider per `env.PUBLIC_BASE_URL` (a new var) and caches it at module scope.
3. **OAuth endpoints** live under `/oauth`: `/oauth/authorize` (ours), `/oauth/token` and `/oauth/register` (the provider's). Client ID Metadata Documents are enabled as well as DCR, which needs the `global_fetch_strictly_public` compatibility flag.
4. **Sign in with Apple (web) uses `response_mode=query` with no scopes.** The provider's `beginUpstream()`/`finishUpstream()` bind `state` to a `SameSite=Lax` `__Host-` cookie. Browsers do not send Lax cookies on Apple's cross-site `form_post` POST, so `form_post` would fail the binding. Apple only requires `form_post` when `name` or `email` scopes are requested, and Eddy only needs `sub`, which is in the `id_token` from the code exchange.
5. **Extra MCP tool `get_planning_instructions(date?)`.** It returns the same text as the `morning_plan` prompt. Cloud routines cannot invoke MCP prompts, but they can call tools, so the planning logic still lives in one place on the server.
6. **`training-science.md` is embedded as a generated TypeScript string module** (`backend/src/mcp/generated/training-science.ts`, committed) by `backend/scripts/embed-docs.mjs`. A `--check` mode runs in `typecheck`, so drift fails CI. Wrangler's `Text` module rule was rejected because the Vitest pool and Wrangler resolve non-JS imports differently.

## Assumed from earlier milestones

Each item names the one file in this plan that depends on it, so an executor who finds a different name or shape changes only that file.

**Backend**
- M1 `backend/src/exercises/repo.ts` exports `loadExercises(db, userId): Promise<ExerciseRow[]>`, returning global rows plus that user's custom rows. Rows use column names (`tracking_type`, `straight_arm`, `user_id`, `deleted_at`), and the JSON columns (`equipment`, `muscles`, `aliases`) are either parsed arrays or JSON strings. Used only by `exercises/catalog.ts`, which accepts both forms and camelCase fallbacks.
- M1 `equipment_profiles.equipment` is a JSON array of free-exercise-db equipment strings (`"barbell"`, `"dumbbell"`, `"cable"`, `"body only"`, …) and `default_weekdays` is a JSON array of ISO weekdays. Used by `profiles/service.ts`.
- M1 `SYNC_TABLES` entries list `id` in `columns`. `routines` is `{ columns: [id, folder_id, name, notes, doc, sort], json: [doc] }`, and `user_settings` has `preferences`, `plates` and `bands` in `json`. `SyncTableDef` is exported. Used by `db/server-write.ts`.
- M1 `lib/errors.ts` `errorHandler` maps `ZodError` to `bad_request` and `ApiError` to its status. `ApiError extends Error` and exposes public `status`, `code` and `details` fields, so `.message` is the human message.
- M1 `lib/ids.ts` `uuidv7()`, `lib/time.ts` `nowIso()` and `localDate(iso, tz)`, `db/seq.ts` `allocateSeq(db, userId, n)`, and `auth/middleware.ts` `requireUser` (sets `c.get('userId')`), all as named in contracts §2.
- M1 `test/helpers.ts` exports `createTestUser(env): Promise<{ userId: string; accessToken: string }>`. Tests import `env`, `SELF` and `createExecutionContext` from `cloudflare:test` (Vitest 3 pool). If M1 used the newer `@cloudflare/vitest-plugin`, change only `workerFetch` in `test/m4-fixtures.ts` to `exports.default.fetch` from `cloudflare:workers`.
- M2 `backend/src/exercises/progress.ts` exports `getExerciseProgress(db, userId, exerciseId): Promise<{ e1rm, best_sets, prs, volume }>` (the body of `GET /v1/exercises/:id/progress`). Used only by `mcp/tools/exercises.ts`.
- M3 `backend/src/engine/index.ts` re-exports `setEvents`, `recoveryAt`, `readyAt`, `computeTrainingState` and the types in `engine/types.ts` (contracts §7). `setEvents` only emits events for sets with `at <= input.now` inside the 21-day window, and computes the "new exercise" pool-B rule from `input.sets`. `engine/load.ts` exports `loadEngineInput(db, userId, now: number): Promise<EngineInput>`, with user muscle overrides already applied to `input.muscles`.
- M3 `EngineSet` (in `engine/types.ts`) is `{ id: string; at: number; exerciseId: string; type: 'warmup'|'normal'|'drop'|'failure'|'negative'; side: 'left'|'right'|null; reps: number|null; holdS: number|null; weightKg: number|null; addedKg: number|null; assistKg: number|null; durationS: number|null; distanceM: number|null; rir: number|null; rirEstimated: boolean; isMaxTest: boolean }`. Used only by `engine/plan-sets.ts`. If M3's shape differs, change the object literal in `planToEngineSets` and its test.
- M3 moved the nightly cron into a `scheduled` handler that `index.ts` exports. Task 11 moves it, unchanged, into `backend/src/cron.ts` if it is not already in its own module.
- `backend/tsconfig.json` has `"skipLibCheck": true`. The MCP SDK v2 `.d.mts` files reference `Buffer`, and the backend does not include `@types/node`.

**iOS**
- `Core/Sync/JSONValue.swift`: `JSONValue` is `Codable` and round-trips arbitrary JSON, including `null`. Used through the bridging helpers in `JSONValue+Bridging.swift`, which rely on nothing else.
- `SyncRecord` (contracts §10) provides `touch()` in an extension. `SyncRegistry.types` is an array literal. The app's `ModelContainer` is built from an explicit model list.
- `Core/Template/TemplateDoc.swift`: `TemplateDoc` is `Codable` with snake_case `CodingKeys`.
- `Core/API/APIClient.swift` exposes `func data(method: String, path: String, body: Data?) async throws -> Data`, which adds the bearer token, throws `APIError` on non-2xx, and returns the raw body. `APIClient` is `Sendable`. Used only by `LiveAPIKeysService`.
- `AppModel` (`@Observable`, `@MainActor`) exposes `apiClient: APIClient`, `func startWorkout(name: String, template: TemplateDoc?, routineId: UUID?) throws -> Workout` (the call "Start routine" uses), and `func syncNow() async`. Used only by `Features/Today/AppModel+Today.swift`.
- SwiftData models `Workout` (`plannedWorkoutId: UUID?`, `equipmentProfileId: UUID?`, `endedAt: Date?`, `deletedAt: Date?`), `EquipmentProfile` (`id: UUID`, `name: String`, `deletedAt: Date?`), `Exercise` (`id: String`, `name: String`) and `UserSettings` (`timezone: String`) exist with these properties.
- `App/RootView.swift` has a Today tab, and `Features/Settings/SettingsView.swift` is a `List` inside a `NavigationStack`.

---

## File structure

**Backend: create**

| File | Responsibility |
|---|---|
| `backend/migrations/0004_claude.sql` | `planned_workouts` (synced) and `api_keys` (not synced) |
| `backend/src/lib/zoned.ts` | Local date validation, day arithmetic, local wall time → epoch, local formatting |
| `backend/src/lib/body.ts` | `readJsonBody(c)`: a JSON body or `bad_request` |
| `backend/src/shared/plans.ts` | zod `Warning`, `PlannedStatus`, `LocalDate`, `ValidatePlanRequest`; `PlannedWorkoutDto` |
| `backend/src/db/server-write.ts` | `readSyncedRow`, `decodeRow`, `writeSyncedRow`: server-originated writes to synced tables |
| `backend/src/exercises/catalog.ts` | Normalised in-memory exercise catalog over `loadExercises` |
| `backend/src/exercises/suggest.ts` | Trigram "did you mean" suggestions |
| `backend/src/exercises/resolve.ts` | `docExerciseIds`, `assertKnownExercises`, `requireExercise` |
| `backend/src/exercises/search.ts` | `searchCatalog` (pure) and `searchExercises` (D1) |
| `backend/src/apikeys/service.ts`, `routes.ts` | Create, list, revoke and authenticate API keys; `/v1/api-keys` |
| `backend/src/engine/plan-sets.ts` | TemplateDoc → synthetic `EngineSet`s |
| `backend/src/engine/validate-plan.ts` | Pure `validatePlan`, `PLAN_RULES`, `PROJECTION_EVENT_SOURCES` |
| `backend/src/plans/settings.ts` | `loadPlanSettings` (timezone, preferred time) |
| `backend/src/plans/validation-service.ts` | Loads context from D1 and runs `validatePlan` |
| `backend/src/plans/service.ts` | Planned workout CRUD |
| `backend/src/plans/routes.ts` | `POST /v1/plans/validate` |
| `backend/src/profiles/service.ts` | List and resolve equipment profiles (by id or name) |
| `backend/src/routines/service.ts` | List, create and update routines |
| `backend/src/settings/preferences.ts` | Merge training preferences |
| `backend/src/workouts/history.ts` | Workout history by local date range |
| `backend/src/mcp/context.ts` | `EddyAuthProps`, `ToolContext`, `McpRegistrar` |
| `backend/src/mcp/result.ts` | `run()`, `json()`, `toolError()`: service results → MCP results |
| `backend/src/mcp/instructions.ts` | Server instructions text |
| `backend/src/mcp/doc-help.ts` | TemplateDoc help text for tool descriptions |
| `backend/src/mcp/registry.ts` | `MCP_REGISTRARS`: the extension point later milestones append to |
| `backend/src/mcp/server.ts` | `createEddyMcpServer(ctx)` |
| `backend/src/mcp/handler.ts` | `serveMcp`, `mcpApiHandler` |
| `backend/src/mcp/tools/{training,exercises,history,profiles,preferences,routines,plans}.ts` | One tool group per file |
| `backend/src/mcp/docs.ts` | Training-science resource, `morning_plan` prompt, `get_planning_instructions` |
| `backend/src/mcp/morning-plan.ts` | Planning prompt text builder |
| `backend/src/mcp/generated/training-science.ts` | GENERATED embedded markdown |
| `backend/scripts/embed-docs.mjs` | Generator plus `--check` |
| `backend/src/oauth/provider.ts` | `buildOAuthOptions`, `resolveApiKeyToken` |
| `backend/src/oauth/users.ts` | `findOrCreateUserByAppleSub` |
| `backend/src/oauth/pages.ts` | Consent and message HTML |
| `backend/src/oauth/apple-web.ts` | Apple authorize URL, ES256 client secret, code exchange, `appleWeb` seam |
| `backend/src/oauth/routes.ts` | `/oauth/authorize` GET/POST, `/oauth/apple/callback` |
| `backend/src/cron.ts` | The existing `scheduled` handler, moved out of `index.ts` |
| `backend/test/m4-fixtures.ts`, `backend/test/mcp-harness.ts` | Shared test helpers |

**Backend: modify.** `backend/src/db/sync-tables.ts`, `backend/src/app.ts`, `backend/src/env.ts`, `backend/src/index.ts`, `backend/wrangler.jsonc`, `backend/.dev.vars`, `backend/package.json`, `docs/superpowers/plans/00-contracts.md`.

**iOS: create.** `ios/Eddy/Core/Sync/JSONValue+Bridging.swift`, `ios/Eddy/Core/Models/PlannedWorkout.swift`, `ios/Eddy/Core/API/APIKeysService.swift`, `ios/Eddy/Features/Settings/APIKeysViewModel.swift`, `ios/Eddy/Features/Settings/APIKeysView.swift`, `ios/Eddy/Features/Today/{PlanDocSummary,TodayPlanner,TodayActions,AppModel+Today,PlanCardView,TodayView,UpcomingPlansView}.swift`, and tests `ios/EddyTests/{PlannedWorkoutSyncTests,APIKeysViewModelTests,TodayPlannerTests,TodayActionsTests}.swift`.

**iOS: modify.** `ios/Eddy/Core/Sync/SyncRegistry.swift`, the `ModelContainer` model list, `ios/Eddy/App/RootView.swift`, `ios/Eddy/Features/Settings/SettingsView.swift`.

**Docs: create.** `docs/claude-setup.md`.

---

### Task 1: Migration 0004 and planned_workouts sync

**Files:**
- Create: `backend/migrations/0004_claude.sql`
- Create: `backend/test/m4-fixtures.ts`
- Modify: `backend/src/db/sync-tables.ts` (add one entry to `SYNC_TABLES`)
- Modify: `backend/src/env.ts` (add `PUBLIC_BASE_URL`), `backend/wrangler.jsonc` (`vars`), `backend/.dev.vars`
- Test: `backend/test/planned-sync.test.ts`

**Interfaces:**
- Consumes: M1 `POST /v1/sync`, `createTestUser(env)`, `SYNC_TABLES`.
- Produces: tables `planned_workouts` and `api_keys`; `SYNC_TABLES.planned_workouts`; `env.PUBLIC_BASE_URL: string`; test helpers `BASE(): string`, `workerFetch(input, init?)`, `apiFetch(path, token, init?)`.

- [ ] **Step 1: Add the shared test fixtures file**

```ts
// backend/test/m4-fixtures.ts
import { env, SELF } from 'cloudflare:test';

/** Origin every M4 test uses. It matches the OAuth resource that Task 11 configures. */
export function BASE(): string {
  return env.PUBLIC_BASE_URL.replace(/\/+$/, '');
}

/** The one place that sends a request into the Worker under test. */
export function workerFetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
  return SELF.fetch(input, init);
}

/** Calls a REST path with a session access token. */
export function apiFetch(path: string, token: string, init: RequestInit = {}): Promise<Response> {
  const headers = new Headers(init.headers);
  headers.set('Authorization', `Bearer ${token}`);
  if (init.body !== undefined && !headers.has('Content-Type')) headers.set('Content-Type', 'application/json');
  return workerFetch(`${BASE()}${path}`, { ...init, headers });
}
```

- [ ] **Step 2: Write the failing test**

```ts
// backend/test/planned-sync.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { apiFetch } from './m4-fixtures';

const doc = {
  v: 1,
  blocks: [{ kind: 'main', items: [{ exercise_id: 'barbell-bench-press-medium-grip', sets: [{ type: 'normal', reps_min: 6, reps_max: 10, rir_target: 2 }] }] }],
};

function plannedRow(id: string, updatedAt: string, extra: Record<string, unknown> = {}) {
  return {
    id, date: '2026-10-01', name: 'Push A', status: 'planned', created_by: 'user', rationale: null,
    equipment_profile_id: null, variant_group: null, doc, engine_warnings: [],
    created_at: '2026-09-30T21:00:00.000Z', updated_at: updatedAt, deleted_at: null, ...extra,
  };
}

type SyncBody = { rejected: unknown[]; changes: { table: string; row: Record<string, unknown> }[] };

async function push(token: string, row: Record<string, unknown>): Promise<SyncBody> {
  const res = await apiFetch('/v1/sync', token, {
    method: 'POST',
    body: JSON.stringify({ cursor: 0, changes: [{ table: 'planned_workouts', row }] }),
  });
  expect(res.status).toBe(200);
  return res.json<SyncBody>();
}

describe('0004_claude migration', () => {
  it('creates planned_workouts and api_keys', async () => {
    const { results } = await env.DB.prepare(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('planned_workouts', 'api_keys') ORDER BY name",
    ).all<{ name: string }>();
    expect(results.map((r) => r.name)).toEqual(['api_keys', 'planned_workouts']);
  });
});

describe('planned_workouts sync', () => {
  it('accepts a pushed plan and returns it with JSON columns decoded', async () => {
    const { accessToken } = await createTestUser(env);
    const id = '01927d6e-8f00-7000-8000-000000000001';
    const body = await push(accessToken, plannedRow(id, '2026-09-30T21:00:00.000Z'));
    expect(body.rejected).toEqual([]);
    const pulled = body.changes.find((c) => c.table === 'planned_workouts' && c.row.id === id);
    expect(pulled?.row.doc).toEqual(doc);
    expect(pulled?.row.engine_warnings).toEqual([]);
    expect(pulled?.row.status).toBe('planned');
  });

  it('applies a later status change and a tombstone', async () => {
    const { accessToken } = await createTestUser(env);
    const id = '01927d6e-8f00-7000-8000-000000000002';
    await push(accessToken, plannedRow(id, '2026-09-30T21:00:00.000Z'));
    await push(accessToken, plannedRow(id, '2026-09-30T22:00:00.000Z', { status: 'skipped' }));
    await push(accessToken, plannedRow(id, '2026-09-30T23:00:00.000Z', { status: 'skipped', deleted_at: '2026-09-30T23:00:00.000Z' }));
    const row = await env.DB.prepare('SELECT status, deleted_at, server_seq FROM planned_workouts WHERE id = ?')
      .bind(id).first<{ status: string; deleted_at: string | null; server_seq: number }>();
    expect(row?.status).toBe('skipped');
    expect(row?.deleted_at).toBe('2026-09-30T23:00:00.000Z');
    expect(row?.server_seq).toBeGreaterThan(0);
  });
});
```

- [ ] **Step 3: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/planned-sync.test.ts`
Expected: FAIL. The migration test gets `[]`, the sync tests get a `rejected` entry for the unknown table `planned_workouts`, and `env.PUBLIC_BASE_URL` is `undefined` (TypeError in `BASE()`).

- [ ] **Step 4: Write the migration**

```sql
-- backend/migrations/0004_claude.sql
CREATE TABLE planned_workouts (
  id TEXT PRIMARY KEY,
  date TEXT NOT NULL,                        -- local date YYYY-MM-DD
  name TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'planned',    -- planned|started|done|skipped
  created_by TEXT NOT NULL DEFAULT 'user',   -- claude|user
  rationale TEXT,
  equipment_profile_id TEXT,
  variant_group TEXT,
  doc TEXT NOT NULL,                         -- TemplateDoc JSON
  engine_warnings TEXT NOT NULL DEFAULT '[]',-- Warning[] JSON, set on write
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
  deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_planned_workouts_sync ON planned_workouts(user_id, server_seq);
CREATE INDEX idx_planned_workouts_date ON planned_workouts(user_id, date);

CREATE TABLE api_keys (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id),
  name TEXT NOT NULL,
  prefix TEXT NOT NULL,                      -- first 12 chars of the key, for display
  key_hash TEXT NOT NULL UNIQUE,             -- hex SHA-256 of the full key
  created_at TEXT NOT NULL,
  last_used_at TEXT,
  revoked_at TEXT
);
CREATE INDEX idx_api_keys_user ON api_keys(user_id);
```

- [ ] **Step 5: Register the synced table**

In `backend/src/db/sync-tables.ts`, add this entry to the `SYNC_TABLES` object literal:

```ts
  planned_workouts: {
    columns: ['id', 'date', 'name', 'status', 'created_by', 'rationale', 'equipment_profile_id', 'variant_group', 'doc', 'engine_warnings'],
    json: ['doc', 'engine_warnings'],
    bool: [],
  },
```

- [ ] **Step 6: Add the `PUBLIC_BASE_URL` var**

In `backend/wrangler.jsonc`, add to the top-level `"vars"` object:

```jsonc
    "PUBLIC_BASE_URL": "https://api.eddy.au"
```

Append to `backend/.dev.vars` (and to `backend/.dev.vars.example` if it exists):

```
PUBLIC_BASE_URL=http://localhost:8787
```

In `backend/src/env.ts`, add this member to the `Env` type. If `Env` is generated by `wrangler types`, run `pnpm --filter backend exec wrangler types` instead and check that `PUBLIC_BASE_URL: string` appears in `worker-configuration.d.ts`:

```ts
  /** Public origin of this Worker, no trailing slash: https://api.eddy.au (prod) or http://localhost:8787 (dev). */
  PUBLIC_BASE_URL: string;
```

- [ ] **Step 7: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/planned-sync.test.ts`
Expected: PASS (3 tests).

- [ ] **Step 8: Commit**

```bash
git add backend/migrations/0004_claude.sql backend/src/db/sync-tables.ts backend/src/env.ts backend/wrangler.jsonc backend/test/m4-fixtures.ts backend/test/planned-sync.test.ts
git commit -m "feat(backend): add planned_workouts and api_keys tables; sync planned workouts"
```

---

### Task 2: Local time helpers and shared plan types

**Files:**
- Create: `backend/src/lib/zoned.ts`, `backend/src/lib/body.ts`, `backend/src/shared/plans.ts`
- Test: `backend/test/zoned.test.ts`

**Interfaces:**
- Consumes: M1 `lib/errors.ts` `ApiError`; `shared/template-doc.ts` `TemplateDoc`.
- Produces:
  - `isLocalDate(s: string): boolean`, `isHhMm(s: string): boolean`, `addDays(date: string, days: number): string`, `daysBetween(from: string, to: string): number`, `zonedDateTimeToEpoch(date: string, hhmm: string, timeZone: string): number`, `formatLocal(epoch: number, timeZone: string): string`
  - `readJsonBody(c: Context): Promise<unknown>`
  - zod `Warning`, `WarningCode`, `PlannedStatus`, `LocalDate`, `ValidatePlanRequest`; types `Warning`, `PlannedStatus`, `PlannedWorkoutDto`

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/zoned.test.ts
import { describe, expect, it } from 'vitest';
import { addDays, daysBetween, formatLocal, isHhMm, isLocalDate, zonedDateTimeToEpoch } from '../src/lib/zoned';
import { LocalDate, Warning } from '../src/shared/plans';

describe('zonedDateTimeToEpoch', () => {
  it.each([
    ['2026-10-01', '07:00', 'Australia/Sydney', '2026-09-30T21:00:00.000Z'], // AEST +10
    ['2026-10-05', '07:00', 'Australia/Sydney', '2026-10-04T20:00:00.000Z'], // AEDT +11 after 4 Oct DST start
    ['2026-10-01', '07:00', 'UTC', '2026-10-01T07:00:00.000Z'],
    ['2026-03-08', '07:00', 'America/New_York', '2026-03-08T11:00:00.000Z'], // EDT on DST day
  ])('%s %s in %s is %s', (date, time, tz, iso) => {
    expect(new Date(zonedDateTimeToEpoch(date, time, tz)).toISOString()).toBe(iso);
  });
});

describe('local date helpers', () => {
  it('validates real calendar dates only', () => {
    expect(isLocalDate('2026-10-01')).toBe(true);
    expect(isLocalDate('2026-02-30')).toBe(false);
    expect(isLocalDate('2026-1-01')).toBe(false);
    expect(isLocalDate('tomorrow')).toBe(false);
  });
  it('validates HH:MM', () => {
    expect(isHhMm('07:00')).toBe(true);
    expect(isHhMm('23:59')).toBe(true);
    expect(isHhMm('24:00')).toBe(false);
    expect(isHhMm('7:00')).toBe(false);
  });
  it('adds days across month and year ends', () => {
    expect(addDays('2026-12-31', 1)).toBe('2027-01-01');
    expect(addDays('2026-03-01', -1)).toBe('2026-02-28');
  });
  it('counts days between dates', () => {
    expect(daysBetween('2026-10-01', '2026-10-08')).toBe(7);
    expect(daysBetween('2026-10-08', '2026-10-01')).toBe(-7);
  });
  it('formats an instant in the user timezone', () => {
    expect(formatLocal(Date.parse('2026-09-30T21:00:00.000Z'), 'Australia/Sydney')).toBe('Thu, 1 Oct, 07:00');
  });
});

describe('shared plan schemas', () => {
  it('LocalDate rejects impossible dates', () => {
    expect(LocalDate.safeParse('2026-10-01').success).toBe(true);
    expect(LocalDate.safeParse('2026-13-01').success).toBe(false);
  });
  it('Warning accepts every contract code', () => {
    for (const code of ['under_recovered', 'over_weekly_max', 'equipment_missing', 'straight_arm_spacing', 'skill_step_jump', 'interference']) {
      expect(Warning.safeParse({ code, message: 'x' }).success).toBe(true);
    }
    expect(Warning.safeParse({ code: 'other', message: 'x' }).success).toBe(false);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/zoned.test.ts`
Expected: FAIL with "Failed to resolve import ../src/lib/zoned".

- [ ] **Step 3: Implement `lib/zoned.ts`**

```ts
// backend/src/lib/zoned.ts
const LOCAL_DATE = /^\d{4}-\d{2}-\d{2}$/;
const HH_MM = /^([01]\d|2[0-3]):[0-5]\d$/;
const DAY_MS = 86_400_000;

export function isLocalDate(s: string): boolean {
  if (!LOCAL_DATE.test(s)) return false;
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
}

export function isHhMm(s: string): boolean {
  return HH_MM.test(s);
}

export function addDays(date: string, days: number): string {
  const d = new Date(`${date}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

export function daysBetween(from: string, to: string): number {
  return Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / DAY_MS);
}

/** Offset (ms) of `timeZone` from UTC at instant `epoch`: local wall time minus UTC. */
function offsetMs(epoch: number, timeZone: string): number {
  const dtf = new Intl.DateTimeFormat('en-US', {
    timeZone, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit',
  });
  const p: Record<string, string> = {};
  for (const part of dtf.formatToParts(new Date(epoch))) p[part.type] = part.value;
  const asUtc = Date.UTC(Number(p.year), Number(p.month) - 1, Number(p.day), Number(p.hour), Number(p.minute), Number(p.second));
  return asUtc - Math.floor(epoch / 1000) * 1000;
}

/**
 * Epoch ms of the wall-clock time `hhmm` on local `date` in `timeZone`.
 * A time inside a DST gap resolves to the instant just after the gap.
 */
export function zonedDateTimeToEpoch(date: string, hhmm: string, timeZone: string): number {
  const [y, m, d] = date.split('-').map(Number);
  const [hh, mm] = hhmm.split(':').map(Number);
  const naive = Date.UTC(y, m - 1, d, hh, mm);
  const firstGuess = naive - offsetMs(naive, timeZone);
  return naive - offsetMs(firstGuess, timeZone);
}

/** "Thu, 1 Oct, 07:00" in the user's timezone, for warning messages. */
export function formatLocal(epoch: number, timeZone: string): string {
  return new Intl.DateTimeFormat('en-AU', {
    timeZone, weekday: 'short', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
  }).format(new Date(epoch));
}
```

- [ ] **Step 4: Implement `lib/body.ts`**

```ts
// backend/src/lib/body.ts
import type { Context } from 'hono';
import { ApiError } from './errors';

/** Parses the JSON request body, or throws a 400 `bad_request` ApiError. */
export async function readJsonBody(c: Context): Promise<unknown> {
  try {
    return await c.req.json();
  } catch {
    throw new ApiError(400, 'bad_request', 'request body must be valid JSON');
  }
}
```

- [ ] **Step 5: Implement `shared/plans.ts`**

```ts
// backend/src/shared/plans.ts
import { z } from 'zod';
import { isLocalDate } from '../lib/zoned';
import { TemplateDoc } from './template-doc';

export const WarningCode = z.enum([
  'under_recovered', 'over_weekly_max', 'equipment_missing', 'straight_arm_spacing', 'skill_step_jump', 'interference',
]);
export const Warning = z.object({
  code: WarningCode,
  muscle_id: z.string().optional(),
  exercise_id: z.string().optional(),
  message: z.string(),
});
export type Warning = z.infer<typeof Warning>;

export const PlannedStatus = z.enum(['planned', 'started', 'done', 'skipped']);
export type PlannedStatus = z.infer<typeof PlannedStatus>;

export const LocalDate = z
  .string()
  .refine(isLocalDate, { message: 'must be a real local date in YYYY-MM-DD form' })
  .describe('Local date in the user timezone, YYYY-MM-DD');

export const ValidatePlanRequest = z.object({
  date: LocalDate,
  doc: TemplateDoc,
  equipment_profile_id: z.string().min(1).optional(),
});

export interface PlannedWorkoutDto {
  id: string;
  date: string;
  name: string;
  status: PlannedStatus;
  created_by: 'claude' | 'user';
  rationale: string | null;
  equipment_profile_id: string | null;
  variant_group: string | null;
  doc: TemplateDoc;
  engine_warnings: Warning[];
  created_at: string;
  updated_at: string;
}
```

- [ ] **Step 6: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/zoned.test.ts`
Expected: PASS (all cases).

- [ ] **Step 7: Commit**

```bash
git add backend/src/lib/zoned.ts backend/src/lib/body.ts backend/src/shared/plans.ts backend/test/zoned.test.ts
git commit -m "feat(backend): add timezone helpers and shared plan schemas"
```

---

### Task 3: Server-side writes to synced tables

**Files:**
- Create: `backend/src/db/server-write.ts`
- Test: `backend/test/server-write.test.ts`

**Interfaces:**
- Consumes: `SYNC_TABLES`, `SyncTableDef` (M1), `allocateSeq`, `nowIso`, `ApiError`.
- Produces:
  - `type WireRow = Record<string, unknown>`
  - `decodeRow(def: SyncTableDef, row: Record<string, unknown>): WireRow`: turns JSON text into values and 0/1 into booleans
  - `readSyncedRow(db, userId, table, id): Promise<WireRow | null>`
  - `writeSyncedRow(db, userId, table, row: WireRow): Promise<WireRow>`: full-row upsert. It sets `updated_at = now`, keeps `created_at`, takes `deleted_at` from `row.deleted_at ?? null`, allocates a new `server_seq`, and throws `forbidden` if the id belongs to another user. **Callers must pass every column**: missing columns are written as NULL.

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/server-write.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { readSyncedRow, writeSyncedRow } from '../src/db/server-write';
import { createTestUser } from './helpers';

const doc = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'x', sets: [{ type: 'normal', reps_max: 8 }] }] }] };
const row = (id: string, extra: Record<string, unknown> = {}) => ({
  id, date: '2026-10-01', name: 'Legs', status: 'planned', created_by: 'claude', rationale: 'because',
  equipment_profile_id: null, variant_group: null, doc, engine_warnings: [{ code: 'under_recovered', message: 'm' }], ...extra,
});

describe('writeSyncedRow', () => {
  it('inserts, then updates with a new server_seq and the original created_at', async () => {
    const { userId } = await createTestUser(env);
    const id = crypto.randomUUID();
    const first = await writeSyncedRow(env.DB, userId, 'planned_workouts', row(id));
    const second = await writeSyncedRow(env.DB, userId, 'planned_workouts', row(id, { name: 'Legs B' }));
    expect(second.server_seq).toBeGreaterThan(first.server_seq as number);
    const stored = await readSyncedRow(env.DB, userId, 'planned_workouts', id);
    expect(stored?.name).toBe('Legs B');
    expect(stored?.doc).toEqual(doc);
    expect(stored?.engine_warnings).toEqual([{ code: 'under_recovered', message: 'm' }]);
    expect(stored?.created_at).toBe(first.created_at);
    expect(stored?.deleted_at).toBeNull();
  });

  it('writes a tombstone when deleted_at is given', async () => {
    const { userId } = await createTestUser(env);
    const id = crypto.randomUUID();
    await writeSyncedRow(env.DB, userId, 'planned_workouts', row(id));
    await writeSyncedRow(env.DB, userId, 'planned_workouts', row(id, { deleted_at: '2026-10-01T00:00:00.000Z' }));
    expect((await readSyncedRow(env.DB, userId, 'planned_workouts', id))?.deleted_at).toBe('2026-10-01T00:00:00.000Z');
  });

  it("refuses to overwrite another user's row and never reads it", async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    const id = crypto.randomUUID();
    await writeSyncedRow(env.DB, a.userId, 'planned_workouts', row(id));
    await expect(writeSyncedRow(env.DB, b.userId, 'planned_workouts', row(id))).rejects.toMatchObject({ status: 403, code: 'forbidden' });
    expect(await readSyncedRow(env.DB, b.userId, 'planned_workouts', id)).toBeNull();
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/server-write.test.ts`
Expected: FAIL with "Failed to resolve import ../src/db/server-write".

- [ ] **Step 3: Implement**

```ts
// backend/src/db/server-write.ts
import { ApiError } from '../lib/errors';
import { nowIso } from '../lib/time';
import { allocateSeq } from './seq';
import { SYNC_TABLES, type SyncTableDef } from './sync-tables';

export type WireRow = Record<string, unknown>;

function tableDef(table: string): SyncTableDef {
  const def = SYNC_TABLES[table];
  if (!def) throw new Error(`${table} is not a registered sync table`);
  return def;
}

/** Converts a D1 row to wire form: JSON text becomes values and 0/1 becomes booleans. */
export function decodeRow(def: SyncTableDef, row: Record<string, unknown>): WireRow {
  const out: WireRow = { ...row };
  for (const c of def.json) {
    const v = row[c];
    out[c] = typeof v === 'string' ? JSON.parse(v) : (v ?? null);
  }
  for (const c of def.bool) {
    const v = row[c];
    out[c] = v === null || v === undefined ? null : Boolean(v);
  }
  return out;
}

function encodeValue(def: SyncTableDef, column: string, value: unknown): unknown {
  if (value === undefined || value === null) return null;
  if (def.json.includes(column)) return JSON.stringify(value);
  if (def.bool.includes(column)) return value ? 1 : 0;
  return value;
}

export async function readSyncedRow(db: D1Database, userId: string, table: string, id: string): Promise<WireRow | null> {
  const def = tableDef(table);
  const row = await db.prepare(`SELECT * FROM ${table} WHERE id = ? AND user_id = ?`).bind(id, userId).first<Record<string, unknown>>();
  return row ? decodeRow(def, row) : null;
}

/** Full-row upsert of a server-originated change. Pass every column; missing columns are stored as NULL. */
export async function writeSyncedRow(db: D1Database, userId: string, table: string, row: WireRow): Promise<WireRow> {
  const def = tableDef(table);
  const id = row.id;
  if (typeof id !== 'string' || id.length === 0) throw new Error(`${table} row needs a string id`);

  const existing = await db.prepare(`SELECT user_id, created_at FROM ${table} WHERE id = ?`).bind(id)
    .first<{ user_id: string; created_at: string }>();
  if (existing && existing.user_id !== userId) {
    throw new ApiError(403, 'forbidden', `${table} row ${id} belongs to another user`);
  }

  const now = nowIso();
  const createdAt = existing?.created_at ?? now;
  const deletedAt = typeof row.deleted_at === 'string' ? row.deleted_at : null;
  const seq = await allocateSeq(db, userId, 1);
  const cols = def.columns.filter((c) => c !== 'id');
  const allCols = ['id', ...cols, 'user_id', 'created_at', 'updated_at', 'deleted_at', 'server_seq'];
  const updates = [...cols, 'updated_at', 'deleted_at', 'server_seq'].map((c) => `${c} = excluded.${c}`).join(', ');

  await db
    .prepare(`INSERT INTO ${table} (${allCols.join(', ')}) VALUES (${allCols.map(() => '?').join(', ')}) ON CONFLICT(id) DO UPDATE SET ${updates}`)
    .bind(id, ...cols.map((c) => encodeValue(def, c, row[c])), userId, createdAt, now, deletedAt, seq)
    .run();

  const out: WireRow = { id };
  for (const c of cols) out[c] = row[c] ?? null;
  return { ...out, user_id: userId, created_at: createdAt, updated_at: now, deleted_at: deletedAt, server_seq: seq };
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/server-write.test.ts`
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add backend/src/db/server-write.ts backend/test/server-write.test.ts
git commit -m "feat(backend): add server-side synced row writer"
```

---

### Task 4: Exercise catalog, suggestions, resolution and search

**Files:**
- Create: `backend/src/exercises/catalog.ts`, `backend/src/exercises/suggest.ts`, `backend/src/exercises/resolve.ts`, `backend/src/exercises/search.ts`
- Modify: `backend/test/m4-fixtures.ts` (append `seedTestExercises`)
- Test: `backend/test/exercise-lookup.test.ts`

**Interfaces:**
- Consumes: M1 `loadExercises(db, userId)`; `TemplateDoc` type.
- Produces:
  - `interface CatalogExercise { id; name; category; equipment: string[]; muscles: { muscle_id: string; role: 'primary'|'secondary' }[]; aliases: string[]; tracking_type: string; straight_arm: boolean; custom: boolean }`
  - `toCatalogExercise(row): CatalogExercise`, `loadCatalog(db, userId): Promise<Map<string, CatalogExercise>>`, `primaryMuscles(e): string[]`
  - `suggestExercises(query, exercises: Iterable<{id,name,aliases}>, limit = 3): Suggestion[]` where `Suggestion = { exercise_id, name, score }`
  - `docExerciseIds(doc): string[]`, `assertKnownExercises(ids, catalog): void` (throws `bad_request`, `details.unknown_exercises`), `requireExercise(id, catalog): CatalogExercise`
  - `searchCatalog(catalog, muscleIds: Set<string>, q: SearchQuery): SearchResult`, `searchExercises(db, userId, q): Promise<SearchResult>`
  - fixture `seedTestExercises(userId): Promise<TestExerciseIds>` with ids `{ bench, squat, pushup, fly }`

- [ ] **Step 1: Append the exercise fixture**

Append to `backend/test/m4-fixtures.ts`:

```ts
export interface TestExerciseIds { bench: string; squat: string; pushup: string; fly: string }

/** Inserts four custom exercises owned by `userId`. Ids are suffixed per user so users never collide. */
export async function seedTestExercises(userId: string): Promise<TestExerciseIds> {
  const s = userId.replace(/-/g, '').slice(-8);
  const ids: TestExerciseIds = { bench: `t-bench-${s}`, squat: `t-squat-${s}`, pushup: `t-pushup-${s}`, fly: `t-fly-${s}` };
  const rows = [
    { id: ids.bench, name: `Test Barbell Bench Press ${s}`, category: 'strength', equipment: ['barbell'], tracking: 'weight_reps', bw: null,
      muscles: [{ muscle_id: 'chest', role: 'primary' }, { muscle_id: 'triceps', role: 'secondary' }, { muscle_id: 'front_delts', role: 'secondary' }], aliases: ['flat bench'] },
    { id: ids.squat, name: `Test Barbell Squat ${s}`, category: 'strength', equipment: ['barbell'], tracking: 'weight_reps', bw: null,
      muscles: [{ muscle_id: 'quads', role: 'primary' }, { muscle_id: 'glutes', role: 'primary' }], aliases: [] },
    { id: ids.pushup, name: `Test Push-up ${s}`, category: 'calisthenics', equipment: ['body only'], tracking: 'bodyweight_reps', bw: 0.64,
      muscles: [{ muscle_id: 'chest', role: 'primary' }, { muscle_id: 'triceps', role: 'secondary' }], aliases: [] },
    { id: ids.fly, name: `Test Cable Fly ${s}`, category: 'strength', equipment: ['cable'], tracking: 'weight_reps', bw: null,
      muscles: [{ muscle_id: 'chest', role: 'primary' }], aliases: [] },
  ];
  const now = new Date().toISOString();
  const stmt = env.DB.prepare(
    `INSERT OR REPLACE INTO exercises (id, user_id, name, source, category, equipment, mechanic, force, level, instructions,
       tracking_type, bw_factor, eccentric_heavy, straight_arm, muscles, media, aliases, ref_version, created_at, updated_at, deleted_at, server_seq)
     VALUES (?, ?, ?, 'custom', ?, ?, NULL, NULL, NULL, '[]', ?, ?, 0, 0, ?, '[]', ?, NULL, ?, ?, NULL, 1)`,
  );
  await env.DB.batch(rows.map((r) => stmt.bind(r.id, userId, r.name, r.category, JSON.stringify(r.equipment), r.tracking, r.bw,
    JSON.stringify(r.muscles), JSON.stringify(r.aliases), now, now)));
  return ids;
}
```

- [ ] **Step 2: Write the failing test**

```ts
// backend/test/exercise-lookup.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { loadCatalog, toCatalogExercise, type CatalogExercise } from '../src/exercises/catalog';
import { assertKnownExercises, docExerciseIds, requireExercise } from '../src/exercises/resolve';
import { searchCatalog } from '../src/exercises/search';
import { suggestExercises } from '../src/exercises/suggest';
import { createTestUser } from './helpers';
import { seedTestExercises } from './m4-fixtures';

const ex = (id: string, name: string, extra: Partial<CatalogExercise> = {}): CatalogExercise => ({
  id, name, category: 'strength', equipment: ['barbell'], muscles: [{ muscle_id: 'chest', role: 'primary' }],
  aliases: [], tracking_type: 'weight_reps', straight_arm: false, custom: false, ...extra,
});
const catalog = new Map(
  [
    ex('barbell-bench-press-medium-grip', 'Barbell Bench Press - Medium Grip', { aliases: ['bench press'] }),
    ex('barbell-full-squat', 'Barbell Full Squat', { muscles: [{ muscle_id: 'quads', role: 'primary' }, { muscle_id: 'glutes', role: 'primary' }] }),
    ex('pullups', 'Pullups', { category: 'calisthenics', equipment: ['body only'], muscles: [{ muscle_id: 'lats', role: 'primary' }, { muscle_id: 'biceps', role: 'secondary' }] }),
    ex('cable-crossover', 'Cable Crossover', { equipment: ['cable'] }),
  ].map((e) => [e.id, e]),
);
const muscles = new Set(['chest', 'quads', 'glutes', 'lats', 'biceps']);

describe('suggestExercises', () => {
  it('ranks the closest names first', () => {
    expect(suggestExercises('bench-pres', catalog.values())[0].exercise_id).toBe('barbell-bench-press-medium-grip');
    expect(suggestExercises('pull up', catalog.values())[0].exercise_id).toBe('pullups');
  });
  it('returns nothing for unrelated text and at most 3 results', () => {
    expect(suggestExercises('zzzz', catalog.values())).toEqual([]);
    expect(suggestExercises('barbell', catalog.values()).length).toBeLessThanOrEqual(3);
  });
});

describe('resolve', () => {
  it('lists unique exercise ids in document order', () => {
    const doc = { v: 1 as const, blocks: [{ kind: 'main' as const, items: [
      { exercise_id: 'b', sets: [{ type: 'normal' as const }] }, { exercise_id: 'a', sets: [{ type: 'normal' as const }] },
      { exercise_id: 'b', sets: [{ type: 'normal' as const }] },
    ] }] };
    expect(docExerciseIds(doc)).toEqual(['b', 'a']);
  });
  it('explains unknown ids with suggestions and structured details', () => {
    try {
      assertKnownExercises(['bench-pres', 'pullups'], catalog);
      throw new Error('expected a throw');
    } catch (e) {
      const err = e as { status: number; code: string; message: string; details: { unknown_exercises: { exercise_id: string; suggestions: { exercise_id: string }[] }[] } };
      expect(err.status).toBe(400);
      expect(err.code).toBe('bad_request');
      expect(err.message).toContain("exercise 'bench-pres' not found; did you mean 'barbell-bench-press-medium-grip'");
      expect(err.details.unknown_exercises).toHaveLength(1);
      expect(err.details.unknown_exercises[0].suggestions[0].exercise_id).toBe('barbell-bench-press-medium-grip');
    }
  });
  it('requireExercise returns the exercise or throws with a hint', () => {
    expect(requireExercise('pullups', catalog).name).toBe('Pullups');
    expect(() => requireExercise('nothing-like-it', catalog)).toThrow(/use search_exercises/);
  });
});

describe('searchCatalog', () => {
  it('filters by text, muscle, equipment and category', () => {
    expect(searchCatalog(catalog.values(), muscles, { q: 'bench' }).results.map((r) => r.exercise_id)).toEqual(['barbell-bench-press-medium-grip']);
    expect(searchCatalog(catalog.values(), muscles, { muscle: 'glutes' }).results.map((r) => r.exercise_id)).toEqual(['barbell-full-squat']);
    expect(searchCatalog(catalog.values(), muscles, { equipment: 'cable' }).results.map((r) => r.exercise_id)).toEqual(['cable-crossover']);
    expect(searchCatalog(catalog.values(), muscles, { category: 'calisthenics' }).results.map((r) => r.exercise_id)).toEqual(['pullups']);
  });
  it('matches aliases and reports primary and secondary muscles', () => {
    const hit = searchCatalog(catalog.values(), muscles, { q: 'bench press' }).results[0];
    expect(hit.exercise_id).toBe('barbell-bench-press-medium-grip');
    const pull = searchCatalog(catalog.values(), muscles, { q: 'pullups' }).results[0];
    expect(pull.primary_muscles).toEqual(['lats']);
    expect(pull.secondary_muscles).toEqual(['biceps']);
  });
  it('rejects unknown muscles and categories with the valid values', () => {
    expect(() => searchCatalog(catalog.values(), muscles, { muscle: 'pecs' })).toThrow(/unknown muscle 'pecs'; valid muscles: biceps, chest/);
    expect(() => searchCatalog(catalog.values(), muscles, { category: 'yoga' })).toThrow(/valid categories: strength, calisthenics/);
  });
  it('adds a note with suggestions when text matches nothing', () => {
    const r = searchCatalog(catalog.values(), muscles, { q: 'benchh pres' });
    expect(r.results).toEqual([]);
    expect(r.note).toMatch(/closest names: 'barbell-bench-press-medium-grip'/);
  });
  it('caps results at the limit', () => {
    expect(searchCatalog(catalog.values(), muscles, { limit: 2 }).results).toHaveLength(2);
    expect(searchCatalog(catalog.values(), muscles, { limit: 2 }).total).toBe(4);
  });
});

describe('loadCatalog', () => {
  it("includes the user's custom exercises with parsed JSON columns", async () => {
    const { userId } = await createTestUser(env);
    const ids = await seedTestExercises(userId);
    const cat = await loadCatalog(env.DB, userId);
    const bench = cat.get(ids.bench);
    expect(bench?.equipment).toEqual(['barbell']);
    expect(bench?.muscles[0]).toEqual({ muscle_id: 'chest', role: 'primary' });
    expect(bench?.custom).toBe(true);
  });
  it('accepts JSON strings and camelCase fallbacks', () => {
    const e = toCatalogExercise({ id: 'x', name: 'X', category: 'strength', equipment: '["cable"]', muscles: '[]', aliases: '[]', trackingType: 'weight_reps', straightArm: 1, userId: null });
    expect(e.equipment).toEqual(['cable']);
    expect(e.tracking_type).toBe('weight_reps');
    expect(e.straight_arm).toBe(true);
    expect(e.custom).toBe(false);
  });
});
```

- [ ] **Step 3: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/exercise-lookup.test.ts`
Expected: FAIL with "Failed to resolve import ../src/exercises/catalog".

- [ ] **Step 4: Implement `catalog.ts`**

```ts
// backend/src/exercises/catalog.ts
import { loadExercises } from './repo';

export type MuscleRole = 'primary' | 'secondary';

export interface CatalogExercise {
  id: string;
  name: string;
  category: string;
  equipment: string[];
  muscles: { muscle_id: string; role: MuscleRole }[];
  aliases: string[];
  tracking_type: string;
  straight_arm: boolean;
  custom: boolean;
}

function pick(row: Record<string, unknown>, snake: string, camel: string): unknown {
  return row[snake] !== undefined ? row[snake] : row[camel];
}

function jsonArray<T>(v: unknown): T[] {
  if (Array.isArray(v)) return v as T[];
  if (typeof v === 'string') {
    try {
      const parsed: unknown = JSON.parse(v);
      return Array.isArray(parsed) ? (parsed as T[]) : [];
    } catch {
      return [];
    }
  }
  return [];
}

export function toCatalogExercise(row: Record<string, unknown>): CatalogExercise {
  return {
    id: String(row.id),
    name: String(row.name),
    category: String(row.category),
    equipment: jsonArray<string>(row.equipment),
    muscles: jsonArray<{ muscle_id: string; role: MuscleRole }>(row.muscles),
    aliases: jsonArray<string>(row.aliases),
    tracking_type: String(pick(row, 'tracking_type', 'trackingType')),
    straight_arm: Boolean(pick(row, 'straight_arm', 'straightArm')),
    custom: pick(row, 'user_id', 'userId') != null,
  };
}

export async function loadCatalog(db: D1Database, userId: string): Promise<Map<string, CatalogExercise>> {
  const rows = (await loadExercises(db, userId)) as unknown as Record<string, unknown>[];
  const map = new Map<string, CatalogExercise>();
  for (const row of rows) {
    if (pick(row, 'deleted_at', 'deletedAt')) continue;
    const e = toCatalogExercise(row);
    map.set(e.id, e);
  }
  return map;
}

export function primaryMuscles(e: CatalogExercise): string[] {
  return e.muscles.filter((m) => m.role === 'primary').map((m) => m.muscle_id);
}
```

- [ ] **Step 5: Implement `suggest.ts`**

```ts
// backend/src/exercises/suggest.ts
export interface Suggestion { exercise_id: string; name: string; score: number }

function trigrams(s: string): Set<string> {
  const norm = ` ${s.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim()} `;
  const out = new Set<string>();
  for (let i = 0; i < norm.length - 2; i++) out.add(norm.slice(i, i + 3));
  return out;
}

function similarity(a: string, b: string): number {
  const A = trigrams(a);
  const B = trigrams(b);
  let shared = 0;
  for (const t of A) if (B.has(t)) shared++;
  const union = A.size + B.size - shared;
  return union === 0 ? 0 : shared / union;
}

/** Up to `limit` exercises whose id, name or alias is closest to `query` (trigram Jaccard). */
export function suggestExercises(
  query: string,
  exercises: Iterable<{ id: string; name: string; aliases?: string[] }>,
  limit = 3,
): Suggestion[] {
  const scored: Suggestion[] = [];
  for (const e of exercises) {
    const score = Math.max(similarity(query, e.id), similarity(query, e.name), ...(e.aliases ?? []).map((a) => similarity(query, a)));
    if (score > 0.1) scored.push({ exercise_id: e.id, name: e.name, score: Math.round(score * 1000) / 1000 });
  }
  return scored.sort((a, b) => b.score - a.score || a.exercise_id.localeCompare(b.exercise_id)).slice(0, limit);
}
```

- [ ] **Step 6: Implement `resolve.ts`**

```ts
// backend/src/exercises/resolve.ts
import { ApiError } from '../lib/errors';
import type { TemplateDoc } from '../shared/template-doc';
import type { CatalogExercise } from './catalog';
import { suggestExercises } from './suggest';

export function docExerciseIds(doc: TemplateDoc): string[] {
  const seen = new Set<string>();
  for (const block of doc.blocks) for (const item of block.items) seen.add(item.exercise_id);
  return [...seen];
}

function describeUnknown(id: string, catalog: Map<string, CatalogExercise>) {
  const suggestions = suggestExercises(id, catalog.values(), 3).map(({ exercise_id, name }) => ({ exercise_id, name }));
  const text = suggestions.length
    ? `exercise '${id}' not found; did you mean ${suggestions.map((s) => `'${s.exercise_id}' (${s.name})`).join(', ')}?`
    : `exercise '${id}' not found; use search_exercises to find a valid id`;
  return { exercise_id: id, suggestions, text };
}

export function assertKnownExercises(ids: string[], catalog: Map<string, CatalogExercise>): void {
  const unknown = ids.filter((id) => !catalog.has(id)).map((id) => describeUnknown(id, catalog));
  if (unknown.length === 0) return;
  throw new ApiError(400, 'bad_request', unknown.map((u) => u.text).join('; '), {
    unknown_exercises: unknown.map(({ exercise_id, suggestions }) => ({ exercise_id, suggestions })),
  });
}

export function requireExercise(id: string, catalog: Map<string, CatalogExercise>): CatalogExercise {
  const e = catalog.get(id);
  if (e) return e;
  const u = describeUnknown(id, catalog);
  throw new ApiError(404, 'not_found', u.text, { unknown_exercises: [{ exercise_id: id, suggestions: u.suggestions }] });
}
```

- [ ] **Step 7: Implement `search.ts`**

```ts
// backend/src/exercises/search.ts
import { ApiError } from '../lib/errors';
import { loadCatalog, type CatalogExercise } from './catalog';
import { suggestExercises } from './suggest';

export const EXERCISE_CATEGORIES = ['strength', 'calisthenics', 'stretch', 'mobility', 'cardio'] as const;
const DEFAULT_LIMIT = 20;
const MAX_LIMIT = 50;

export interface SearchQuery { q?: string; muscle?: string; equipment?: string; category?: string; limit?: number }
export interface SearchHit {
  exercise_id: string; name: string; category: string; equipment: string[];
  primary_muscles: string[]; secondary_muscles: string[]; tracking_type: string; custom: boolean;
}
export interface SearchResult { results: SearchHit[]; total: number; note?: string }

const norm = (s: string) => s.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();

export function searchCatalog(catalog: Iterable<CatalogExercise>, muscleIds: Set<string>, query: SearchQuery): SearchResult {
  const muscle = query.muscle?.trim().toLowerCase();
  if (muscle && !muscleIds.has(muscle)) {
    throw new ApiError(400, 'bad_request', `unknown muscle '${query.muscle}'; valid muscles: ${[...muscleIds].sort().join(', ')}`);
  }
  const category = query.category?.trim().toLowerCase();
  if (category && !(EXERCISE_CATEGORIES as readonly string[]).includes(category)) {
    throw new ApiError(400, 'bad_request', `unknown category '${query.category}'; valid categories: ${EXERCISE_CATEGORIES.join(', ')}`);
  }
  const equipment = query.equipment?.trim().toLowerCase();
  const tokens = query.q ? norm(query.q).split(' ').filter(Boolean) : [];
  const limit = Math.min(Math.max(query.limit ?? DEFAULT_LIMIT, 1), MAX_LIMIT);
  const all = [...catalog];

  const matches = all.filter((e) => {
    if (category && e.category !== category) return false;
    if (muscle && !e.muscles.some((m) => m.muscle_id === muscle)) return false;
    if (equipment) {
      const eq = e.equipment.map((x) => x.toLowerCase());
      if (!(eq.includes(equipment) || (equipment === 'body only' && eq.length === 0))) return false;
    }
    if (tokens.length) {
      const hay = norm(`${e.id} ${e.name} ${e.aliases.join(' ')}`);
      if (!tokens.every((t) => hay.includes(t))) return false;
    }
    return true;
  });

  const q = query.q ? norm(query.q) : '';
  const rank = (e: CatalogExercise) => (norm(e.name) === q || norm(e.id) === q ? 0 : norm(e.name).startsWith(q) ? 1 : 2);
  matches.sort((a, b) => rank(a) - rank(b) || a.name.localeCompare(b.name));

  const results = matches.slice(0, limit).map((e) => ({
    exercise_id: e.id, name: e.name, category: e.category, equipment: e.equipment,
    primary_muscles: e.muscles.filter((m) => m.role === 'primary').map((m) => m.muscle_id),
    secondary_muscles: e.muscles.filter((m) => m.role === 'secondary').map((m) => m.muscle_id),
    tracking_type: e.tracking_type, custom: e.custom,
  }));

  const out: SearchResult = { results, total: matches.length };
  if (matches.length === 0 && query.q) {
    const close = suggestExercises(query.q, all, 3);
    out.note = close.length
      ? `no exercise matches '${query.q}'; closest names: ${close.map((s) => `'${s.exercise_id}' (${s.name})`).join(', ')}`
      : `no exercise matches '${query.q}'; try fewer words or filter by muscle`;
  }
  return out;
}

export async function searchExercises(db: D1Database, userId: string, query: SearchQuery): Promise<SearchResult> {
  const catalog = await loadCatalog(db, userId);
  const { results } = await db.prepare('SELECT id FROM muscles').all<{ id: string }>();
  return searchCatalog(catalog.values(), new Set(results.map((r) => r.id)), query);
}
```

- [ ] **Step 8: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/exercise-lookup.test.ts`
Expected: PASS.

- [ ] **Step 9: Commit**

```bash
git add backend/src/exercises/catalog.ts backend/src/exercises/suggest.ts backend/src/exercises/resolve.ts backend/src/exercises/search.ts backend/test/m4-fixtures.ts backend/test/exercise-lookup.test.ts
git commit -m "feat(backend): add exercise catalog, suggestions and search"
```

---

### Task 5: API key service

**Files:**
- Create: `backend/src/apikeys/service.ts`
- Test: `backend/test/apikeys.test.ts`

**Interfaces:**
- Consumes: `api_keys` table (Task 1), `uuidv7`, `nowIso`, `ApiError`.
- Produces:
  - `API_KEY_PREFIX = 'eddy_'`, `generateApiKey(): string` (`eddy_` + 43 base64url chars from 32 random bytes), `sha256Hex(s): Promise<string>`
  - `interface ApiKeySummary { id; name; prefix; created_at; last_used_at: string|null; revoked_at: string|null }`, `interface CreatedApiKey extends ApiKeySummary { key: string }`
  - `createApiKey(db, userId, name): Promise<CreatedApiKey>`, `listApiKeys(db, userId): Promise<ApiKeySummary[]>`, `revokeApiKey(db, userId, id): Promise<void>`
  - `authenticateApiKey(db, token, now = Date.now()): Promise<{ userId: string; keyId: string } | null>`

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/apikeys.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { authenticateApiKey, createApiKey, generateApiKey, listApiKeys, revokeApiKey, sha256Hex } from '../src/apikeys/service';
import { createTestUser } from './helpers';

describe('generateApiKey', () => {
  it('uses the eddy_ prefix and 256 bits of randomness', () => {
    const a = generateApiKey();
    expect(a).toMatch(/^eddy_[A-Za-z0-9_-]{43}$/);
    expect(generateApiKey()).not.toBe(a);
  });
});

describe('api key lifecycle', () => {
  it('stores only the hash and returns the plaintext once', async () => {
    const { userId } = await createTestUser(env);
    const created = await createApiKey(env.DB, userId, '  Morning routine  ');
    expect(created.name).toBe('Morning routine');
    expect(created.prefix).toBe(created.key.slice(0, 12));
    const row = await env.DB.prepare('SELECT * FROM api_keys WHERE id = ?').bind(created.id).first<Record<string, unknown>>();
    expect(row?.key_hash).toBe(await sha256Hex(created.key));
    expect(Object.values(row ?? {})).not.toContain(created.key);
    const listed = await listApiKeys(env.DB, userId);
    expect(listed).toEqual([{ id: created.id, name: 'Morning routine', prefix: created.prefix, created_at: created.created_at, last_used_at: null, revoked_at: null }]);
  });

  it('authenticates a valid key and records last use', async () => {
    const { userId } = await createTestUser(env);
    const { key, id } = await createApiKey(env.DB, userId, 'cli');
    expect(await authenticateApiKey(env.DB, key)).toEqual({ userId, keyId: id });
    const [summary] = await listApiKeys(env.DB, userId);
    expect(summary.last_used_at).not.toBeNull();
  });

  it('rejects revoked, unknown and malformed keys', async () => {
    const { userId } = await createTestUser(env);
    const { key, id } = await createApiKey(env.DB, userId, 'cli');
    await revokeApiKey(env.DB, userId, id);
    expect(await authenticateApiKey(env.DB, key)).toBeNull();
    expect(await authenticateApiKey(env.DB, generateApiKey())).toBeNull();
    expect(await authenticateApiKey(env.DB, 'aiofit_abc')).toBeNull();
    expect(await authenticateApiKey(env.DB, `${key}x`)).toBeNull();
    expect((await listApiKeys(env.DB, userId))[0].revoked_at).not.toBeNull();
  });

  it('revoking is idempotent and scoped to the owner', async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    const { id } = await createApiKey(env.DB, a.userId, 'cli');
    await revokeApiKey(env.DB, a.userId, id);
    await expect(revokeApiKey(env.DB, a.userId, id)).resolves.toBeUndefined();
    await expect(revokeApiKey(env.DB, b.userId, id)).rejects.toMatchObject({ status: 404, code: 'not_found' });
  });

  it('validates the name', async () => {
    const { userId } = await createTestUser(env);
    await expect(createApiKey(env.DB, userId, '   ')).rejects.toMatchObject({ status: 400 });
    await expect(createApiKey(env.DB, userId, 'x'.repeat(61))).rejects.toMatchObject({ status: 400 });
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/apikeys.test.ts`
Expected: FAIL with "Failed to resolve import ../src/apikeys/service".

- [ ] **Step 3: Implement**

```ts
// backend/src/apikeys/service.ts
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { nowIso } from '../lib/time';

export const API_KEY_PREFIX = 'eddy_';
const KEY_BYTES = 32;
const KEY_LENGTH = API_KEY_PREFIX.length + 43; // 32 bytes → 43 unpadded base64url chars
const DISPLAY_PREFIX_LENGTH = 12;
const LAST_USED_RESOLUTION_MS = 60_000;

export interface ApiKeySummary {
  id: string;
  name: string;
  prefix: string;
  created_at: string;
  last_used_at: string | null;
  revoked_at: string | null;
}
export interface CreatedApiKey extends ApiKeySummary { key: string }

export async function sha256Hex(input: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(input));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

function base64url(bytes: Uint8Array): string {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function generateApiKey(): string {
  return API_KEY_PREFIX + base64url(crypto.getRandomValues(new Uint8Array(KEY_BYTES)));
}

export async function createApiKey(db: D1Database, userId: string, name: string): Promise<CreatedApiKey> {
  const trimmed = name.trim();
  if (trimmed.length < 1 || trimmed.length > 60) throw new ApiError(400, 'bad_request', 'name must be 1-60 characters');
  const key = generateApiKey();
  const id = uuidv7();
  const created_at = nowIso();
  const prefix = key.slice(0, DISPLAY_PREFIX_LENGTH);
  await db
    .prepare('INSERT INTO api_keys (id, user_id, name, prefix, key_hash, created_at) VALUES (?, ?, ?, ?, ?, ?)')
    .bind(id, userId, trimmed, prefix, await sha256Hex(key), created_at)
    .run();
  return { id, name: trimmed, prefix, created_at, last_used_at: null, revoked_at: null, key };
}

export async function listApiKeys(db: D1Database, userId: string): Promise<ApiKeySummary[]> {
  const { results } = await db
    .prepare('SELECT id, name, prefix, created_at, last_used_at, revoked_at FROM api_keys WHERE user_id = ? ORDER BY created_at DESC, id DESC')
    .bind(userId)
    .all<ApiKeySummary>();
  return results;
}

export async function revokeApiKey(db: D1Database, userId: string, id: string): Promise<void> {
  const row = await db.prepare('SELECT revoked_at FROM api_keys WHERE id = ? AND user_id = ?').bind(id, userId).first<{ revoked_at: string | null }>();
  if (!row) throw new ApiError(404, 'not_found', `API key '${id}' not found`);
  if (row.revoked_at) return;
  await db.prepare('UPDATE api_keys SET revoked_at = ? WHERE id = ? AND user_id = ?').bind(nowIso(), id, userId).run();
}

/** Resolves a bearer token to its owner. Returns null for anything that is not a live `eddy_` key. */
export async function authenticateApiKey(db: D1Database, token: string, now = Date.now()): Promise<{ userId: string; keyId: string } | null> {
  if (!token.startsWith(API_KEY_PREFIX) || token.length !== KEY_LENGTH) return null;
  const row = await db
    .prepare('SELECT id, user_id, revoked_at, last_used_at FROM api_keys WHERE key_hash = ?')
    .bind(await sha256Hex(token))
    .first<{ id: string; user_id: string; revoked_at: string | null; last_used_at: string | null }>();
  if (!row || row.revoked_at) return null;
  const threshold = new Date(now - LAST_USED_RESOLUTION_MS).toISOString();
  if (!row.last_used_at || row.last_used_at < threshold) {
    await db.prepare('UPDATE api_keys SET last_used_at = ? WHERE id = ?').bind(new Date(now).toISOString(), row.id).run();
  }
  return { userId: row.user_id, keyId: row.id };
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/apikeys.test.ts`
Expected: PASS (6 tests).

- [ ] **Step 5: Commit**

```bash
git add backend/src/apikeys/service.ts backend/test/apikeys.test.ts
git commit -m "feat(backend): add hashed eddy_ API keys"
```

---

### Task 6: API key REST endpoints

**Files:**
- Create: `backend/src/apikeys/routes.ts`
- Modify: `backend/src/app.ts` (mount the router)
- Test: `backend/test/apikeys-routes.test.ts`

**Interfaces:**
- Consumes: Task 5 service, `requireUser`, `readJsonBody`.
- Produces: `GET /v1/api-keys` → `{ api_keys: ApiKeySummary[] }`; `POST /v1/api-keys` `{ name }` → `201 CreatedApiKey`; `DELETE /v1/api-keys/:id` → `204`.

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/apikeys-routes.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { apiFetch, BASE, workerFetch } from './m4-fixtures';

describe('/v1/api-keys', () => {
  it('creates, lists and revokes a key', async () => {
    const { accessToken } = await createTestUser(env);
    const created = await apiFetch('/v1/api-keys', accessToken, { method: 'POST', body: JSON.stringify({ name: 'Claude Code' }) });
    expect(created.status).toBe(201);
    const body = await created.json<{ id: string; key: string; prefix: string }>();
    expect(body.key).toMatch(/^eddy_/);

    const listed = await (await apiFetch('/v1/api-keys', accessToken)).json<{ api_keys: Record<string, unknown>[] }>();
    expect(listed.api_keys).toHaveLength(1);
    expect(listed.api_keys[0]).not.toHaveProperty('key');
    expect(listed.api_keys[0]).not.toHaveProperty('key_hash');

    const del = await apiFetch(`/v1/api-keys/${body.id}`, accessToken, { method: 'DELETE' });
    expect(del.status).toBe(204);
    const after = await (await apiFetch('/v1/api-keys', accessToken)).json<{ api_keys: { revoked_at: string | null }[] }>();
    expect(after.api_keys[0].revoked_at).not.toBeNull();
  });

  it('requires a session', async () => {
    const res = await workerFetch(`${BASE()}/v1/api-keys`);
    expect(res.status).toBe(401);
  });

  it('rejects bad bodies and unknown ids', async () => {
    const { accessToken } = await createTestUser(env);
    expect((await apiFetch('/v1/api-keys', accessToken, { method: 'POST', body: '{' })).status).toBe(400);
    expect((await apiFetch('/v1/api-keys', accessToken, { method: 'POST', body: JSON.stringify({}) })).status).toBe(400);
    const missing = await apiFetch('/v1/api-keys/0192aaaa-0000-7000-8000-000000000000', accessToken, { method: 'DELETE' });
    expect(missing.status).toBe(404);
    expect((await missing.json<{ error: { code: string } }>()).error.code).toBe('not_found');
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/apikeys-routes.test.ts`
Expected: FAIL. `POST /v1/api-keys` returns 404 `not_found` from the M1 `notFound` handler.

- [ ] **Step 3: Implement the router**

```ts
// backend/src/apikeys/routes.ts
import { Hono } from 'hono';
import { z } from 'zod';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { readJsonBody } from '../lib/body';
import { createApiKey, listApiKeys, revokeApiKey } from './service';

const CreateApiKeyBody = z.object({ name: z.string() });

export const apiKeyRoutes = new Hono<AppEnv>();
apiKeyRoutes.use('*', requireUser);

apiKeyRoutes.get('/', async (c) => c.json({ api_keys: await listApiKeys(c.env.DB, c.get('userId')) }));

apiKeyRoutes.post('/', async (c) => {
  const body = CreateApiKeyBody.parse(await readJsonBody(c));
  return c.json(await createApiKey(c.env.DB, c.get('userId'), body.name), 201);
});

apiKeyRoutes.delete('/:id', async (c) => {
  await revokeApiKey(c.env.DB, c.get('userId'), c.req.param('id'));
  return c.body(null, 204);
});
```

- [ ] **Step 4: Mount it**

In `backend/src/app.ts`, add the import and the mount next to the other `/v1` routers:

```ts
import { apiKeyRoutes } from './apikeys/routes';
// inside buildApp(), with the other app.route(...) calls:
app.route('/v1/api-keys', apiKeyRoutes);
```

- [ ] **Step 5: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/apikeys-routes.test.ts`
Expected: PASS (3 tests).

- [ ] **Step 6: Commit**

```bash
git add backend/src/apikeys/routes.ts backend/src/app.ts backend/test/apikeys-routes.test.ts
git commit -m "feat(backend): add /v1/api-keys endpoints"
```

---

### Task 7: Pure plan validation in the engine

**Files:**
- Create: `backend/src/engine/plan-sets.ts`, `backend/src/engine/validate-plan.ts`
- Test: `backend/test/engine-validate-plan.test.ts`

**Interfaces:**
- Consumes: M3 `setEvents`, `recoveryAt`, `readyAt`, types `EngineInput`, `EngineSet`, `FatigueEvent`, `MuscleParams` (contracts §7); `Warning`; `formatLocal`.
- Produces (M5 and M6 extend `PLAN_RULES`; M6 and M8 extend `PROJECTION_EVENT_SOURCES`):
  - `DEFAULT_PLANNED_RIR = 2`; `planToEngineSets(doc, at: number, idPrefix: string): EngineSet[]`
  - `UNDER_RECOVERED_PCT = 85`
  - `interface PlanExercise { id; name; equipment: string[]; muscles: {muscle_id, role}[]; straightArm: boolean }`
  - `interface ProjectedPlan { id: string; doc: TemplateDoc; at: number }`, `interface PlanProfile { id; name; equipment: string[] }`
  - `interface PlanValidationInput { engine: EngineInput; exercises: Map<string, PlanExercise>; profile: PlanProfile | null; plan: ProjectedPlan; earlierPlans: ProjectedPlan[]; timezone: string }`
  - `interface PlanRuleContext extends PlanValidationInput { eventsBefore: FatigueEvent[]; eventsWithPlan: FatigueEvent[]; trainedMuscles: Set<string>; muscleParams: Map<string, MuscleParams> }`
  - `type PlanRule = (ctx: PlanRuleContext) => Warning[]`; `type EventSource = (input: EngineInput) => FatigueEvent[]`
  - `PROJECTION_EVENT_SOURCES: EventSource[]` (starts as `[setEvents]`); `PLAN_RULES: PlanRule[]` (starts as `[underRecoveredRule, overWeeklyMaxRule, equipmentMissingRule]`)
  - `trainedMuscles(doc, exercises): Set<string>`, `projectEvents(engine, plans, at): FatigueEvent[]`, `validatePlan(input): Warning[]`

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/engine-validate-plan.test.ts
import { describe, expect, it } from 'vitest';
import { setEvents } from '../src/engine';
import { DEFAULT_PLANNED_RIR, planToEngineSets } from '../src/engine/plan-sets';
import type { EngineInput, FatigueEvent, MuscleParams } from '../src/engine/types';
import {
  equipmentMissingRule, overWeeklyMaxRule, PLAN_RULES, PROJECTION_EVENT_SOURCES, trainedMuscles, underRecoveredRule,
  type PlanExercise, type PlanRuleContext,
} from '../src/engine/validate-plan';
import type { TemplateDoc } from '../src/shared/template-doc';

const AT = Date.parse('2026-10-01T07:00:00.000Z');
const HOUR = 3_600_000;
const chest: MuscleParams = { id: 'chest', tauH: 30, capacityC: 8, weeklyMin: 10, weeklyMax: 20 };

const exercises = new Map<string, PlanExercise>([
  ['bench', { id: 'bench', name: 'Bench Press', equipment: ['barbell'], muscles: [{ muscle_id: 'chest', role: 'primary' }, { muscle_id: 'triceps', role: 'secondary' }], straightArm: false }],
  ['pushup', { id: 'pushup', name: 'Push-up', equipment: ['body only'], muscles: [{ muscle_id: 'chest', role: 'primary' }], straightArm: false }],
  ['curl', { id: 'curl', name: 'Curl', equipment: ['dumbbell'], muscles: [{ muscle_id: 'biceps', role: 'primary' }], straightArm: false }],
]);

const doc: TemplateDoc = {
  v: 1,
  blocks: [
    { kind: 'warmup', items: [{ exercise_id: 'curl', sets: [{ type: 'warmup', reps_max: 10 }] }] },
    { kind: 'main', items: [
      { exercise_id: 'bench', sets: [{ type: 'normal', reps_min: 6, reps_max: 10, rir_target: 1 }, { type: 'failure', reps_max: 8 }] },
      { exercise_id: 'pushup', sets: [{ type: 'normal', reps_min: 10 }] },
    ] },
  ],
};

function ctx(over: Partial<PlanRuleContext>): PlanRuleContext {
  return {
    engine: { trainingStatus: 'trained', muscles: [chest], sets: [] } as unknown as EngineInput,
    exercises, profile: null, plan: { id: 'p', doc, at: AT }, earlierPlans: [], timezone: 'UTC',
    eventsBefore: [], eventsWithPlan: [], trainedMuscles: new Set(['chest']), muscleParams: new Map([['chest', chest]]),
    ...over,
  };
}
const ev = (hoursBefore: number, poolA: number, hardSets: number): FatigueEvent => ({ at: AT - hoursBefore * HOUR, muscleId: 'chest', poolA, poolB: 0, hardSets });

describe('planToEngineSets', () => {
  it('makes one synthetic set per template set at the plan time', () => {
    const sets = planToEngineSets(doc, AT, 'plan-1');
    expect(sets).toHaveLength(4);
    expect(sets.every((s) => s.at === AT)).toBe(true);
    expect(sets[1]).toMatchObject({ id: 'plan-1:1', exerciseId: 'bench', type: 'normal', reps: 10, rir: 1, rirEstimated: false });
    expect(sets[2]).toMatchObject({ type: 'failure', rir: 0 });
    expect(sets[3]).toMatchObject({ exerciseId: 'pushup', reps: 10, rir: DEFAULT_PLANNED_RIR, rirEstimated: true });
  });
});

describe('trainedMuscles', () => {
  it('uses primary muscles of items with at least one non-warm-up set', () => {
    expect([...trainedMuscles(doc, exercises)]).toEqual(['chest']);
  });
});

describe('underRecoveredRule', () => {
  it('warns when a trained muscle is projected below 85%', () => {
    const w = underRecoveredRule(ctx({ eventsBefore: [ev(1, 7, 6)] }));
    expect(w).toHaveLength(1);
    expect(w[0]).toMatchObject({ code: 'under_recovered', muscle_id: 'chest' });
    expect(w[0].message).toMatch(/chest projected \d+% recovered at Thu, 1 Oct, 07:00 \(below 85%\)/);
  });
  it('stays quiet when the muscle has recovered', () => {
    expect(underRecoveredRule(ctx({ eventsBefore: [ev(240, 7, 6)] }))).toEqual([]);
  });
});

describe('overWeeklyMaxRule', () => {
  it('warns when history plus the plan exceed the weekly max', () => {
    const history = [ev(24, 1, 9), ev(48, 1, 9)];
    const planned: FatigueEvent = { at: AT, muscleId: 'chest', poolA: 1, poolB: 0, hardSets: 4 };
    const w = overWeeklyMaxRule(ctx({ eventsBefore: history, eventsWithPlan: [...history, planned] }));
    expect(w).toEqual([{ code: 'over_weekly_max', muscle_id: 'chest', message: 'chest would reach 22 hard sets in the 7 days to this session (weekly max 20; 18 before this plan)' }]);
  });
  it('ignores sets older than 7 days', () => {
    const history = [ev(24 * 8, 1, 30)];
    const planned: FatigueEvent = { at: AT, muscleId: 'chest', poolA: 1, poolB: 0, hardSets: 4 };
    expect(overWeeklyMaxRule(ctx({ eventsBefore: history, eventsWithPlan: [...history, planned] }))).toEqual([]);
  });
});

describe('equipmentMissingRule', () => {
  it('flags exercises whose equipment is not in the profile, ignoring body-weight work', () => {
    const w = equipmentMissingRule(ctx({ profile: { id: 'home', name: 'Home', equipment: ['dumbbell'] } }));
    expect(w).toEqual([{ code: 'equipment_missing', exercise_id: 'bench', message: 'Bench Press needs barbell, which is not in the Home profile' }]);
  });
  it('does nothing without a profile', () => {
    expect(equipmentMissingRule(ctx({ profile: null }))).toEqual([]);
  });
});

describe('extension points', () => {
  it('start with the M4 rules and set events', () => {
    expect(PLAN_RULES).toEqual([underRecoveredRule, overWeeklyMaxRule, equipmentMissingRule]);
    expect(PROJECTION_EVENT_SOURCES).toEqual([setEvents]);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/engine-validate-plan.test.ts`
Expected: FAIL with "Failed to resolve import ../src/engine/plan-sets".

- [ ] **Step 3: Implement `plan-sets.ts`**

```ts
// backend/src/engine/plan-sets.ts
import type { TemplateDoc } from '../shared/template-doc';
import type { EngineSet } from './types';

/** Spec §7.1: a missing RIR is treated as 2. Planned sets without rir_target use the same default. */
export const DEFAULT_PLANNED_RIR = 2;

/** Converts a planned session into synthetic EngineSets at `at`, so M3's setEvents can project its fatigue. */
export function planToEngineSets(doc: TemplateDoc, at: number, idPrefix: string): EngineSet[] {
  const out: EngineSet[] = [];
  let n = 0;
  for (const block of doc.blocks) {
    for (const item of block.items) {
      for (const s of item.sets) {
        out.push({
          id: `${idPrefix}:${n++}`,
          at,
          exerciseId: item.exercise_id,
          type: s.type,
          side: null,
          reps: s.reps_max ?? s.reps_min ?? null,
          holdS: s.hold_s ?? null,
          weightKg: s.weight_kg ?? null,
          addedKg: s.added_kg ?? null,
          assistKg: s.assist_kg ?? null,
          durationS: s.duration_s ?? null,
          distanceM: s.distance_m ?? null,
          rir: s.type === 'failure' ? 0 : (s.rir_target ?? DEFAULT_PLANNED_RIR),
          rirEstimated: s.type !== 'failure' && s.rir_target === undefined,
          isMaxTest: false,
        });
      }
    }
  }
  return out;
}
```

- [ ] **Step 4: Implement `validate-plan.ts`**

```ts
// backend/src/engine/validate-plan.ts
import { formatLocal } from '../lib/zoned';
import type { Warning } from '../shared/plans';
import type { TemplateDoc } from '../shared/template-doc';
import { readyAt, recoveryAt, setEvents } from './index';
import { planToEngineSets } from './plan-sets';
import type { EngineInput, FatigueEvent, MuscleParams } from './types';

export const UNDER_RECOVERED_PCT = 85;
const WEEK_MS = 7 * 86_400_000;
const ALWAYS_AVAILABLE = new Set(['', 'body only', 'bodyweight', 'none']);

export interface PlanExercise {
  id: string;
  name: string;
  equipment: string[];
  muscles: { muscle_id: string; role: 'primary' | 'secondary' }[];
  straightArm: boolean;
}
export interface ProjectedPlan { id: string; doc: TemplateDoc; at: number }
export interface PlanProfile { id: string; name: string; equipment: string[] }
export interface PlanValidationInput {
  engine: EngineInput;
  exercises: Map<string, PlanExercise>;
  profile: PlanProfile | null;
  plan: ProjectedPlan;
  earlierPlans: ProjectedPlan[];
  timezone: string;
}
export interface PlanRuleContext extends PlanValidationInput {
  /** History plus earlier planned sessions, excluding this plan. */
  eventsBefore: FatigueEvent[];
  /** History plus earlier planned sessions plus this plan. */
  eventsWithPlan: FatigueEvent[];
  trainedMuscles: Set<string>;
  muscleParams: Map<string, MuscleParams>;
}
export type PlanRule = (ctx: PlanRuleContext) => Warning[];
export type EventSource = (input: EngineInput) => FatigueEvent[];

/** Event sources used for projection. M6 appends activityEvents; M8 appends gtgEvents. */
export const PROJECTION_EVENT_SOURCES: EventSource[] = [setEvents];

export function trainedMuscles(doc: TemplateDoc, exercises: Map<string, PlanExercise>): Set<string> {
  const out = new Set<string>();
  for (const block of doc.blocks) {
    for (const item of block.items) {
      if (!item.sets.some((s) => s.type !== 'warmup')) continue;
      const ex = exercises.get(item.exercise_id);
      if (!ex) continue;
      for (const m of ex.muscles) if (m.role === 'primary') out.add(m.muscle_id);
    }
  }
  return out;
}

export function projectEvents(engine: EngineInput, plans: ProjectedPlan[], at: number): FatigueEvent[] {
  const extra = plans.flatMap((p) => planToEngineSets(p.doc, p.at, p.id));
  const input: EngineInput = { ...engine, now: at, sets: [...engine.sets, ...extra] };
  return PROJECTION_EVENT_SOURCES.flatMap((source) => source(input));
}

const fmtSets = (n: number) => (Number.isInteger(n) ? String(n) : n.toFixed(1));

export const underRecoveredRule: PlanRule = (ctx) => {
  const at = ctx.plan.at;
  const out: Warning[] = [];
  for (const muscleId of ctx.trainedMuscles) {
    const params = ctx.muscleParams.get(muscleId);
    if (!params) continue;
    const events = ctx.eventsBefore.filter((e) => e.muscleId === muscleId);
    const pct = recoveryAt(events, params, at, ctx.engine.trainingStatus);
    if (pct >= UNDER_RECOVERED_PCT) continue;
    const ready = readyAt(events, params, at, ctx.engine.trainingStatus, UNDER_RECOVERED_PCT);
    out.push({
      code: 'under_recovered',
      muscle_id: muscleId,
      message:
        `${muscleId} projected ${Math.round(pct)}% recovered at ${formatLocal(at, ctx.timezone)} (below ${UNDER_RECOVERED_PCT}%)` +
        (ready ? `; reaches ${UNDER_RECOVERED_PCT}% around ${formatLocal(ready, ctx.timezone)}` : ''),
    });
  }
  return out;
};

export const overWeeklyMaxRule: PlanRule = (ctx) => {
  const at = ctx.plan.at;
  const inWeek = (e: FatigueEvent) => e.at > at - WEEK_MS && e.at <= at;
  const sum = (events: FatigueEvent[], muscleId: string) =>
    events.filter((e) => e.muscleId === muscleId && inWeek(e)).reduce((t, e) => t + e.hardSets, 0);
  const touched = new Set(ctx.eventsWithPlan.filter((e) => e.at === at && e.hardSets > 0).map((e) => e.muscleId));
  const out: Warning[] = [];
  for (const muscleId of touched) {
    const params = ctx.muscleParams.get(muscleId);
    if (!params) continue;
    const total = sum(ctx.eventsWithPlan, muscleId);
    if (total <= params.weeklyMax) continue;
    out.push({
      code: 'over_weekly_max',
      muscle_id: muscleId,
      message: `${muscleId} would reach ${fmtSets(total)} hard sets in the 7 days to this session (weekly max ${fmtSets(params.weeklyMax)}; ${fmtSets(sum(ctx.eventsBefore, muscleId))} before this plan)`,
    });
  }
  return out;
};

export const equipmentMissingRule: PlanRule = (ctx) => {
  if (!ctx.profile) return [];
  const have = new Set(ctx.profile.equipment.map((e) => e.trim().toLowerCase()));
  const seen = new Set<string>();
  const out: Warning[] = [];
  for (const block of ctx.plan.doc.blocks) {
    for (const item of block.items) {
      if (seen.has(item.exercise_id)) continue;
      seen.add(item.exercise_id);
      const ex = ctx.exercises.get(item.exercise_id);
      if (!ex) continue;
      const missing = ex.equipment.map((e) => e.trim().toLowerCase()).filter((e) => !ALWAYS_AVAILABLE.has(e) && !have.has(e));
      if (missing.length === 0) continue;
      out.push({
        code: 'equipment_missing',
        exercise_id: ex.id,
        message: `${ex.name} needs ${missing.join(', ')}, which is not in the ${ctx.profile.name} profile`,
      });
    }
  }
  return out;
};

/** Plan checks. M5 appends straight-arm spacing and skill-step jumps; M6 appends interference. */
export const PLAN_RULES: PlanRule[] = [underRecoveredRule, overWeeklyMaxRule, equipmentMissingRule];

/** Spec §7.7: projects recovery to the planned time, including earlier planned sessions, and returns warnings. Never throws for a valid plan. */
export function validatePlan(input: PlanValidationInput): Warning[] {
  const at = input.plan.at;
  const ctx: PlanRuleContext = {
    ...input,
    eventsBefore: projectEvents(input.engine, input.earlierPlans, at),
    eventsWithPlan: projectEvents(input.engine, [...input.earlierPlans, input.plan], at),
    trainedMuscles: trainedMuscles(input.plan.doc, input.exercises),
    muscleParams: new Map(input.engine.muscles.map((m) => [m.id, m])),
  };
  return PLAN_RULES.flatMap((rule) => rule(ctx));
}
```

- [ ] **Step 5: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/engine-validate-plan.test.ts`
Expected: PASS. If `planToEngineSets` fails to typecheck because M3's `EngineSet` has different field names, change only the object literal in `plan-sets.ts` and the `toMatchObject` expectations to M3's names. That is the single adaptation point.

- [ ] **Step 6: Commit**

```bash
git add backend/src/engine/plan-sets.ts backend/src/engine/validate-plan.ts backend/test/engine-validate-plan.test.ts
git commit -m "feat(engine): add validatePlan with recovery, volume and equipment rules"
```

---

### Task 8: Plan validation service and `POST /v1/plans/validate`

**Files:**
- Create: `backend/src/plans/settings.ts`, `backend/src/profiles/service.ts`, `backend/src/plans/validation-service.ts`, `backend/src/plans/routes.ts`
- Modify: `backend/src/app.ts` (mount), `backend/test/m4-fixtures.ts` (append fixtures)
- Test: `backend/test/plan-validate.test.ts`

**Interfaces:**
- Consumes: Tasks 2, 3, 4 and 7; M3 `loadEngineInput`; M1 `localDate`.
- Produces:
  - `loadPlanSettings(db, userId): Promise<{ timezone: string; preferredTrainingTime: string }>` (defaults `Australia/Sydney`, `07:00`)
  - `interface EquipmentProfileDto { id; name; equipment: string[]; default_weekdays: number[] }`, `listEquipmentProfiles(db, userId)`, `findEquipmentProfile(db, userId, id): Promise<EquipmentProfileDto | null>`, `resolveEquipmentProfile(db, userId, idOrName): Promise<EquipmentProfileDto>`
  - `validatePlanForUser(db, userId, args: { date; doc; profile: PlanProfile | null; excludePlanId?: string }, now: number): Promise<{ warnings: Warning[]; at: number; timezone: string }>`
  - `POST /v1/plans/validate` `{ date, doc, equipment_profile_id? }` → `{ warnings }`
  - fixtures `setUserSettings`, `insertWorkout`, `insertEquipmentProfile`, `planDoc`

- [ ] **Step 1: Append fixtures**

Append to `backend/test/m4-fixtures.ts`:

```ts
import { uuidv7 } from '../src/lib/ids';

export async function setUserSettings(
  userId: string,
  s: { timezone?: string; preferredTrainingTime?: string; preferences?: Record<string, unknown> } = {},
): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT OR REPLACE INTO user_settings (id, units, timezone, sex, birth_year, training_status, preferred_training_time, hr_rest, hr_max,
       protein_g_per_kg, bar_kg, plates, bands, default_rest_s, preferences, user_id, created_at, updated_at, deleted_at, server_seq)
     VALUES (?, 'metric', ?, NULL, NULL, 'trained', ?, NULL, NULL, 1.6, 20, '[]', '[]', 120, ?, ?, ?, ?, NULL, 0)`,
  ).bind(userId, s.timezone ?? 'UTC', s.preferredTrainingTime ?? '07:00', JSON.stringify(s.preferences ?? {}), userId, now, now).run();
}

export interface FixtureSet { reps: number; rir: number | null; type?: string; weightKg?: number }

/** Inserts a finished one-exercise workout. Sets complete 3 minutes apart starting 3 minutes after `startedAt`. */
export async function insertWorkout(userId: string, w: { startedAt: string; exerciseId: string; sets: FixtureSet[] }): Promise<string> {
  const now = new Date().toISOString();
  const workoutId = uuidv7();
  const weId = uuidv7();
  const start = Date.parse(w.startedAt);
  await env.DB.batch([
    env.DB.prepare(`INSERT INTO workouts (id, name, started_at, ended_at, source, user_id, created_at, updated_at, server_seq)
                    VALUES (?, 'Test workout', ?, ?, 'app', ?, ?, ?, 1)`)
      .bind(workoutId, w.startedAt, new Date(start + 3_600_000).toISOString(), userId, now, now),
    env.DB.prepare(`INSERT INTO workout_exercises (id, workout_id, exercise_id, sort, user_id, created_at, updated_at, server_seq)
                    VALUES (?, ?, ?, 0, ?, ?, ?, 1)`).bind(weId, workoutId, w.exerciseId, userId, now, now),
    ...w.sets.map((s, i) =>
      env.DB.prepare(`INSERT INTO sets (id, workout_exercise_id, sort, type, weight_kg, reps, rir, rir_estimated, completed_at, is_max_test,
                        user_id, created_at, updated_at, server_seq) VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, 0, ?, ?, ?, 1)`)
        .bind(uuidv7(), weId, i, s.type ?? 'normal', s.weightKg ?? 60, s.reps, s.rir, new Date(start + (i + 1) * 180_000).toISOString(), userId, now, now)),
  ]);
  return workoutId;
}

export async function insertEquipmentProfile(userId: string, p: { name: string; equipment: string[]; defaultWeekdays?: number[] }): Promise<string> {
  const id = uuidv7();
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO equipment_profiles (id, name, equipment, default_weekdays, sort, user_id, created_at, updated_at, deleted_at, server_seq)
     VALUES (?, ?, ?, ?, 0, ?, ?, ?, NULL, 1)`,
  ).bind(id, p.name, JSON.stringify(p.equipment), JSON.stringify(p.defaultWeekdays ?? []), userId, now, now).run();
  return id;
}

/** A one-exercise TemplateDoc with `sets` working sets at `rir`. */
export function planDoc(exerciseId: string, sets: number, rir = 2) {
  return {
    v: 1 as const,
    blocks: [{ kind: 'main' as const, items: [{ exercise_id: exerciseId, sets: Array.from({ length: sets }, () => ({ type: 'normal' as const, reps_min: 6, reps_max: 10, rir_target: rir })) }] }],
  };
}
```

(Move the `import { uuidv7 }` line to the top of the file with the other imports.)

- [ ] **Step 2: Write the failing test**

```ts
// backend/test/plan-validate.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { writeSyncedRow } from '../src/db/server-write';
import { validatePlanForUser } from '../src/plans/validation-service';
import { resolveEquipmentProfile } from '../src/profiles/service';
import { createTestUser } from './helpers';
import { apiFetch, insertEquipmentProfile, insertWorkout, planDoc, seedTestExercises, setUserSettings } from './m4-fixtures';

const NOW = Date.parse('2026-10-01T06:00:00.000Z');

async function user() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  await setUserSettings(u.userId, { timezone: 'UTC', preferredTrainingTime: '07:00' });
  return { ...u, ex };
}

async function insertPlanned(userId: string, date: string, doc: unknown, extra: Record<string, unknown> = {}) {
  await writeSyncedRow(env.DB, userId, 'planned_workouts', {
    id: crypto.randomUUID(), date, name: 'Earlier', status: 'planned', created_by: 'claude', rationale: 'r',
    equipment_profile_id: null, variant_group: null, doc, engine_warnings: [], ...extra,
  });
}

const codes = (w: { code: string; muscle_id?: string }[]) => w.map((x) => `${x.code}:${x.muscle_id ?? ''}`);

describe('validatePlanForUser', () => {
  it('projects to the preferred training time and flags recent hard work', async () => {
    const { userId, ex } = await user();
    await insertWorkout(userId, { startedAt: '2026-10-01T04:00:00.000Z', exerciseId: ex.bench, sets: Array.from({ length: 6 }, () => ({ reps: 8, rir: 0 })) });
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-01', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(r.at).toBe(Date.parse('2026-10-01T07:00:00.000Z'));
    expect(codes(r.warnings)).toContain('under_recovered:chest');
  });

  it('does not flag a muscle that has recovered', async () => {
    const { userId, ex } = await user();
    await insertWorkout(userId, { startedAt: '2026-09-20T06:00:00.000Z', exerciseId: ex.bench, sets: [{ reps: 8, rir: 3 }, { reps: 8, rir: 3 }] });
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-01', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(codes(r.warnings)).not.toContain('under_recovered:chest');
  });

  it('flags weekly volume over the max', async () => {
    const { userId, ex } = await user();
    for (const day of ['26', '27', '28', '29', '30']) {
      await insertWorkout(userId, { startedAt: `2026-09-${day}T06:00:00.000Z`, exerciseId: ex.bench, sets: Array.from({ length: 4 }, () => ({ reps: 8, rir: 2 })) });
    }
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-01', doc: planDoc(ex.bench, 4), profile: null }, NOW);
    expect(codes(r.warnings)).toContain('over_weekly_max:chest');
  });

  it('flags equipment the profile lacks', async () => {
    const { userId, ex } = await user();
    const profileId = await insertEquipmentProfile(userId, { name: 'Home', equipment: ['dumbbell'] });
    const profile = await resolveEquipmentProfile(env.DB, userId, profileId);
    const doc = { v: 1 as const, blocks: [{ kind: 'main' as const, items: [
      { exercise_id: ex.bench, sets: [{ type: 'normal' as const, reps_max: 8 }] },
      { exercise_id: ex.pushup, sets: [{ type: 'normal' as const, reps_max: 15 }] },
    ] }] };
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-05', doc, profile }, NOW);
    const eq = r.warnings.filter((w) => w.code === 'equipment_missing');
    expect(eq).toHaveLength(1);
    expect(eq[0].exercise_id).toBe(ex.bench);
  });

  it('includes earlier planned sessions, but not skipped ones', async () => {
    const { userId, ex } = await user();
    const before = await validatePlanForUser(env.DB, userId, { date: '2026-10-03', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(codes(before.warnings)).not.toContain('under_recovered:chest');

    await insertPlanned(userId, '2026-10-02', planDoc(ex.bench, 8), { status: 'skipped' });
    const skipped = await validatePlanForUser(env.DB, userId, { date: '2026-10-03', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(codes(skipped.warnings)).not.toContain('under_recovered:chest');

    await insertPlanned(userId, '2026-10-02', planDoc(ex.bench, 8));
    const after = await validatePlanForUser(env.DB, userId, { date: '2026-10-03', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(codes(after.warnings)).toContain('under_recovered:chest');
  });

  it('counts only one variant of an earlier variant group', async () => {
    const { userId, ex } = await user();
    await insertPlanned(userId, '2026-10-02', planDoc(ex.bench, 8), { variant_group: '2026-10-02' });
    await insertPlanned(userId, '2026-10-02', planDoc(ex.bench, 8), { variant_group: '2026-10-02' });
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-03', doc: planDoc(ex.bench, 6), profile: null }, NOW);
    expect(codes(r.warnings)).not.toContain('over_weekly_max:chest'); // 8 + 6 = 14, not 22
  });

  it('projects to now when the preferred time has already passed today', async () => {
    const { userId, ex } = await user();
    const late = Date.parse('2026-10-01T10:00:00.000Z');
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-01', doc: planDoc(ex.bench, 3), profile: null }, late);
    expect(r.at).toBe(late);
  });

  it('rejects unknown exercises with suggestions', async () => {
    const { userId } = await user();
    await expect(validatePlanForUser(env.DB, userId, { date: '2026-10-01', doc: planDoc('bench-pres', 3), profile: null }, NOW))
      .rejects.toMatchObject({ status: 400, code: 'bad_request', message: expect.stringMatching(/exercise 'bench-pres' not found; did you mean/) });
  });
});

describe('POST /v1/plans/validate', () => {
  it('returns warnings', async () => {
    const { accessToken, ex } = await user();
    const res = await apiFetch('/v1/plans/validate', accessToken, { method: 'POST', body: JSON.stringify({ date: '2026-10-05', doc: planDoc(ex.bench, 3) }) });
    expect(res.status).toBe(200);
    expect(Array.isArray((await res.json<{ warnings: unknown[] }>()).warnings)).toBe(true);
  });

  it('explains unknown exercises and profiles', async () => {
    const { accessToken, ex } = await user();
    const badEx = await apiFetch('/v1/plans/validate', accessToken, { method: 'POST', body: JSON.stringify({ date: '2026-10-05', doc: planDoc('bench-pres', 3) }) });
    expect(badEx.status).toBe(400);
    const body = await badEx.json<{ error: { details: { unknown_exercises: { exercise_id: string }[] } } }>();
    expect(body.error.details.unknown_exercises[0].exercise_id).toBe('bench-pres');

    const badProfile = await apiFetch('/v1/plans/validate', accessToken, { method: 'POST', body: JSON.stringify({ date: '2026-10-05', doc: planDoc(ex.bench, 3), equipment_profile_id: 'nope' }) });
    expect(badProfile.status).toBe(404);
  });

  it('rejects impossible dates', async () => {
    const { accessToken, ex } = await user();
    const res = await apiFetch('/v1/plans/validate', accessToken, { method: 'POST', body: JSON.stringify({ date: '2026-02-30', doc: planDoc(ex.bench, 3) }) });
    expect(res.status).toBe(400);
  });
});
```

- [ ] **Step 3: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/plan-validate.test.ts`
Expected: FAIL with "Failed to resolve import ../src/plans/validation-service".

- [ ] **Step 4: Implement `plans/settings.ts`**

```ts
// backend/src/plans/settings.ts
import { isHhMm } from '../lib/zoned';

export interface PlanSettings { timezone: string; preferredTrainingTime: string }

export const DEFAULT_TIMEZONE = 'Australia/Sydney';
export const DEFAULT_TRAINING_TIME = '07:00';

export async function loadPlanSettings(db: D1Database, userId: string): Promise<PlanSettings> {
  const row = await db
    .prepare('SELECT timezone, preferred_training_time FROM user_settings WHERE id = ? AND user_id = ? AND deleted_at IS NULL')
    .bind(userId, userId)
    .first<{ timezone: string | null; preferred_training_time: string | null }>();
  return {
    timezone: row?.timezone || DEFAULT_TIMEZONE,
    preferredTrainingTime: row?.preferred_training_time && isHhMm(row.preferred_training_time) ? row.preferred_training_time : DEFAULT_TRAINING_TIME,
  };
}
```

- [ ] **Step 5: Implement `profiles/service.ts`**

```ts
// backend/src/profiles/service.ts
import { ApiError } from '../lib/errors';

export interface EquipmentProfileDto { id: string; name: string; equipment: string[]; default_weekdays: number[] }

function jsonArray<T>(v: unknown): T[] {
  if (Array.isArray(v)) return v as T[];
  if (typeof v !== 'string') return [];
  try {
    const parsed: unknown = JSON.parse(v);
    return Array.isArray(parsed) ? (parsed as T[]) : [];
  } catch {
    return [];
  }
}

export async function listEquipmentProfiles(db: D1Database, userId: string): Promise<EquipmentProfileDto[]> {
  const { results } = await db
    .prepare('SELECT id, name, equipment, default_weekdays FROM equipment_profiles WHERE user_id = ? AND deleted_at IS NULL ORDER BY sort, name')
    .bind(userId)
    .all<{ id: string; name: string; equipment: string; default_weekdays: string }>();
  return results.map((r) => ({ id: r.id, name: r.name, equipment: jsonArray<string>(r.equipment), default_weekdays: jsonArray<number>(r.default_weekdays) }));
}

export async function findEquipmentProfile(db: D1Database, userId: string, id: string): Promise<EquipmentProfileDto | null> {
  return (await listEquipmentProfiles(db, userId)).find((p) => p.id === id) ?? null;
}

/** Finds a profile by id, or by case-insensitive name. The error lists the valid choices. */
export async function resolveEquipmentProfile(db: D1Database, userId: string, idOrName: string): Promise<EquipmentProfileDto> {
  const profiles = await listEquipmentProfiles(db, userId);
  const byId = profiles.find((p) => p.id === idOrName);
  if (byId) return byId;
  const key = idOrName.trim().toLowerCase();
  const byName = profiles.filter((p) => p.name.trim().toLowerCase() === key);
  if (byName.length === 1) return byName[0];
  const available = profiles.map((p) => `${p.name} (id ${p.id})`).join(', ');
  if (byName.length > 1) {
    throw new ApiError(400, 'bad_request', `equipment profile name '${idOrName}' is ambiguous; pass one of these ids: ${available}`);
  }
  if (profiles.length === 0) {
    throw new ApiError(404, 'not_found', `equipment profile '${idOrName}' not found; this user has no equipment profiles yet, so omit equipment_profile`);
  }
  throw new ApiError(404, 'not_found', `equipment profile '${idOrName}' not found; available profiles: ${available}`);
}
```

- [ ] **Step 6: Implement `plans/validation-service.ts`**

```ts
// backend/src/plans/validation-service.ts
import { decodeRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { loadEngineInput } from '../engine/load';
import { validatePlan, type PlanExercise, type PlanProfile, type ProjectedPlan } from '../engine/validate-plan';
import { loadCatalog, type CatalogExercise } from '../exercises/catalog';
import { assertKnownExercises, docExerciseIds } from '../exercises/resolve';
import { localDate } from '../lib/time';
import { zonedDateTimeToEpoch } from '../lib/zoned';
import type { Warning } from '../shared/plans';
import type { TemplateDoc } from '../shared/template-doc';
import { loadPlanSettings } from './settings';

export interface ValidateArgs { date: string; doc: TemplateDoc; profile: PlanProfile | null; excludePlanId?: string }
export interface ValidationOutcome { warnings: Warning[]; at: number; timezone: string }

function toPlanExercises(catalog: Map<string, CatalogExercise>): Map<string, PlanExercise> {
  const out = new Map<string, PlanExercise>();
  for (const e of catalog.values()) {
    out.set(e.id, { id: e.id, name: e.name, equipment: e.equipment, muscles: e.muscles, straightArm: e.straight_arm });
  }
  return out;
}

/** Planned or started sessions from `fromDate` up to the day before `beforeDate`. Keeps one variant per variant_group per day. */
async function earlierSessions(
  db: D1Database, userId: string, fromDate: string, beforeDate: string, excludeId: string | undefined,
  time: string, timezone: string, now: number,
): Promise<ProjectedPlan[]> {
  if (beforeDate <= fromDate) return [];
  const { results } = await db
    .prepare(`SELECT * FROM planned_workouts WHERE user_id = ? AND deleted_at IS NULL AND status IN ('planned', 'started')
              AND date >= ? AND date < ? ORDER BY date, created_at`)
    .bind(userId, fromDate, beforeDate)
    .all<Record<string, unknown>>();
  const seen = new Set<string>();
  const out: ProjectedPlan[] = [];
  for (const raw of results) {
    const row = decodeRow(SYNC_TABLES.planned_workouts, raw);
    const id = row.id as string;
    if (id === excludeId) continue;
    const key = `${row.date as string}|${(row.variant_group as string | null) ?? id}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push({ id, doc: row.doc as TemplateDoc, at: Math.max(zonedDateTimeToEpoch(row.date as string, time, timezone), now) });
  }
  return out;
}

export async function validatePlanForUser(db: D1Database, userId: string, args: ValidateArgs, now: number): Promise<ValidationOutcome> {
  const catalog = await loadCatalog(db, userId);
  assertKnownExercises(docExerciseIds(args.doc), catalog);
  const settings = await loadPlanSettings(db, userId);
  const at = Math.max(zonedDateTimeToEpoch(args.date, settings.preferredTrainingTime, settings.timezone), now);
  const today = localDate(new Date(now).toISOString(), settings.timezone);
  const earlierPlans = (
    await earlierSessions(db, userId, today, args.date, args.excludePlanId, settings.preferredTrainingTime, settings.timezone, now)
  ).filter((p) => p.at < at);
  const engine = await loadEngineInput(db, userId, now);
  const warnings = validatePlan({
    engine,
    exercises: toPlanExercises(catalog),
    profile: args.profile,
    plan: { id: args.excludePlanId ?? 'candidate', doc: args.doc, at },
    earlierPlans,
    timezone: settings.timezone,
  });
  return { warnings, at, timezone: settings.timezone };
}
```

- [ ] **Step 7: Implement the route and mount it**

```ts
// backend/src/plans/routes.ts
import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { readJsonBody } from '../lib/body';
import { resolveEquipmentProfile } from '../profiles/service';
import { ValidatePlanRequest } from '../shared/plans';
import { validatePlanForUser } from './validation-service';

export const planRoutes = new Hono<AppEnv>();
planRoutes.use('*', requireUser);

planRoutes.post('/validate', async (c) => {
  const body = ValidatePlanRequest.parse(await readJsonBody(c));
  const userId = c.get('userId');
  const profile = body.equipment_profile_id ? await resolveEquipmentProfile(c.env.DB, userId, body.equipment_profile_id) : null;
  const { warnings } = await validatePlanForUser(c.env.DB, userId, { date: body.date, doc: body.doc, profile }, Date.now());
  return c.json({ warnings });
});
```

In `backend/src/app.ts`:

```ts
import { planRoutes } from './plans/routes';
// inside buildApp():
app.route('/v1/plans', planRoutes);
```

- [ ] **Step 8: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/plan-validate.test.ts`
Expected: PASS (11 tests).

- [ ] **Step 9: Commit**

```bash
git add backend/src/plans backend/src/profiles/service.ts backend/src/app.ts backend/test/m4-fixtures.ts backend/test/plan-validate.test.ts
git commit -m "feat(backend): validate plans against projected recovery; POST /v1/plans/validate"
```

---

### Task 9: Planned workout service

**Files:**
- Create: `backend/src/plans/service.ts`
- Test: `backend/test/planned-service.test.ts`

**Interfaces:**
- Consumes: Tasks 3 and 8.
- Produces:
  - `MAX_PLAN_RANGE_DAYS = 62`
  - zod `CreatePlanInput { date, name, doc, rationale, equipment_profile?, variant_group? }` and `UpdatePlanInput { id, date?, name?, doc?, rationale?, equipment_profile?: string|null, variant_group?: string|null, status? }`
  - `listPlannedWorkouts(db, userId, from, to): Promise<PlannedWorkoutDto[]>`
  - `getPlannedWorkout(db, userId, id): Promise<PlannedWorkoutDto>`
  - `createPlannedWorkout(db, userId, input, { createdBy, now }): Promise<{ planned_workout; warnings; other_plans_on_date: { id; name; status; variant_group; equipment_profile_id }[] }>`
  - `updatePlannedWorkout(db, userId, input, now): Promise<{ planned_workout; warnings }>`
  - `deletePlannedWorkout(db, userId, id): Promise<{ deleted: string }>`

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/planned-service.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import {
  CreatePlanInput, createPlannedWorkout, deletePlannedWorkout, getPlannedWorkout, listPlannedWorkouts, updatePlannedWorkout,
} from '../src/plans/service';
import { createTestUser } from './helpers';
import { apiFetch, insertEquipmentProfile, planDoc, seedTestExercises, setUserSettings } from './m4-fixtures';

const NOW = Date.parse('2026-10-01T06:00:00.000Z');

async function user() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  await setUserSettings(u.userId, { timezone: 'UTC' });
  await insertEquipmentProfile(u.userId, { name: 'Home', equipment: ['dumbbell'] });
  return { ...u, ex };
}

const input = (exId: string, extra: Record<string, unknown> = {}) =>
  CreatePlanInput.parse({ date: '2026-10-02', name: 'Push', doc: planDoc(exId, 3), rationale: 'Chest is 100% recovered and at 4/10 weekly sets.', ...extra });

describe('planned workout service', () => {
  it('creates a plan with warnings, resolving the profile by name', async () => {
    const { userId, accessToken, ex } = await user();
    const r = await createPlannedWorkout(env.DB, userId, input(ex.bench, { equipment_profile: 'home' }), { createdBy: 'claude', now: NOW });
    expect(r.planned_workout).toMatchObject({ status: 'planned', created_by: 'claude', date: '2026-10-02', name: 'Push' });
    expect(r.warnings.map((w) => w.code)).toContain('equipment_missing');
    expect(r.planned_workout.engine_warnings).toEqual(r.warnings);
    expect(r.other_plans_on_date).toEqual([]);

    const pull = await apiFetch('/v1/sync', accessToken, { method: 'POST', body: JSON.stringify({ cursor: 0, changes: [] }) });
    const body = await pull.json<{ changes: { table: string; row: { id: string } }[] }>();
    expect(body.changes.some((c) => c.table === 'planned_workouts' && c.row.id === r.planned_workout.id)).toBe(true);
  });

  it('reports other plans on the same date', async () => {
    const { userId, ex } = await user();
    const first = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    const second = await createPlannedWorkout(env.DB, userId, input(ex.pushup), { createdBy: 'claude', now: NOW });
    expect(second.other_plans_on_date.map((p) => p.id)).toEqual([first.planned_workout.id]);
  });

  it('requires a rationale', () => {
    expect(CreatePlanInput.safeParse({ date: '2026-10-02', name: 'x', doc: planDoc('a', 1) }).success).toBe(false);
  });

  it('lists a date range and validates the range', async () => {
    const { userId, ex } = await user();
    await createPlannedWorkout(env.DB, userId, input(ex.bench, { date: '2026-10-02' }), { createdBy: 'claude', now: NOW });
    await createPlannedWorkout(env.DB, userId, input(ex.bench, { date: '2026-10-09' }), { createdBy: 'claude', now: NOW });
    expect((await listPlannedWorkouts(env.DB, userId, '2026-10-01', '2026-10-03')).map((p) => p.date)).toEqual(['2026-10-02']);
    await expect(listPlannedWorkouts(env.DB, userId, '2026-10-03', '2026-10-01')).rejects.toMatchObject({ status: 400 });
    await expect(listPlannedWorkouts(env.DB, userId, '2026-10-01', '2026-12-31')).rejects.toMatchObject({ status: 400 });
  });

  it('updates status without revalidating and re-validates doc changes', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    const renamed = await updatePlannedWorkout(env.DB, userId, { id: p.id, name: 'Push B', doc: planDoc(ex.pushup, 2) }, NOW);
    expect(renamed.planned_workout.name).toBe('Push B');
    expect(renamed.planned_workout.doc.blocks[0].items[0].exercise_id).toBe(ex.pushup);
    const skipped = await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'skipped' }, NOW);
    expect(skipped.planned_workout.status).toBe('skipped');
  });

  it('refuses content edits and deletion once a plan is started or done', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'started' }, NOW);
    await expect(updatePlannedWorkout(env.DB, userId, { id: p.id, doc: planDoc(ex.pushup, 1) }, NOW))
      .rejects.toMatchObject({ status: 409, code: 'conflict', message: expect.stringMatching(/already started.*Create a new plan instead/) });
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'done' }, NOW);
    await expect(deletePlannedWorkout(env.DB, userId, p.id)).rejects.toMatchObject({ status: 409 });
    expect((await getPlannedWorkout(env.DB, userId, p.id)).status).toBe('done');
  });

  it('tombstones deleted plans and explains unknown ids', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    expect(await deletePlannedWorkout(env.DB, userId, p.id)).toEqual({ deleted: p.id });
    expect(await listPlannedWorkouts(env.DB, userId, '2026-10-02', '2026-10-02')).toEqual([]);
    const row = await env.DB.prepare('SELECT deleted_at FROM planned_workouts WHERE id = ?').bind(p.id).first<{ deleted_at: string | null }>();
    expect(row?.deleted_at).not.toBeNull();
    await expect(getPlannedWorkout(env.DB, userId, p.id)).rejects.toMatchObject({ status: 404, message: expect.stringMatching(/get_planned_workouts/) });
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/planned-service.test.ts`
Expected: FAIL with "Failed to resolve import ../src/plans/service".

- [ ] **Step 3: Implement**

```ts
// backend/src/plans/service.ts
import { z } from 'zod';
import { decodeRow, readSyncedRow, writeSyncedRow, type WireRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { nowIso } from '../lib/time';
import { daysBetween } from '../lib/zoned';
import { findEquipmentProfile, resolveEquipmentProfile, type EquipmentProfileDto } from '../profiles/service';
import { LocalDate, PlannedStatus, type PlannedWorkoutDto, type Warning } from '../shared/plans';
import { TemplateDoc } from '../shared/template-doc';
import { validatePlanForUser } from './validation-service';

export const MAX_PLAN_RANGE_DAYS = 62;

export const CreatePlanInput = z.object({
  date: LocalDate,
  name: z.string().trim().min(1).max(120).describe('Short session name shown in the app, e.g. "Push A"'),
  doc: TemplateDoc,
  rationale: z.string().trim().min(1).max(4000).describe('2-5 sentences citing recovery %, weekly sets and progression targets'),
  equipment_profile: z.string().min(1).optional().describe('Equipment profile id or name, from list_equipment_profiles'),
  variant_group: z.string().trim().min(1).max(64).optional().describe('Same value on alternative plans for the same day, e.g. the date'),
});
export type CreatePlanInput = z.infer<typeof CreatePlanInput>;

export const UpdatePlanInput = z.object({
  id: z.string().min(1).describe('Planned workout id from get_planned_workouts'),
  date: LocalDate.optional(),
  name: z.string().trim().min(1).max(120).optional(),
  doc: TemplateDoc.optional(),
  rationale: z.string().trim().min(1).max(4000).optional(),
  equipment_profile: z.string().min(1).nullable().optional().describe('Profile id or name; null clears it'),
  variant_group: z.string().trim().min(1).max(64).nullable().optional(),
  status: PlannedStatus.optional(),
});
export type UpdatePlanInput = z.infer<typeof UpdatePlanInput>;

function toDto(row: WireRow): PlannedWorkoutDto {
  return {
    id: row.id as string,
    date: row.date as string,
    name: row.name as string,
    status: row.status as PlannedWorkoutDto['status'],
    created_by: row.created_by as PlannedWorkoutDto['created_by'],
    rationale: (row.rationale as string | null) ?? null,
    equipment_profile_id: (row.equipment_profile_id as string | null) ?? null,
    variant_group: (row.variant_group as string | null) ?? null,
    doc: row.doc as TemplateDoc,
    engine_warnings: (row.engine_warnings as Warning[] | null) ?? [],
    created_at: row.created_at as string,
    updated_at: row.updated_at as string,
  };
}

function toRow(p: PlannedWorkoutDto): WireRow {
  return {
    id: p.id, date: p.date, name: p.name, status: p.status, created_by: p.created_by, rationale: p.rationale,
    equipment_profile_id: p.equipment_profile_id, variant_group: p.variant_group, doc: p.doc, engine_warnings: p.engine_warnings,
  };
}

export async function listPlannedWorkouts(db: D1Database, userId: string, from: string, to: string): Promise<PlannedWorkoutDto[]> {
  const span = daysBetween(from, to);
  if (span < 0) throw new ApiError(400, 'bad_request', `'to' (${to}) is before 'from' (${from})`);
  if (span > MAX_PLAN_RANGE_DAYS) throw new ApiError(400, 'bad_request', `date range too large: at most ${MAX_PLAN_RANGE_DAYS} days`);
  const { results } = await db
    .prepare('SELECT * FROM planned_workouts WHERE user_id = ? AND deleted_at IS NULL AND date >= ? AND date <= ? ORDER BY date, created_at')
    .bind(userId, from, to)
    .all<Record<string, unknown>>();
  return results.map((r) => toDto(decodeRow(SYNC_TABLES.planned_workouts, r)));
}

export async function getPlannedWorkout(db: D1Database, userId: string, id: string): Promise<PlannedWorkoutDto> {
  const row = await readSyncedRow(db, userId, 'planned_workouts', id);
  if (!row || row.deleted_at) {
    throw new ApiError(404, 'not_found', `planned workout '${id}' not found; call get_planned_workouts(from, to) to list plan ids`);
  }
  return toDto(row);
}

export async function createPlannedWorkout(
  db: D1Database, userId: string, input: CreatePlanInput, opts: { createdBy: 'claude' | 'user'; now: number },
) {
  const profile = input.equipment_profile ? await resolveEquipmentProfile(db, userId, input.equipment_profile) : null;
  const { warnings } = await validatePlanForUser(db, userId, { date: input.date, doc: input.doc, profile }, opts.now);
  const id = uuidv7();
  const row = await writeSyncedRow(db, userId, 'planned_workouts', {
    id, date: input.date, name: input.name, status: 'planned', created_by: opts.createdBy, rationale: input.rationale,
    equipment_profile_id: profile?.id ?? null, variant_group: input.variant_group ?? null, doc: input.doc, engine_warnings: warnings,
  });
  const others = (await listPlannedWorkouts(db, userId, input.date, input.date)).filter((p) => p.id !== id);
  return {
    planned_workout: toDto(row),
    warnings,
    other_plans_on_date: others.map((p) => ({ id: p.id, name: p.name, status: p.status, variant_group: p.variant_group, equipment_profile_id: p.equipment_profile_id })),
  };
}

export async function updatePlannedWorkout(db: D1Database, userId: string, input: UpdatePlanInput, now: number) {
  const current = await getPlannedWorkout(db, userId, input.id);
  const changesContent = input.doc !== undefined || input.date !== undefined || input.equipment_profile !== undefined;
  if (changesContent && (current.status === 'started' || current.status === 'done')) {
    throw new ApiError(409, 'conflict',
      `planned workout '${current.id}' is already ${current.status}; its date, doc and equipment profile can no longer change. Create a new plan instead.`);
  }

  let profile: EquipmentProfileDto | null;
  if (input.equipment_profile === null) profile = null;
  else if (input.equipment_profile !== undefined) profile = await resolveEquipmentProfile(db, userId, input.equipment_profile);
  else profile = current.equipment_profile_id ? await findEquipmentProfile(db, userId, current.equipment_profile_id) : null;

  const next: PlannedWorkoutDto = {
    ...current,
    date: input.date ?? current.date,
    name: input.name ?? current.name,
    doc: input.doc ?? current.doc,
    rationale: input.rationale ?? current.rationale,
    variant_group: input.variant_group === undefined ? current.variant_group : input.variant_group,
    status: input.status ?? current.status,
    equipment_profile_id: input.equipment_profile === undefined ? current.equipment_profile_id : (profile?.id ?? null),
  };

  let warnings = current.engine_warnings;
  if (next.status === 'planned') {
    ({ warnings } = await validatePlanForUser(db, userId, { date: next.date, doc: next.doc, profile, excludePlanId: current.id }, now));
  }
  const row = await writeSyncedRow(db, userId, 'planned_workouts', toRow({ ...next, engine_warnings: warnings }));
  return { planned_workout: toDto(row), warnings };
}

export async function deletePlannedWorkout(db: D1Database, userId: string, id: string): Promise<{ deleted: string }> {
  const current = await getPlannedWorkout(db, userId, id);
  if (current.status === 'started' || current.status === 'done') {
    throw new ApiError(409, 'conflict', `planned workout '${id}' is ${current.status}; it is part of the training history and cannot be deleted`);
  }
  await writeSyncedRow(db, userId, 'planned_workouts', { ...toRow(current), deleted_at: nowIso() });
  return { deleted: id };
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/planned-service.test.ts`
Expected: PASS (7 tests).

- [ ] **Step 5: Commit**

```bash
git add backend/src/plans/service.ts backend/test/planned-service.test.ts
git commit -m "feat(backend): add planned workout service"
```

---

### Task 10: MCP server core (stateless handler, registry, instructions)

**Files:**
- Modify: `backend/package.json` (dependencies), `backend/wrangler.jsonc` (`compatibility_flags`)
- Create: `backend/src/mcp/context.ts`, `backend/src/mcp/result.ts`, `backend/src/mcp/instructions.ts`, `backend/src/mcp/doc-help.ts`, `backend/src/mcp/registry.ts`, `backend/src/mcp/server.ts`, `backend/src/mcp/handler.ts`
- Create: `backend/test/mcp-harness.ts`
- Test: `backend/test/mcp-core.test.ts`

**Interfaces:**
- Consumes: `ApiError`; `Env`.
- Produces:
  - `interface EddyAuthProps { userId: string; via: 'oauth' | 'api_key' }`
  - `interface ToolContext { env: Env; db: D1Database; userId: string; now: () => number }`
  - `type McpRegistrar = (server: McpServer, ctx: ToolContext) => void`
  - `MCP_REGISTRARS: McpRegistrar[]` (empty here; Tasks 12–17 append)
  - `json(data): CallToolResult`, `toolError(message): CallToolResult`, `run(fn: () => Promise<unknown>): Promise<CallToolResult>`
  - `SERVER_INSTRUCTIONS: string`, `TEMPLATE_DOC_HELP: string`, `SERVER_INFO = { name: 'eddy', title: 'Eddy', version: '1.0.0' }`
  - `createEddyMcpServer(ctx: ToolContext): McpServer`
  - `MCP_ROUTE = '/mcp'`, `serveMcp(request, env, ctx, props: EddyAuthProps): Promise<Response>`, `mcpApiHandler: { fetch(request, env, ctx) }` (reads `ctx.props`)
  - test harness: `connectDirect(userId): Promise<Client>`, `connectWithToken(token): Promise<Client>`, `textOf(result)`, `callJson<T>(client, name, args?)`, `callError(client, name, args?)`

- [ ] **Step 1: Install dependencies and enable Node compatibility**

Run:

```bash
pnpm --filter backend add agents@0.24.0 @modelcontextprotocol/server@2.0.0 zod@^4.2.0
pnpm --filter backend add -D @modelcontextprotocol/client@2.0.0
```

Expected: the packages are added to `backend/package.json`. pnpm may warn about unmet optional peers of `agents` (`ai`, `react`, `vite`, …). Those peers belong to features Eddy does not use, so ignore the warnings. If M1 pinned zod 3, the upgrade to zod 4 is needed because `@modelcontextprotocol/server@2.0.0` depends on `zod ^4.2.0`. Run `pnpm --filter backend test` afterwards to confirm that M1–M3 schemas still pass.

In `backend/wrangler.jsonc`, make sure `compatibility_flags` contains `"nodejs_compat"` (`agents/mcp/server` imports `node:async_hooks`):

```jsonc
  "compatibility_flags": ["nodejs_compat"],
```

- [ ] **Step 2: Write the test harness**

```ts
// backend/test/mcp-harness.ts
import { Client, StreamableHTTPClientTransport, type CallToolResult } from '@modelcontextprotocol/client';
import { createExecutionContext, env } from 'cloudflare:test';
import { serveMcp } from '../src/mcp/handler';
import { BASE, workerFetch } from './m4-fixtures';

/** Connects an MCP client straight to the MCP handler as `userId`, bypassing OAuth. */
export async function connectDirect(userId: string): Promise<Client> {
  const client = new Client({ name: 'eddy-test', version: '1.0.0' });
  const transport = new StreamableHTTPClientTransport(new URL(`${BASE()}/mcp`), {
    fetch: (url, init) => serveMcp(new Request(url, init), env, createExecutionContext(), { userId, via: 'api_key' }),
  });
  await client.connect(transport);
  return client;
}

/** Connects through the whole Worker (OAuth provider included) with a bearer token. */
export async function connectWithToken(token: string): Promise<Client> {
  const client = new Client({ name: 'eddy-test', version: '1.0.0' });
  const transport = new StreamableHTTPClientTransport(new URL(`${BASE()}/mcp`), {
    fetch: (url, init) => workerFetch(url, init),
    authProvider: { token: async () => token },
  });
  await client.connect(transport);
  return client;
}

export function textOf(result: CallToolResult): string {
  return result.content
    .filter((c): c is { type: 'text'; text: string } => c.type === 'text')
    .map((c) => c.text)
    .join('\n');
}

export async function callJson<T = Record<string, unknown>>(client: Client, name: string, args: Record<string, unknown> = {}): Promise<T> {
  const result = (await client.callTool({ name, arguments: args })) as CallToolResult;
  if (result.isError) throw new Error(`tool ${name} failed: ${textOf(result)}`);
  return JSON.parse(textOf(result)) as T;
}

export async function callError(client: Client, name: string, args: Record<string, unknown> = {}): Promise<string> {
  const result = (await client.callTool({ name, arguments: args })) as CallToolResult;
  if (!result.isError) throw new Error(`expected ${name} to fail but it returned: ${textOf(result)}`);
  return textOf(result);
}
```

- [ ] **Step 3: Write the failing test**

```ts
// backend/test/mcp-core.test.ts
import { createExecutionContext, env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { z } from 'zod';
import { ApiError } from '../src/lib/errors';
import { mcpApiHandler } from '../src/mcp/handler';
import { run } from '../src/mcp/result';
import { createTestUser } from './helpers';
import { connectDirect } from './mcp-harness';
import { BASE } from './m4-fixtures';

describe('Eddy MCP server', () => {
  it('announces itself with instructions', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    expect(client.getServerVersion()).toMatchObject({ name: 'eddy', version: '1.0.0' });
    const instructions = client.getInstructions() ?? '';
    expect(instructions).toContain('Call get_training_state first');
    expect(instructions).toContain('variant_group');
    expect(instructions).toContain('rationale');
    expect(instructions).toContain('eddy://docs/training-science');
    await client.close();
  });

  it('refuses requests that reach the handler without auth props', async () => {
    const res = await mcpApiHandler.fetch(new Request(`${BASE()}/mcp`, { method: 'POST', body: '{}' }), env, createExecutionContext());
    expect(res.status).toBe(401);
  });
});

describe('run()', () => {
  it('wraps data as JSON text', async () => {
    expect(await run(async () => ({ a: 1 }))).toEqual({ content: [{ type: 'text', text: '{"a":1}' }] });
  });
  it('turns ApiError into its actionable message', async () => {
    const r = await run(async () => { throw new ApiError(404, 'not_found', "planned workout 'x' not found; call get_planned_workouts"); });
    expect(r).toEqual({ content: [{ type: 'text', text: "planned workout 'x' not found; call get_planned_workouts" }], isError: true });
  });
  it('lists zod issues by path', async () => {
    const r = await run(async () => z.object({ date: z.string().min(10) }).parse({ date: 'x' }));
    expect(r.isError).toBe(true);
    expect((r.content[0] as { text: string }).text).toMatch(/^invalid arguments: date: /);
  });
  it('hides unexpected errors', async () => {
    const r = await run(async () => { throw new Error('D1_ERROR: secret detail'); });
    expect((r.content[0] as { text: string }).text).not.toContain('secret');
    expect(r.isError).toBe(true);
  });
});
```

- [ ] **Step 4: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/mcp-core.test.ts`
Expected: FAIL with "Failed to resolve import ../src/mcp/handler".

- [ ] **Step 5: Implement `context.ts`, `result.ts` and `registry.ts`**

```ts
// backend/src/mcp/context.ts
import type { McpServer } from '@modelcontextprotocol/server';
import type { Env } from '../env';

/** Stored in OAuth grants and returned by the API-key resolver; arrives as ctx.props on /mcp. */
export interface EddyAuthProps { userId: string; via: 'oauth' | 'api_key' }

export interface ToolContext { env: Env; db: D1Database; userId: string; now: () => number }

/** Registers a group of tools, resources or prompts. One file per group under mcp/tools/. */
export type McpRegistrar = (server: McpServer, ctx: ToolContext) => void;
```

```ts
// backend/src/mcp/result.ts
import type { CallToolResult } from '@modelcontextprotocol/server';
import { ZodError } from 'zod';
import { ApiError } from '../lib/errors';

export function json(data: unknown): CallToolResult {
  return { content: [{ type: 'text', text: JSON.stringify(data) }] };
}

export function toolError(message: string): CallToolResult {
  return { content: [{ type: 'text', text: message }], isError: true };
}

/** Runs a tool body. Expected failures become actionable tool errors; unexpected ones are logged and hidden. */
export async function run(fn: () => Promise<unknown>): Promise<CallToolResult> {
  try {
    return json(await fn());
  } catch (e) {
    if (e instanceof ApiError) return toolError(e.message);
    if (e instanceof ZodError) {
      return toolError(`invalid arguments: ${e.issues.map((i) => `${i.path.join('.') || '(root)'}: ${i.message}`).join('; ')}`);
    }
    console.error('mcp tool failed', e);
    return toolError('internal error while running this tool; retry once, then tell the user the Eddy server failed');
  }
}
```

```ts
// backend/src/mcp/registry.ts
import type { McpRegistrar } from './context';

/**
 * Every tool, resource and prompt group on the Eddy MCP server.
 * Later milestones add a file under mcp/tools/ and append its registrar here.
 */
export const MCP_REGISTRARS: McpRegistrar[] = [];
```

- [ ] **Step 6: Write the instructions and TemplateDoc help**

```ts
// backend/src/mcp/instructions.ts
export const SERVER_INSTRUCTIONS = `Eddy is the user's personal training app for strength, calisthenics and recovery. You plan the training; the app logs sessions and shows your plans on its Today screen.

Rules:
- Call get_training_state first in every conversation that plans or reviews training. Its recovery %, ready_at, weekly hard sets, next targets and deload flags come from Eddy's training engine. Use them as given; do not recompute them.
- Follow the rules in the resource eddy://docs/training-science (training-science.md). In short: train a muscle only when it will be at least 85-90% recovered and is under its weekly target; count sets fractionally (primary 1, secondary 0.5; hard sets end at RIR 4 or less); progress with double progression; deload when the engine flags it.
- Always write a rationale when you create or update a planned workout: 2-5 sentences that cite the recovery %, weekly sets against target, and progression targets you used.
- When the day's location is uncertain, create one plan per equipment profile for that day and give them the same variant_group (use the date). The user picks the variant in the app.
- Before you create a plan, call get_planned_workouts for that date. Update an existing plan with status "planned" instead of creating a duplicate. Never change a plan whose status is "started" or "done".
- Use only exercise ids that search_exercises, list_routines or get_workout_history returned. If a tool says an id is not found, use one of the ids it suggests.
- create_planned_workout and update_planned_workout return engine warnings (under_recovered, over_weekly_max, equipment_missing, and later straight_arm_spacing, skill_step_jump, interference). Change the plan until the warnings are gone, or explain in the rationale why you accept one.
- Units: kg, m, s. Dates are the user's local dates (YYYY-MM-DD).
- For a full morning planning run, use the morning_plan prompt, or call get_planning_instructions and follow what it returns.`;
```

```ts
// backend/src/mcp/doc-help.ts
export const TEMPLATE_DOC_HELP = `doc is a TemplateDoc JSON object:
{"v":1,"blocks":[{"kind":"warmup"|"main"|"cooldown","items":[{"exercise_id":"<id from search_exercises>","superset":"A" (optional; same letter = superset),"rest_s":120 (optional),"notes":"..." (optional),"sets":[{"type":"warmup"|"normal"|"drop"|"failure"|"negative","reps_min":6,"reps_max":10,"weight_kg":60,"added_kg":10,"assist_kg":15,"hold_s":20,"duration_s":600,"distance_m":1000,"rir_target":2}]}]}]}
Each item needs at least one set, and every set field except "type" is optional. Use weight_kg for loaded lifts, added_kg or assist_kg for weighted or band-assisted body-weight work, hold_s for holds, and rir_target (0-5) on working sets.`;
```

- [ ] **Step 7: Implement `server.ts` and `handler.ts`**

```ts
// backend/src/mcp/server.ts
import { McpServer } from '@modelcontextprotocol/server';
import type { ToolContext } from './context';
import { SERVER_INSTRUCTIONS } from './instructions';
import { MCP_REGISTRARS } from './registry';

export const SERVER_INFO = { name: 'eddy', title: 'Eddy', version: '1.0.0' };

/** Builds a fresh server for one request. The stateless handler requires a new instance per request. */
export function createEddyMcpServer(ctx: ToolContext): McpServer {
  const server = new McpServer({ ...SERVER_INFO }, { instructions: SERVER_INSTRUCTIONS });
  for (const register of MCP_REGISTRARS) register(server, ctx);
  return server;
}
```

```ts
// backend/src/mcp/handler.ts
import { createMcpHandler } from 'agents/mcp/server';
import type { Env } from '../env';
import type { EddyAuthProps, ToolContext } from './context';
import { createEddyMcpServer } from './server';

export const MCP_ROUTE = '/mcp';

/** Serves one MCP request for an authenticated user (stateless streamable HTTP; legacy 2025 clients supported). */
export function serveMcp(request: Request, env: Env, ctx: ExecutionContext, props: EddyAuthProps): Promise<Response> {
  const toolCtx: ToolContext = { env, db: env.DB, userId: props.userId, now: () => Date.now() };
  return createMcpHandler(() => createEddyMcpServer(toolCtx), { route: MCP_ROUTE })(request, env, ctx);
}

/** The OAuthProvider apiHandler. The provider has already verified the token and set ctx.props. */
export const mcpApiHandler = {
  fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const props = (ctx as ExecutionContext & { props?: Partial<EddyAuthProps> }).props;
    if (!props?.userId || (props.via !== 'oauth' && props.via !== 'api_key')) {
      return Promise.resolve(new Response('Unauthorized', { status: 401 }));
    }
    return serveMcp(request, env, ctx, { userId: props.userId, via: props.via });
  },
};
```

- [ ] **Step 8: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/mcp-core.test.ts`
Expected: PASS (6 tests).

- [ ] **Step 9: Run the whole suite and the typecheck**

Run: `pnpm --filter backend test && pnpm --filter backend typecheck`
Expected: all tests PASS and no type errors. If `tsc` reports `Cannot find name 'Buffer'` inside `node_modules/@modelcontextprotocol/*`, set `"skipLibCheck": true` in `backend/tsconfig.json`.

- [ ] **Step 10: Commit**

```bash
git add backend/package.json pnpm-lock.yaml backend/wrangler.jsonc backend/src/mcp backend/test/mcp-harness.ts backend/test/mcp-core.test.ts
git commit -m "feat(mcp): add stateless Eddy MCP server core with tool registry"
```

---

### Task 11: Worker entry: OAuthProvider, API-key bearer tokens, contract update

**Files:**
- Modify: `backend/package.json`, `backend/wrangler.jsonc`, `backend/src/env.ts`, `backend/src/index.ts`, `docs/superpowers/plans/00-contracts.md`
- Create: `backend/src/oauth/provider.ts`, `backend/src/cron.ts`
- Test: `backend/test/worker-entry.test.ts`

**Interfaces:**
- Consumes: `authenticateApiKey` (Task 5), `mcpApiHandler` (Task 10), `buildApp()` (M1).
- Produces:
  - `mcpResource(baseUrl): string`, `resolveApiKeyToken(input): Promise<ResolveExternalTokenResult | null>`, `buildOAuthOptions(baseUrl, handlers): OAuthProviderOptions<Env>`
  - `index.ts` default export `{ fetch, scheduled }`; `fetch` → `providerFor(env).fetch`
  - Endpoints: `/.well-known/oauth-authorization-server`, `/.well-known/oauth-protected-resource/mcp`, `/oauth/token`, `/oauth/register` (provider); `/mcp` (protected)
  - `env.OAUTH_KV`, `env.OAUTH_PROVIDER` (injected), `env.APPLE_SERVICES_ID`, optional secrets `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY`

- [ ] **Step 1: Install the provider, create the KV namespace, update config**

Run:

```bash
pnpm --filter backend add @cloudflare/workers-oauth-provider@^1.2.1
pnpm --filter backend exec wrangler kv namespace create OAUTH_KV
```

Expected: the second command prints a KV namespace `id`. If Wrangler is not logged in (contracts §11 prerequisite), it prints an authentication error. In that case use `00000000000000000000000000000000` as the id for now, because local dev and tests do not need a real one. Step 7 adds replacing it to contracts §11.

In `backend/wrangler.jsonc`, set:

```jsonc
  "compatibility_flags": ["nodejs_compat", "global_fetch_strictly_public"],
  "kv_namespaces": [{ "binding": "OAUTH_KV", "id": "<id printed above>" }],
```

and add to `"vars"`:

```jsonc
    "APPLE_SERVICES_ID": "au.eddy.web"
```

Add these members to the `Env` type in `backend/src/env.ts`. Keep every existing member. Skip any that `wrangler types` already generated:

```ts
import type { OAuthHelpers } from '@cloudflare/workers-oauth-provider';
// members of Env:
  OAUTH_KV: KVNamespace;
  /** Injected by OAuthProvider before our handlers run; not a wrangler binding. */
  OAUTH_PROVIDER: OAuthHelpers;
  APPLE_SERVICES_ID: string;
  /** Web Sign in with Apple client-secret material (secrets). Absent locally. */
  APPLE_TEAM_ID?: string;
  APPLE_KEY_ID?: string;
  APPLE_PRIVATE_KEY?: string;
```

- [ ] **Step 2: Write the failing test**

```ts
// backend/test/worker-entry.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { connectWithToken } from './mcp-harness';
import { apiFetch, BASE, workerFetch } from './m4-fixtures';

const initialize = JSON.stringify({
  jsonrpc: '2.0', id: 1, method: 'initialize',
  params: { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 't', version: '1' } },
});

function postMcp(authorization?: string): Promise<Response> {
  const headers: Record<string, string> = { 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream' };
  if (authorization) headers.Authorization = authorization;
  return workerFetch(`${BASE()}/mcp`, { method: 'POST', headers, body: initialize });
}

async function newKey(accessToken: string): Promise<{ id: string; key: string }> {
  const res = await apiFetch('/v1/api-keys', accessToken, { method: 'POST', body: JSON.stringify({ name: 'test' }) });
  return res.json<{ id: string; key: string }>();
}

describe('worker entry', () => {
  it('still serves /v1 through the default handler', async () => {
    const { accessToken } = await createTestUser(env);
    expect((await apiFetch('/v1/api-keys', accessToken)).status).toBe(200);
  });

  it('publishes OAuth metadata', async () => {
    const pr = await workerFetch(`${BASE()}/.well-known/oauth-protected-resource/mcp`);
    expect(pr.status).toBe(200);
    expect((await pr.json<{ resource: string }>()).resource).toBe(`${BASE()}/mcp`);

    const as = await workerFetch(`${BASE()}/.well-known/oauth-authorization-server`);
    const meta = await as.json<{ authorization_endpoint: string; token_endpoint: string; registration_endpoint: string }>();
    expect(meta.authorization_endpoint).toBe(`${BASE()}/oauth/authorize`);
    expect(meta.token_endpoint).toBe(`${BASE()}/oauth/token`);
    expect(meta.registration_endpoint).toBe(`${BASE()}/oauth/register`);
  });

  it('challenges unauthenticated MCP requests', async () => {
    const res = await postMcp();
    expect(res.status).toBe(401);
    expect(res.headers.get('WWW-Authenticate')).toContain('resource_metadata=');
  });

  it('accepts an eddy_ API key as a bearer token', async () => {
    const { accessToken } = await createTestUser(env);
    const { key } = await newKey(accessToken);
    const client = await connectWithToken(key);
    expect(client.getServerVersion()?.name).toBe('eddy');
    await client.close();
  });

  it('rejects revoked keys, random strings and provider-format tokens', async () => {
    const { accessToken } = await createTestUser(env);
    const { id, key } = await newKey(accessToken);
    await apiFetch(`/v1/api-keys/${id}`, accessToken, { method: 'DELETE' });
    for (const token of [key, 'not-a-key', 'user:grant:secret']) {
      const res = await postMcp(`Bearer ${token}`);
      expect(res.status, token).toBe(401);
      expect(res.headers.get('WWW-Authenticate')).toContain('invalid_token');
    }
  });

  it('does not accept a session access token on /mcp', async () => {
    const { accessToken } = await createTestUser(env);
    expect((await postMcp(`Bearer ${accessToken}`)).status).toBe(401);
  });
});
```

- [ ] **Step 3: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/worker-entry.test.ts`
Expected: FAIL. The metadata requests return 404, and `/mcp` returns 404 instead of 401.

- [ ] **Step 4: Implement `oauth/provider.ts`**

```ts
// backend/src/oauth/provider.ts
import type {
  OAuthProviderOptions, ResolveExternalTokenInput, ResolveExternalTokenResult,
} from '@cloudflare/workers-oauth-provider';
import { authenticateApiKey } from '../apikeys/service';
import type { Env } from '../env';
import type { EddyAuthProps } from '../mcp/context';

export const OAUTH_AUTHORIZE_PATH = '/oauth/authorize';
export const OAUTH_TOKEN_PATH = '/oauth/token';
export const OAUTH_REGISTER_PATH = '/oauth/register';

export function mcpResource(baseUrl: string): string {
  return `${baseUrl.replace(/\/+$/, '')}/mcp`;
}

/** Lets Claude Code send `Authorization: Bearer eddy_…`. Runs only when the token is not one this provider issued. */
export async function resolveApiKeyToken({ token, env }: ResolveExternalTokenInput<Env>): Promise<ResolveExternalTokenResult | null> {
  const auth = await authenticateApiKey(env.DB, token);
  if (!auth) return null;
  const props: EddyAuthProps = { userId: auth.userId, via: 'api_key' };
  return { props, audience: mcpResource(env.PUBLIC_BASE_URL) };
}

export function buildOAuthOptions(
  baseUrl: string,
  handlers: { api: NonNullable<OAuthProviderOptions<Env>['apiHandler']>; default: OAuthProviderOptions<Env>['defaultHandler'] },
): OAuthProviderOptions<Env> {
  return {
    apiRoute: '/mcp',
    apiHandler: handlers.api,
    defaultHandler: handlers.default,
    authorizeEndpoint: OAUTH_AUTHORIZE_PATH,
    tokenEndpoint: OAUTH_TOKEN_PATH,
    clientRegistrationEndpoint: OAUTH_REGISTER_PATH,
    resourceMetadata: { resource: mcpResource(baseUrl), resource_name: 'Eddy' },
    clientIdMetadataDocumentEnabled: true,
    accessTokenTTL: 3600,
    refreshTokenTTL: 90 * 24 * 3600,
    resolveExternalToken: resolveApiKeyToken,
  };
}
```

- [ ] **Step 5: Move the cron handler**

Open `backend/src/index.ts`. If `scheduled` is defined inline, move that function and the imports it uses, unchanged, into a new `backend/src/cron.ts` as:

```ts
// backend/src/cron.ts
export async function scheduled(controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
  // body moved verbatim from index.ts (M3 nightly recovery snapshot)
}
```

If `index.ts` already imports `scheduled` from another module (for example `./engine/snapshot`), create `backend/src/cron.ts` as a one-line re-export of that module instead:

```ts
export { scheduled } from './engine/snapshot';
```

(Use the module path that `index.ts` currently imports from.)

- [ ] **Step 6: Rewrite `index.ts`**

```ts
// backend/src/index.ts
import { OAuthProvider } from '@cloudflare/workers-oauth-provider';
import { buildApp } from './app';
import { scheduled } from './cron';
import type { Env } from './env';
import { mcpApiHandler } from './mcp/handler';
import { buildOAuthOptions } from './oauth/provider';

const app = buildApp();
const defaultHandler: ExportedHandler<Env> = {
  fetch: (request, env, ctx) => app.fetch(request, env, ctx),
};

/** One provider per public origin: the OAuth resource must equal the origin clients call (prod or wrangler dev). */
const providers = new Map<string, OAuthProvider<Env>>();

function providerFor(env: Env): OAuthProvider<Env> {
  const base = env.PUBLIC_BASE_URL.replace(/\/+$/, '');
  let provider = providers.get(base);
  if (!provider) {
    provider = new OAuthProvider<Env>(buildOAuthOptions(base, { api: mcpApiHandler, default: defaultHandler }));
    providers.set(base, provider);
  }
  return provider;
}

export default {
  fetch(request, env, ctx) {
    return providerFor(env).fetch(request, env, ctx);
  },
  scheduled,
} satisfies ExportedHandler<Env>;
```

- [ ] **Step 7: Record the deviations in the contracts**

Edit `docs/superpowers/plans/00-contracts.md`:

1. Replace the bullet that begins "**In M4,** `index.ts` becomes `new OAuthProvider(`" with:

   ```markdown
   - **In M4,** `index.ts` default-exports `{ fetch, scheduled }`. `fetch` delegates to an `OAuthProvider` built once per `env.PUBLIC_BASE_URL` by `oauth/provider.ts` `buildOAuthOptions`: `apiRoute: '/mcp'`, `apiHandler: mcpApiHandler` (the stateless `createMcpHandler` from `agents/mcp/server`, because Cloudflare deprecated `McpAgent`), and `defaultHandler` = the Hono app, which serves `/v1/*` and `/oauth/*`. `/mcp` accepts OAuth access tokens and `eddy_` API keys (through `resolveExternalToken`). OAuth endpoints: `/oauth/authorize` (ours), `/oauth/token` and `/oauth/register` (provider).
   ```

2. In the bindings table, replace the `MCP_OBJECT` row with:

   ```markdown
   | `PUBLIC_BASE_URL` | var | M4 | `"https://api.eddy.au"`; `http://localhost:8787` in `.dev.vars`. The OAuth resource origin |
   ```

   and add this line under the table:

   ```markdown
   **Compatibility flags (M4):** `nodejs_compat` (the Agents SDK uses `node:async_hooks`) and `global_fetch_strictly_public` (needed for OAuth Client ID Metadata Documents).
   ```

3. In §11 item 2 (Cloudflare), append: "`wrangler kv namespace create OAUTH_KV`, then put its id in `backend/wrangler.jsonc` (replacing `00000000000000000000000000000000` if Task 11 of M4 used it), and `wrangler secret put APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY` (the .p8 contents)."

4. Append a new section at the end of the file:

   ```markdown
   ## 12. M4 extension points (later milestones extend these; do not fork them)

   - **MCP tools:** add one file per tool group under `backend/src/mcp/tools/<group>.ts` that exports `register<Group>Tools(server: McpServer, ctx: ToolContext): void`, then append it to `MCP_REGISTRARS` in `backend/src/mcp/registry.ts`. Tools call services, wrap their bodies in `run(async () => …)` from `mcp/result.ts`, declare `inputSchema: z.object({...})` (zod 4 with `@modelcontextprotocol/server@2.0.0`), and read the user from `ctx.userId`. There is no `McpAgent`, no `this.props` and no MCP Durable Object.
   - **MCP tests:** `backend/test/mcp-harness.ts` provides `connectDirect(userId)`, `callJson(client, name, args)` and `callError(client, name, args)`.
   - **Plan rules:** append a `PlanRule` to `PLAN_RULES` in `backend/src/engine/validate-plan.ts` (M5: `straight_arm_spacing`, `skill_step_jump`; M6: `interference`). Rules receive a `PlanRuleContext` (`engine`, `exercises` with `straightArm`, `profile`, `plan`, `earlierPlans`, `eventsBefore`, `eventsWithPlan`, `trainedMuscles`, `muscleParams`, `timezone`).
   - **Projection event sources:** append `activityEvents` (M6) and `gtgEvents` (M8) to `PROJECTION_EVENT_SOURCES` in the same file.
   - **Server-side writes to synced tables:** use `writeSyncedRow(db, userId, table, fullRow)` from `backend/src/db/server-write.ts`.
   - **Actionable errors:** throw `ApiError` with a message that says how to fix the call. Unknown exercise ids go through `assertKnownExercises` / `requireExercise` in `backend/src/exercises/resolve.ts`.
   ```

- [ ] **Step 8: Run the tests to verify they pass**

Run: `pnpm --filter backend exec vitest run test/worker-entry.test.ts && pnpm --filter backend test`
Expected: PASS. The earlier tests still pass because `/v1/*` now flows through the provider's default handler.

- [ ] **Step 9: Commit**

```bash
git add backend/package.json pnpm-lock.yaml backend/wrangler.jsonc backend/src/env.ts backend/src/index.ts backend/src/cron.ts backend/src/oauth/provider.ts backend/test/worker-entry.test.ts docs/superpowers/plans/00-contracts.md
git commit -m "feat(backend): serve /mcp behind OAuthProvider with eddy_ API keys"
```

---

### Task 12: Tools `get_training_state`, `search_exercises`, `get_exercise_progress`

**Files:**
- Create: `backend/src/mcp/tools/training.ts`, `backend/src/mcp/tools/exercises.ts`
- Modify: `backend/src/mcp/registry.ts`
- Test: `backend/test/mcp-training-tools.test.ts`

**Interfaces:**
- Consumes: M3 `loadEngineInput`, `computeTrainingState`; M2 `getExerciseProgress`; Task 4 `searchExercises`, `loadCatalog`, `requireExercise`.
- Produces: `registerTrainingTools(server, ctx)`, `registerExerciseTools(server, ctx)`; tools `get_training_state()`, `search_exercises(q?, muscle?, equipment?, category?, limit?)`, `get_exercise_progress(exercise_id)`.

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/mcp-training-tools.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertWorkout, seedTestExercises, setUserSettings } from './m4-fixtures';

async function setup() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  await setUserSettings(u.userId, { timezone: 'UTC' });
  return { ...u, ex, client: await connectDirect(u.userId) };
}

describe('training and exercise tools', () => {
  it('lists the tools as read-only', async () => {
    const { client } = await setup();
    const { tools } = await client.listTools();
    for (const name of ['get_training_state', 'search_exercises', 'get_exercise_progress']) {
      const tool = tools.find((t) => t.name === name);
      expect(tool, name).toBeDefined();
      expect(tool?.annotations?.readOnlyHint).toBe(true);
    }
  });

  it('get_training_state returns engine output that reflects logged sets', async () => {
    const { client, userId, ex } = await setup();
    await insertWorkout(userId, { startedAt: new Date(Date.now() - 2 * 3_600_000).toISOString(), exerciseId: ex.bench, sets: [{ reps: 8, rir: 0 }, { reps: 8, rir: 0 }, { reps: 8, rir: 0 }] });
    const state = await callJson<{ as_of: string; muscles: { id: string; recovery_pct: number; weekly_hard_sets: number }[] }>(client, 'get_training_state');
    expect(typeof state.as_of).toBe('string');
    const chest = state.muscles.find((m) => m.id === 'chest');
    expect(chest?.recovery_pct).toBeLessThan(100);
    expect(chest?.weekly_hard_sets).toBeGreaterThanOrEqual(3);
  });

  it('search_exercises filters and explains bad filters', async () => {
    const { client, ex } = await setup();
    const byText = await callJson<{ results: { exercise_id: string }[] }>(client, 'search_exercises', { q: 'test cable fly' });
    expect(byText.results.map((r) => r.exercise_id)).toContain(ex.fly);
    const byMuscle = await callJson<{ results: { exercise_id: string }[] }>(client, 'search_exercises', { muscle: 'quads', q: 'test barbell squat' });
    expect(byMuscle.results.map((r) => r.exercise_id)).toEqual([ex.squat]);
    expect(await callError(client, 'search_exercises', { muscle: 'pecs' })).toMatch(/unknown muscle 'pecs'; valid muscles: .*chest/);
  });

  it('get_exercise_progress returns progress, or suggestions for a typo', async () => {
    const { client, userId, ex } = await setup();
    await insertWorkout(userId, { startedAt: '2026-09-28T06:00:00.000Z', exerciseId: ex.bench, sets: [{ reps: 5, rir: 2, weightKg: 100 }] });
    const progress = await callJson<{ exercise_id: string; name: string; e1rm: unknown[] }>(client, 'get_exercise_progress', { exercise_id: ex.bench });
    expect(progress.exercise_id).toBe(ex.bench);
    expect(Array.isArray(progress.e1rm)).toBe(true);
    expect(await callError(client, 'get_exercise_progress', { exercise_id: `${ex.bench}x` })).toMatch(/not found; did you mean/);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/mcp-training-tools.test.ts`
Expected: FAIL. `listTools` fails ("Method not found", because no tools are registered) and `callTool` errors with "Tool get_training_state not found".

- [ ] **Step 3: Implement the tool groups**

```ts
// backend/src/mcp/tools/training.ts
import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { computeTrainingState } from '../../engine';
import { loadEngineInput } from '../../engine/load';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerTrainingTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_training_state',
    {
      title: 'Get training state',
      description:
        "Call this first. Returns Eddy's training-engine output as of now: per muscle recovery_pct (0-100), ready_at (when it reaches 90%), weekly_hard_sets against target_min and target_max; per exercise last_performed_at, e1rm_trend, next_target (double progression) and deload_flag; skill progress; runs in the last 7 days; protein; grease-the-groove sets today; and equipment_profile_today. Use these numbers as given.",
      inputSchema: z.object({}),
      annotations: { readOnlyHint: true },
    },
    async () => run(async () => computeTrainingState(await loadEngineInput(ctx.db, ctx.userId, ctx.now()))),
  );
}
```

```ts
// backend/src/mcp/tools/exercises.ts
import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { loadCatalog } from '../../exercises/catalog';
import { getExerciseProgress } from '../../exercises/progress';
import { requireExercise } from '../../exercises/resolve';
import { searchExercises } from '../../exercises/search';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerExerciseTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'search_exercises',
    {
      title: 'Search exercises',
      description:
        'Finds exercise ids. All filters are optional and combine with AND. q matches words in the id, name or aliases. muscle is a canonical muscle id: chest, front_delts, side_delts, rear_delts, serratus, lats, upper_back, traps, lower_back, neck, biceps, triceps, forearms, abs, obliques, hip_flexors, glutes, quads, hamstrings, adductors, abductors, calves. equipment is an equipment name such as barbell, dumbbell, cable, machine, kettlebells, bands or "body only". category is strength, calisthenics, stretch, mobility or cardio. Returns up to limit results (default 20, max 50) with primary and secondary muscles, and a note with the closest names when nothing matches.',
      inputSchema: z.object({
        q: z.string().optional(),
        muscle: z.string().optional(),
        equipment: z.string().optional(),
        category: z.string().optional(),
        limit: z.number().int().min(1).max(50).optional(),
      }),
      annotations: { readOnlyHint: true },
    },
    async (args) => run(() => searchExercises(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'get_exercise_progress',
    {
      title: 'Get exercise progress',
      description:
        "One exercise's progress: e1RM series (Epley, sets of 10 reps or fewer), best sets, personal records and weekly volume in kg. Use it to choose loads and check whether a lift is progressing.",
      inputSchema: z.object({ exercise_id: z.string().min(1).describe('Exercise id from search_exercises or get_workout_history') }),
      annotations: { readOnlyHint: true },
    },
    async ({ exercise_id }) =>
      run(async () => {
        const exercise = requireExercise(exercise_id, await loadCatalog(ctx.db, ctx.userId));
        return { exercise_id: exercise.id, name: exercise.name, ...(await getExerciseProgress(ctx.db, ctx.userId, exercise.id)) };
      }),
  );
}
```

- [ ] **Step 4: Register them**

```ts
// backend/src/mcp/registry.ts
import type { McpRegistrar } from './context';
import { registerExerciseTools } from './tools/exercises';
import { registerTrainingTools } from './tools/training';

/**
 * Every tool, resource and prompt group on the Eddy MCP server.
 * Later milestones add a file under mcp/tools/ and append its registrar here.
 */
export const MCP_REGISTRARS: McpRegistrar[] = [registerTrainingTools, registerExerciseTools];
```

- [ ] **Step 5: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/mcp-training-tools.test.ts`
Expected: PASS (4 tests).

- [ ] **Step 6: Commit**

```bash
git add backend/src/mcp/tools/training.ts backend/src/mcp/tools/exercises.ts backend/src/mcp/registry.ts backend/test/mcp-training-tools.test.ts
git commit -m "feat(mcp): add training state and exercise tools"
```

---

### Task 13: Workout history service and `get_workout_history`

**Files:**
- Create: `backend/src/workouts/history.ts`, `backend/src/mcp/tools/history.ts`
- Modify: `backend/src/mcp/registry.ts`
- Test: `backend/test/history.test.ts`

**Interfaces:**
- Consumes: `loadPlanSettings`, `loadCatalog`, `requireExercise`, `zonedDateTimeToEpoch`, `addDays`, `daysBetween`.
- Produces:
  - `MAX_HISTORY_DAYS = 92`
  - `getWorkoutHistory(db, userId, q: { from: string; to: string; exerciseId?: string }): Promise<{ from; to; timezone; workouts: HistoryWorkout[] }>`
  - `HistoryWorkout = { id, name, started_at, ended_at, source, routine_id, planned_workout_id, equipment_profile_id, notes, exercises: { exercise_id, name, superset, notes, sets: HistorySet[] }[] }`
  - `HistorySet = { type, side, weight_kg, added_kg, assist_kg, reps, hold_s, duration_s, distance_m, rir, rir_estimated, completed_at }`
  - tool `get_workout_history(from, to, exercise_id?)`

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/history.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { getWorkoutHistory } from '../src/workouts/history';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertWorkout, seedTestExercises, setUserSettings } from './m4-fixtures';

describe('getWorkoutHistory', () => {
  it("assigns a late-night session to the user's local date", async () => {
    const { userId } = await createTestUser(env);
    const ex = await seedTestExercises(userId);
    await setUserSettings(userId, { timezone: 'Australia/Sydney' });
    // 23:30 on 30 Sep in Sydney (AEST, UTC+10)
    await insertWorkout(userId, { startedAt: '2026-09-30T13:30:00.000Z', exerciseId: ex.bench, sets: [{ reps: 8, rir: 2 }] });
    expect((await getWorkoutHistory(env.DB, userId, { from: '2026-09-30', to: '2026-09-30' })).workouts).toHaveLength(1);
    expect((await getWorkoutHistory(env.DB, userId, { from: '2026-10-01', to: '2026-10-01' })).workouts).toHaveLength(0);
  });

  it('nests exercises and sets with names', async () => {
    const { userId } = await createTestUser(env);
    const ex = await seedTestExercises(userId);
    await setUserSettings(userId, { timezone: 'UTC' });
    await insertWorkout(userId, { startedAt: '2026-09-29T06:00:00.000Z', exerciseId: ex.bench, sets: [{ reps: 8, rir: 2, weightKg: 80 }, { reps: 7, rir: 1, weightKg: 80 }] });
    const { workouts, timezone } = await getWorkoutHistory(env.DB, userId, { from: '2026-09-29', to: '2026-09-29' });
    expect(timezone).toBe('UTC');
    expect(workouts[0].exercises[0]).toMatchObject({ exercise_id: ex.bench, name: expect.stringContaining('Test Barbell Bench Press') });
    expect(workouts[0].exercises[0].sets.map((s) => [s.reps, s.weight_kg, s.rir])).toEqual([[8, 80, 2], [7, 80, 1]]);
    expect(workouts[0].exercises[0].sets[0].rir_estimated).toBe(false);
  });
});

describe('get_workout_history tool', () => {
  it('filters by exercise and rejects bad ranges', async () => {
    const { userId } = await createTestUser(env);
    const ex = await seedTestExercises(userId);
    await setUserSettings(userId, { timezone: 'UTC' });
    await insertWorkout(userId, { startedAt: '2026-09-28T06:00:00.000Z', exerciseId: ex.bench, sets: [{ reps: 8, rir: 2 }] });
    await insertWorkout(userId, { startedAt: '2026-09-29T06:00:00.000Z', exerciseId: ex.squat, sets: [{ reps: 5, rir: 2 }] });
    const client = await connectDirect(userId);
    const all = await callJson<{ workouts: unknown[] }>(client, 'get_workout_history', { from: '2026-09-27', to: '2026-09-30' });
    expect(all.workouts).toHaveLength(2);
    const squat = await callJson<{ workouts: { exercises: { exercise_id: string }[] }[] }>(client, 'get_workout_history', { from: '2026-09-27', to: '2026-09-30', exercise_id: ex.squat });
    expect(squat.workouts).toHaveLength(1);
    expect(squat.workouts[0].exercises.map((e) => e.exercise_id)).toEqual([ex.squat]);
    expect(await callError(client, 'get_workout_history', { from: '2026-09-30', to: '2026-09-01' })).toMatch(/is before/);
    expect(await callError(client, 'get_workout_history', { from: '2026-01-01', to: '2026-09-30' })).toMatch(/at most 92 days/);
    expect(await callError(client, 'get_workout_history', { from: '2026-09-31', to: '2026-10-01' })).toMatch(/YYYY-MM-DD/);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/history.test.ts`
Expected: FAIL with "Failed to resolve import ../src/workouts/history".

- [ ] **Step 3: Implement the service**

```ts
// backend/src/workouts/history.ts
import { loadCatalog } from '../exercises/catalog';
import { requireExercise } from '../exercises/resolve';
import { ApiError } from '../lib/errors';
import { addDays, daysBetween, zonedDateTimeToEpoch } from '../lib/zoned';
import { loadPlanSettings } from '../plans/settings';

export const MAX_HISTORY_DAYS = 92;

export interface HistorySet {
  type: string; side: string | null; weight_kg: number | null; added_kg: number | null; assist_kg: number | null;
  reps: number | null; hold_s: number | null; duration_s: number | null; distance_m: number | null;
  rir: number | null; rir_estimated: boolean; completed_at: string | null;
}
export interface HistoryExercise { exercise_id: string; name: string; superset: string | null; notes: string | null; sets: HistorySet[] }
export interface HistoryWorkout {
  id: string; name: string; started_at: string; ended_at: string | null; source: string; routine_id: string | null;
  planned_workout_id: string | null; equipment_profile_id: string | null; notes: string | null; exercises: HistoryExercise[];
}

type SetRow = Omit<HistorySet, 'rir_estimated'> & { workout_exercise_id: string; rir_estimated: number };
type WexRow = { id: string; workout_id: string; exercise_id: string; superset: string | null; notes: string | null };

export async function getWorkoutHistory(
  db: D1Database, userId: string, q: { from: string; to: string; exerciseId?: string },
): Promise<{ from: string; to: string; timezone: string; workouts: HistoryWorkout[] }> {
  const span = daysBetween(q.from, q.to);
  if (span < 0) throw new ApiError(400, 'bad_request', `'to' (${q.to}) is before 'from' (${q.from})`);
  if (span >= MAX_HISTORY_DAYS) throw new ApiError(400, 'bad_request', `date range too large: at most ${MAX_HISTORY_DAYS} days; split the request`);
  const catalog = await loadCatalog(db, userId);
  if (q.exerciseId) requireExercise(q.exerciseId, catalog);
  const { timezone } = await loadPlanSettings(db, userId);
  const start = new Date(zonedDateTimeToEpoch(q.from, '00:00', timezone)).toISOString();
  const end = new Date(zonedDateTimeToEpoch(addDays(q.to, 1), '00:00', timezone)).toISOString();

  const workouts = (
    await db.prepare(`SELECT id, name, started_at, ended_at, source, routine_id, planned_workout_id, equipment_profile_id, notes
                      FROM workouts WHERE user_id = ? AND deleted_at IS NULL AND started_at >= ? AND started_at < ? ORDER BY started_at`)
      .bind(userId, start, end).all<Omit<HistoryWorkout, 'exercises'>>()
  ).results;
  const wexes = (
    await db.prepare(`SELECT we.id, we.workout_id, we.exercise_id, we.superset, we.notes FROM workout_exercises we
                      JOIN workouts w ON w.id = we.workout_id
                      WHERE w.user_id = ? AND w.deleted_at IS NULL AND we.deleted_at IS NULL AND w.started_at >= ? AND w.started_at < ?
                      ORDER BY we.sort`)
      .bind(userId, start, end).all<WexRow>()
  ).results;
  const sets = (
    await db.prepare(`SELECT s.workout_exercise_id, s.type, s.side, s.weight_kg, s.added_kg, s.assist_kg, s.reps, s.hold_s, s.duration_s,
                             s.distance_m, s.rir, s.rir_estimated, s.completed_at
                      FROM sets s JOIN workout_exercises we ON we.id = s.workout_exercise_id JOIN workouts w ON w.id = we.workout_id
                      WHERE w.user_id = ? AND w.deleted_at IS NULL AND we.deleted_at IS NULL AND s.deleted_at IS NULL
                        AND w.started_at >= ? AND w.started_at < ? ORDER BY s.sort`)
      .bind(userId, start, end).all<SetRow>()
  ).results;

  const setsByWex = new Map<string, HistorySet[]>();
  for (const { workout_exercise_id, rir_estimated, ...s } of sets) {
    const list = setsByWex.get(workout_exercise_id) ?? [];
    list.push({ ...s, rir_estimated: Boolean(rir_estimated) });
    setsByWex.set(workout_exercise_id, list);
  }
  const exByWorkout = new Map<string, HistoryExercise[]>();
  for (const we of wexes) {
    if (q.exerciseId && we.exercise_id !== q.exerciseId) continue;
    const list = exByWorkout.get(we.workout_id) ?? [];
    list.push({
      exercise_id: we.exercise_id, name: catalog.get(we.exercise_id)?.name ?? we.exercise_id,
      superset: we.superset, notes: we.notes, sets: setsByWex.get(we.id) ?? [],
    });
    exByWorkout.set(we.workout_id, list);
  }
  const out = workouts
    .map((w) => ({ ...w, exercises: exByWorkout.get(w.id) ?? [] }))
    .filter((w) => !q.exerciseId || w.exercises.length > 0);
  return { from: q.from, to: q.to, timezone, workouts: out };
}
```

- [ ] **Step 4: Implement the tool and register it**

```ts
// backend/src/mcp/tools/history.ts
import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { LocalDate } from '../../shared/plans';
import { getWorkoutHistory } from '../../workouts/history';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerHistoryTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_workout_history',
    {
      title: 'Get workout history',
      description:
        "Logged workouts whose start falls between from and to inclusive (the user's local dates, at most 92 days). Each workout lists its exercises (id and name) and sets (type, side, weight_kg, added_kg, assist_kg, reps, hold_s, duration_s, distance_m, rir, rir_estimated). Pass exercise_id to keep only that exercise. Use about 14 days of history to see recent exercise choices and loads.",
      inputSchema: z.object({
        from: LocalDate,
        to: LocalDate,
        exercise_id: z.string().min(1).optional().describe('Only include this exercise'),
      }),
      annotations: { readOnlyHint: true },
    },
    async ({ from, to, exercise_id }) => run(() => getWorkoutHistory(ctx.db, ctx.userId, { from, to, exerciseId: exercise_id })),
  );
}
```

In `backend/src/mcp/registry.ts`, add `import { registerHistoryTools } from './tools/history';` and append `registerHistoryTools` to `MCP_REGISTRARS`.

- [ ] **Step 5: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/history.test.ts`
Expected: PASS (3 tests).

- [ ] **Step 6: Commit**

```bash
git add backend/src/workouts/history.ts backend/src/mcp/tools/history.ts backend/src/mcp/registry.ts backend/test/history.test.ts
git commit -m "feat(mcp): add get_workout_history"
```

---

### Task 14: Equipment profile and preference tools

**Files:**
- Create: `backend/src/settings/preferences.ts`, `backend/src/mcp/tools/profiles.ts`, `backend/src/mcp/tools/preferences.ts`
- Modify: `backend/src/mcp/registry.ts`
- Test: `backend/test/mcp-profile-tools.test.ts`

**Interfaces:**
- Consumes: `listEquipmentProfiles` (Task 8), `readSyncedRow`, `writeSyncedRow`, `isHhMm`.
- Produces:
  - zod `SetPreferencesInput { goals?: string[]; days_per_week?: 1..7; session_minutes?: 10..240; notes?: string; preferred_training_time?: 'HH:MM' }`
  - `setTrainingPreferences(db, userId, input): Promise<{ preferences: Record<string, unknown>; preferred_training_time: string }>`
  - tools `list_equipment_profiles()`, `set_training_preferences(...)`

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/mcp-profile-tools.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertEquipmentProfile, setUserSettings } from './m4-fixtures';

describe('list_equipment_profiles', () => {
  it("returns the user's profiles with equipment", async () => {
    const { userId } = await createTestUser(env);
    const gym = await insertEquipmentProfile(userId, { name: 'Gym', equipment: ['barbell', 'cable'], defaultWeekdays: [1, 3, 5] });
    const client = await connectDirect(userId);
    const r = await callJson<{ equipment_profiles: { id: string; name: string; equipment: string[]; default_weekdays: number[] }[] }>(client, 'list_equipment_profiles');
    expect(r.equipment_profiles).toEqual([{ id: gym, name: 'Gym', equipment: ['barbell', 'cable'], default_weekdays: [1, 3, 5] }]);
  });
});

describe('set_training_preferences', () => {
  it('merges preferences, sets the training time and syncs the row', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { goals: ['planche'], notes: 'old' } });
    const before = await env.DB.prepare('SELECT server_seq FROM user_settings WHERE id = ?').bind(userId).first<{ server_seq: number }>();
    const client = await connectDirect(userId);
    const r = await callJson<{ preferences: Record<string, unknown>; preferred_training_time: string }>(client, 'set_training_preferences', {
      days_per_week: 4, notes: 'Mornings only', preferred_training_time: '06:15',
    });
    expect(r.preferences).toEqual({ goals: ['planche'], notes: 'Mornings only', days_per_week: 4 });
    expect(r.preferred_training_time).toBe('06:15');
    const after = await env.DB.prepare('SELECT server_seq, preferred_training_time FROM user_settings WHERE id = ?').bind(userId).first<{ server_seq: number; preferred_training_time: string }>();
    expect(after?.preferred_training_time).toBe('06:15');
    expect(after!.server_seq).toBeGreaterThan(before!.server_seq);
  });

  it('explains empty calls, bad times and missing settings', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId);
    const client = await connectDirect(userId);
    expect(await callError(client, 'set_training_preferences', {})).toMatch(/pass at least one of/);
    expect(await callError(client, 'set_training_preferences', { preferred_training_time: '7am' })).toMatch(/HH:MM/);
    await env.DB.prepare('DELETE FROM user_settings WHERE id = ?').bind(userId).run();
    expect(await callError(client, 'set_training_preferences', { notes: 'x' })).toMatch(/open the Eddy app once/);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/mcp-profile-tools.test.ts`
Expected: FAIL with "Tool list_equipment_profiles not found".

- [ ] **Step 3: Implement the preferences service**

```ts
// backend/src/settings/preferences.ts
import { z } from 'zod';
import { readSyncedRow, writeSyncedRow } from '../db/server-write';
import { ApiError } from '../lib/errors';
import { isHhMm } from '../lib/zoned';

export const SetPreferencesInput = z.object({
  goals: z.array(z.string().trim().min(1).max(200)).max(20).optional().describe('Replaces the goal list, e.g. ["front lever", "bench 100 kg"]'),
  days_per_week: z.number().int().min(1).max(7).optional(),
  session_minutes: z.number().int().min(10).max(240).optional(),
  notes: z.string().max(4000).optional().describe('Free text for future planning (injuries, schedule, likes)'),
  preferred_training_time: z.string().refine(isHhMm, { message: 'must be a 24-hour time in HH:MM form, e.g. 06:30' }).optional(),
});
export type SetPreferencesInput = z.infer<typeof SetPreferencesInput>;

export async function setTrainingPreferences(db: D1Database, userId: string, input: SetPreferencesInput) {
  const { preferred_training_time, ...prefs } = input;
  const changes = Object.fromEntries(Object.entries(prefs).filter(([, v]) => v !== undefined));
  if (Object.keys(changes).length === 0 && preferred_training_time === undefined) {
    throw new ApiError(400, 'bad_request', 'pass at least one of goals, days_per_week, session_minutes, notes, preferred_training_time');
  }
  const row = await readSyncedRow(db, userId, 'user_settings', userId);
  if (!row || row.deleted_at) {
    throw new ApiError(404, 'not_found', 'user settings not found; open the Eddy app once so it syncs your settings, then retry');
  }
  const current = row.preferences && typeof row.preferences === 'object' && !Array.isArray(row.preferences) ? (row.preferences as Record<string, unknown>) : {};
  const preferences = { ...current, ...changes };
  const saved = await writeSyncedRow(db, userId, 'user_settings', {
    ...row, preferences, preferred_training_time: preferred_training_time ?? row.preferred_training_time,
  });
  return { preferences: saved.preferences as Record<string, unknown>, preferred_training_time: saved.preferred_training_time as string };
}
```

- [ ] **Step 4: Implement the tools and register them**

```ts
// backend/src/mcp/tools/profiles.ts
import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { listEquipmentProfiles } from '../../profiles/service';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerProfileTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'list_equipment_profiles',
    {
      title: 'List equipment profiles',
      description:
        'The places the user trains (for example Gym, Home, Nothing), each with its equipment list and default_weekdays (ISO weekdays, 1 = Monday). Pass a profile id or name as equipment_profile when you create a plan. Eddy then warns about exercises that need equipment the profile lacks.',
      inputSchema: z.object({}),
      annotations: { readOnlyHint: true },
    },
    async () => run(async () => ({ equipment_profiles: await listEquipmentProfiles(ctx.db, ctx.userId) })),
  );
}
```

```ts
// backend/src/mcp/tools/preferences.ts
import type { McpServer } from '@modelcontextprotocol/server';
import { setTrainingPreferences, SetPreferencesInput } from '../../settings/preferences';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerPreferenceTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'set_training_preferences',
    {
      title: 'Set training preferences',
      description:
        "Saves what the user tells you about how they want to train, so future plans respect it: goals, days_per_week, session_minutes, free-text notes and preferred_training_time (HH:MM local time, used to project recovery). Only the fields you pass change; the other fields are kept. get_training_state and the morning plan read these preferences.",
      inputSchema: SetPreferencesInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => setTrainingPreferences(ctx.db, ctx.userId, args)),
  );
}
```

In `backend/src/mcp/registry.ts`, import both and append `registerProfileTools, registerPreferenceTools` to `MCP_REGISTRARS`.

- [ ] **Step 5: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/mcp-profile-tools.test.ts`
Expected: PASS (3 tests). The `7am` case fails in the SDK's input validation, which returns `isError` with the zod message "must be a 24-hour time in HH:MM form".

- [ ] **Step 6: Commit**

```bash
git add backend/src/settings/preferences.ts backend/src/mcp/tools/profiles.ts backend/src/mcp/tools/preferences.ts backend/src/mcp/registry.ts backend/test/mcp-profile-tools.test.ts
git commit -m "feat(mcp): add equipment profile and training preference tools"
```

---

### Task 15: Routine service and tools

**Files:**
- Create: `backend/src/routines/service.ts`, `backend/src/mcp/tools/routines.ts`
- Modify: `backend/src/mcp/registry.ts`
- Test: `backend/test/mcp-routine-tools.test.ts`

**Interfaces:**
- Consumes: `writeSyncedRow`, `readSyncedRow`, `decodeRow`, `assertKnownExercises`, `docExerciseIds`, `loadCatalog`, `TEMPLATE_DOC_HELP`.
- Produces:
  - `RoutineDto { id; folder_id; name; notes; doc; sort; updated_at }`, `RoutineFolderDto { id; name; sort }`
  - zod `CreateRoutineInput { name; folder_id?; notes?; doc }`, `UpdateRoutineInput { id; name?; folder_id?: string|null; notes?: string|null; doc? }`
  - `listRoutines(db, userId)`, `createRoutine(db, userId, input)`, `updateRoutine(db, userId, input)`
  - tools `list_routines()`, `create_routine(...)`, `update_routine(...)`

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/mcp-routine-tools.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { planDoc, seedTestExercises } from './m4-fixtures';

async function setup() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  const folderId = crypto.randomUUID();
  const now = new Date().toISOString();
  await env.DB.prepare(`INSERT INTO routine_folders (id, name, sort, user_id, created_at, updated_at, deleted_at, server_seq) VALUES (?, 'Strength', 0, ?, ?, ?, NULL, 1)`)
    .bind(folderId, u.userId, now, now).run();
  return { ...u, ex, folderId, client: await connectDirect(u.userId) };
}

type Routine = { id: string; name: string; folder_id: string | null; notes: string | null; doc: { blocks: { items: { exercise_id: string }[] }[] }; sort: number };

describe('routine tools', () => {
  it('creates, lists and updates a routine', async () => {
    const { client, ex, folderId, userId } = await setup();
    const created = await callJson<Routine>(client, 'create_routine', { name: 'Upper A', folder_id: folderId, doc: planDoc(ex.bench, 3) });
    expect(created).toMatchObject({ name: 'Upper A', folder_id: folderId, sort: 0 });

    const list = await callJson<{ folders: { id: string; name: string }[]; routines: Routine[] }>(client, 'list_routines');
    expect(list.folders).toEqual([{ id: folderId, name: 'Strength', sort: 0 }]);
    expect(list.routines.map((r) => r.id)).toEqual([created.id]);

    const updated = await callJson<Routine>(client, 'update_routine', { id: created.id, name: 'Upper A (v2)', notes: 'Pause reps', doc: planDoc(ex.pushup, 4) });
    expect(updated).toMatchObject({ name: 'Upper A (v2)', notes: 'Pause reps', folder_id: folderId });
    expect(updated.doc.blocks[0].items[0].exercise_id).toBe(ex.pushup);

    const row = await env.DB.prepare('SELECT user_id, server_seq FROM routines WHERE id = ?').bind(created.id).first<{ user_id: string; server_seq: number }>();
    expect(row?.user_id).toBe(userId);
    expect(row?.server_seq).toBeGreaterThan(0);
  });

  it('explains unknown exercises, folders and routines', async () => {
    const { client, ex } = await setup();
    expect(await callError(client, 'create_routine', { name: 'X', doc: planDoc('bench-pres', 3) })).toMatch(/exercise 'bench-pres' not found; did you mean/);
    expect(await callError(client, 'create_routine', { name: 'X', folder_id: 'nope', doc: planDoc(ex.bench, 3) })).toMatch(/routine folder 'nope' not found; list_routines shows folder ids/);
    expect(await callError(client, 'update_routine', { id: 'nope', name: 'Y' })).toMatch(/routine 'nope' not found; call list_routines/);
  });

  it('rejects a doc without sets through schema validation', async () => {
    const { client, ex } = await setup();
    const bad = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: ex.bench, sets: [] }] }] };
    expect(await callError(client, 'create_routine', { name: 'X', doc: bad })).toMatch(/Input validation error/);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/mcp-routine-tools.test.ts`
Expected: FAIL with "Tool create_routine not found".

- [ ] **Step 3: Implement the service**

```ts
// backend/src/routines/service.ts
import { z } from 'zod';
import { decodeRow, readSyncedRow, writeSyncedRow, type WireRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { loadCatalog } from '../exercises/catalog';
import { assertKnownExercises, docExerciseIds } from '../exercises/resolve';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { TemplateDoc } from '../shared/template-doc';

export interface RoutineFolderDto { id: string; name: string; sort: number }
export interface RoutineDto { id: string; folder_id: string | null; name: string; notes: string | null; doc: TemplateDoc; sort: number; updated_at: string }

export const CreateRoutineInput = z.object({
  name: z.string().trim().min(1).max(120),
  folder_id: z.string().min(1).optional().describe('Folder id from list_routines; omit for no folder'),
  notes: z.string().max(4000).optional(),
  doc: TemplateDoc,
});
export type CreateRoutineInput = z.infer<typeof CreateRoutineInput>;

export const UpdateRoutineInput = z.object({
  id: z.string().min(1).describe('Routine id from list_routines'),
  name: z.string().trim().min(1).max(120).optional(),
  folder_id: z.string().min(1).nullable().optional().describe('Folder id; null removes the routine from its folder'),
  notes: z.string().max(4000).nullable().optional(),
  doc: TemplateDoc.optional(),
});
export type UpdateRoutineInput = z.infer<typeof UpdateRoutineInput>;

function toDto(row: WireRow): RoutineDto {
  return {
    id: row.id as string, folder_id: (row.folder_id as string | null) ?? null, name: row.name as string,
    notes: (row.notes as string | null) ?? null, doc: row.doc as TemplateDoc, sort: Number(row.sort ?? 0), updated_at: row.updated_at as string,
  };
}

export async function listRoutines(db: D1Database, userId: string): Promise<{ folders: RoutineFolderDto[]; routines: RoutineDto[] }> {
  const folders = (await db.prepare('SELECT id, name, sort FROM routine_folders WHERE user_id = ? AND deleted_at IS NULL ORDER BY sort, name')
    .bind(userId).all<RoutineFolderDto>()).results;
  const { results } = await db.prepare('SELECT * FROM routines WHERE user_id = ? AND deleted_at IS NULL ORDER BY sort, name')
    .bind(userId).all<Record<string, unknown>>();
  return { folders, routines: results.map((r) => toDto(decodeRow(SYNC_TABLES.routines, r))) };
}

async function assertFolder(db: D1Database, userId: string, folderId: string): Promise<void> {
  const row = await db.prepare('SELECT id FROM routine_folders WHERE id = ? AND user_id = ? AND deleted_at IS NULL').bind(folderId, userId).first();
  if (!row) throw new ApiError(404, 'not_found', `routine folder '${folderId}' not found; list_routines shows folder ids, or omit folder_id`);
}

async function assertDocExercises(db: D1Database, userId: string, doc: TemplateDoc): Promise<void> {
  assertKnownExercises(docExerciseIds(doc), await loadCatalog(db, userId));
}

export async function createRoutine(db: D1Database, userId: string, input: CreateRoutineInput): Promise<RoutineDto> {
  await assertDocExercises(db, userId, input.doc);
  if (input.folder_id) await assertFolder(db, userId, input.folder_id);
  const next = await db.prepare('SELECT COALESCE(MAX(sort), -1) + 1 AS sort FROM routines WHERE user_id = ? AND deleted_at IS NULL')
    .bind(userId).first<{ sort: number }>();
  const row = await writeSyncedRow(db, userId, 'routines', {
    id: uuidv7(), folder_id: input.folder_id ?? null, name: input.name, notes: input.notes ?? null, doc: input.doc, sort: next?.sort ?? 0,
  });
  return toDto(row);
}

export async function updateRoutine(db: D1Database, userId: string, input: UpdateRoutineInput): Promise<RoutineDto> {
  const current = await readSyncedRow(db, userId, 'routines', input.id);
  if (!current || current.deleted_at) throw new ApiError(404, 'not_found', `routine '${input.id}' not found; call list_routines to see routine ids`);
  if (input.doc) await assertDocExercises(db, userId, input.doc);
  if (input.folder_id) await assertFolder(db, userId, input.folder_id);
  const row = await writeSyncedRow(db, userId, 'routines', {
    ...current,
    name: input.name ?? current.name,
    folder_id: input.folder_id === undefined ? current.folder_id : input.folder_id,
    notes: input.notes === undefined ? current.notes : input.notes,
    doc: input.doc ?? current.doc,
  });
  return toDto(row);
}
```

- [ ] **Step 4: Implement the tools and register them**

```ts
// backend/src/mcp/tools/routines.ts
import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { CreateRoutineInput, createRoutine, listRoutines, UpdateRoutineInput, updateRoutine } from '../../routines/service';
import type { ToolContext } from '../context';
import { TEMPLATE_DOC_HELP } from '../doc-help';
import { run } from '../result';

export function registerRoutineTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'list_routines',
    {
      title: 'List routines',
      description: "The user's saved routines (reusable workout templates) with their folders and TemplateDocs. Reuse or adapt them when planning.",
      inputSchema: z.object({}),
      annotations: { readOnlyHint: true },
    },
    async () => run(() => listRoutines(ctx.db, ctx.userId)),
  );

  server.registerTool(
    'create_routine',
    {
      title: 'Create routine',
      description: `Saves a reusable routine that the user can start from the Train tab. Use it for programs the user will repeat. For a one-day plan, use create_planned_workout.\n\n${TEMPLATE_DOC_HELP}`,
      inputSchema: CreateRoutineInput,
    },
    async (args) => run(() => createRoutine(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'update_routine',
    {
      title: 'Update routine',
      description: `Changes a routine. Only the fields you pass change. A new doc replaces the old one completely.\n\n${TEMPLATE_DOC_HELP}`,
      inputSchema: UpdateRoutineInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updateRoutine(ctx.db, ctx.userId, args)),
  );
}
```

In `backend/src/mcp/registry.ts`, import it and append `registerRoutineTools` to `MCP_REGISTRARS`.

- [ ] **Step 5: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/mcp-routine-tools.test.ts`
Expected: PASS (3 tests).

- [ ] **Step 6: Commit**

```bash
git add backend/src/routines/service.ts backend/src/mcp/tools/routines.ts backend/src/mcp/registry.ts backend/test/mcp-routine-tools.test.ts
git commit -m "feat(mcp): add routine tools"
```

---

### Task 16: Planned workout tools

**Files:**
- Create: `backend/src/mcp/tools/plans.ts`
- Modify: `backend/src/mcp/registry.ts`
- Test: `backend/test/mcp-plan-tools.test.ts`

**Interfaces:**
- Consumes: Task 9 service, `LocalDate`, `TEMPLATE_DOC_HELP`.
- Produces: `registerPlanTools(server, ctx)`; tools `get_planned_workouts(from, to)`, `create_planned_workout(date, name, doc, rationale, equipment_profile?, variant_group?)`, `update_planned_workout(id, …)`, `delete_planned_workout(id)`.

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/mcp-plan-tools.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertEquipmentProfile, insertWorkout, planDoc, seedTestExercises, setUserSettings } from './m4-fixtures';

type Plan = { id: string; status: string; created_by: string; rationale: string; variant_group: string | null; engine_warnings: { code: string }[] };
type Created = { planned_workout: Plan; warnings: { code: string; muscle_id?: string; exercise_id?: string }[]; other_plans_on_date: { id: string }[] };

function isoDate(offsetDays: number): string {
  return new Date(Date.now() + offsetDays * 86_400_000).toISOString().slice(0, 10);
}

async function setup() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  await setUserSettings(u.userId, { timezone: 'UTC', preferredTrainingTime: '07:00' });
  await insertEquipmentProfile(u.userId, { name: 'Home', equipment: ['dumbbell'] });
  await insertEquipmentProfile(u.userId, { name: 'Gym', equipment: ['barbell', 'cable'] });
  return { ...u, ex, client: await connectDirect(u.userId) };
}

describe('planned workout tools', () => {
  it('creates variants for two profiles and returns engine warnings', async () => {
    const { client, ex } = await setup();
    const date = isoDate(2);
    const atGym = await callJson<Created>(client, 'create_planned_workout', {
      date, name: 'Push (gym)', doc: planDoc(ex.bench, 3), rationale: 'Chest is recovered.', equipment_profile: 'Gym', variant_group: date,
    });
    expect(atGym.planned_workout).toMatchObject({ status: 'planned', created_by: 'claude', variant_group: date });
    expect(atGym.warnings).toEqual([]);

    const atHome = await callJson<Created>(client, 'create_planned_workout', {
      date, name: 'Push (home)', doc: planDoc(ex.bench, 3), rationale: 'Same session, home kit.', equipment_profile: 'home', variant_group: date,
    });
    expect(atHome.warnings).toContainEqual(expect.objectContaining({ code: 'equipment_missing', exercise_id: ex.bench }));
    expect(atHome.other_plans_on_date.map((p) => p.id)).toEqual([atGym.planned_workout.id]);

    const listed = await callJson<{ planned_workouts: Plan[] }>(client, 'get_planned_workouts', { from: date, to: date });
    expect(listed.planned_workouts).toHaveLength(2);
  });

  it('warns about a muscle trained hard earlier the same morning', async () => {
    const { client, userId, ex } = await setup();
    await insertWorkout(userId, { startedAt: new Date(Date.now() - 3_600_000).toISOString(), exerciseId: ex.bench, sets: Array.from({ length: 6 }, () => ({ reps: 8, rir: 0 })) });
    const r = await callJson<Created>(client, 'create_planned_workout', { date: isoDate(0), name: 'Chest again', doc: planDoc(ex.fly, 3), rationale: 'Testing.' });
    expect(r.warnings).toContainEqual(expect.objectContaining({ code: 'under_recovered', muscle_id: 'chest' }));
    expect(r.planned_workout.engine_warnings.map((w) => w.code)).toContain('under_recovered');
  });

  it('updates, skips and deletes plans', async () => {
    const { client, ex } = await setup();
    const date = isoDate(3);
    const { planned_workout: p } = await callJson<Created>(client, 'create_planned_workout', { date, name: 'Legs', doc: planDoc(ex.squat, 4), rationale: 'Quads fresh.' });
    const updated = await callJson<{ planned_workout: Plan }>(client, 'update_planned_workout', { id: p.id, rationale: 'Quads fresh; squat e1RM rising.' });
    expect(updated.planned_workout.rationale).toBe('Quads fresh; squat e1RM rising.');
    const skipped = await callJson<{ planned_workout: Plan }>(client, 'update_planned_workout', { id: p.id, status: 'skipped' });
    expect(skipped.planned_workout.status).toBe('skipped');
    expect(await callJson(client, 'delete_planned_workout', { id: p.id })).toEqual({ deleted: p.id });
    expect((await callJson<{ planned_workouts: Plan[] }>(client, 'get_planned_workouts', { from: date, to: date })).planned_workouts).toEqual([]);
  });

  it('returns actionable errors', async () => {
    const { client, ex } = await setup();
    const date = isoDate(1);
    expect(await callError(client, 'create_planned_workout', { date, name: 'X', doc: planDoc('bench-pres', 3), rationale: 'r' }))
      .toMatch(/exercise 'bench-pres' not found; did you mean '/);
    expect(await callError(client, 'create_planned_workout', { date, name: 'X', doc: planDoc(ex.bench, 3), rationale: 'r', equipment_profile: 'Office' }))
      .toMatch(/equipment profile 'Office' not found; available profiles: Gym \(id .*\), Home \(id .*\)/);
    expect(await callError(client, 'create_planned_workout', { date, name: 'X', doc: planDoc(ex.bench, 3) })).toMatch(/Input validation error/);
    expect(await callError(client, 'update_planned_workout', { id: 'nope', name: 'Y' })).toMatch(/call get_planned_workouts/);

    const { planned_workout: p } = await callJson<Created>(client, 'create_planned_workout', { date, name: 'X', doc: planDoc(ex.bench, 3), rationale: 'r' });
    await callJson(client, 'update_planned_workout', { id: p.id, status: 'done' });
    expect(await callError(client, 'update_planned_workout', { id: p.id, doc: planDoc(ex.fly, 2) })).toMatch(/already done/);
    expect(await callError(client, 'delete_planned_workout', { id: p.id })).toMatch(/cannot be deleted/);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/mcp-plan-tools.test.ts`
Expected: FAIL with "Tool create_planned_workout not found".

- [ ] **Step 3: Implement the tools**

```ts
// backend/src/mcp/tools/plans.ts
import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import {
  CreatePlanInput, createPlannedWorkout, deletePlannedWorkout, listPlannedWorkouts, UpdatePlanInput, updatePlannedWorkout,
} from '../../plans/service';
import { LocalDate } from '../../shared/plans';
import type { ToolContext } from '../context';
import { TEMPLATE_DOC_HELP } from '../doc-help';
import { run } from '../result';

export function registerPlanTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_planned_workouts',
    {
      title: 'Get planned workouts',
      description:
        'Planned workouts dated from `from` to `to` inclusive (local dates, at most 62 days apart). Each has status (planned, started, done, skipped), created_by, rationale, variant_group, equipment_profile_id, the TemplateDoc, and the engine_warnings stored when it was last written. Call this before creating a plan so you update instead of duplicating.',
      inputSchema: z.object({ from: LocalDate, to: LocalDate }),
      annotations: { readOnlyHint: true },
    },
    async ({ from, to }) => run(async () => ({ planned_workouts: await listPlannedWorkouts(ctx.db, ctx.userId, from, to) })),
  );

  server.registerTool(
    'create_planned_workout',
    {
      title: 'Create planned workout',
      description: `Creates a planned workout that appears on the Eddy app's Today tab. Eddy validates it against projected recovery at the user's preferred training time (including earlier planned sessions), weekly volume and the equipment profile, and returns warnings. Warnings never block the plan. The response also lists other_plans_on_date: if one of them is a plan you meant to replace, update or delete it instead of keeping both. Always write a rationale. For alternative plans for different equipment profiles on the same day, give each one the same variant_group.\n\n${TEMPLATE_DOC_HELP}`,
      inputSchema: CreatePlanInput,
    },
    async (args) => run(() => createPlannedWorkout(ctx.db, ctx.userId, args, { createdBy: 'claude', now: ctx.now() })),
  );

  server.registerTool(
    'update_planned_workout',
    {
      title: 'Update planned workout',
      description: `Changes a planned workout. Only the fields you pass change; a new doc replaces the old one. Status may be planned, started, done or skipped. Plans that are started or done keep their date, doc and equipment profile. Warnings are recomputed while the status is planned.\n\n${TEMPLATE_DOC_HELP}`,
      inputSchema: UpdatePlanInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updatePlannedWorkout(ctx.db, ctx.userId, args, ctx.now())),
  );

  server.registerTool(
    'delete_planned_workout',
    {
      title: 'Delete planned workout',
      description: 'Removes a planned workout that has not been started. It disappears from the app on the next sync.',
      inputSchema: z.object({ id: z.string().min(1).describe('Planned workout id from get_planned_workouts') }),
      annotations: { destructiveHint: true },
    },
    async ({ id }) => run(() => deletePlannedWorkout(ctx.db, ctx.userId, id)),
  );
}
```

In `backend/src/mcp/registry.ts`, import it and append `registerPlanTools` to `MCP_REGISTRARS`.

- [ ] **Step 4: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/mcp-plan-tools.test.ts`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add backend/src/mcp/tools/plans.ts backend/src/mcp/registry.ts backend/test/mcp-plan-tools.test.ts
git commit -m "feat(mcp): add planned workout tools"
```

---

### Task 17: Training-science resource, `morning_plan` prompt, `get_planning_instructions`

**Files:**
- Create: `backend/scripts/embed-docs.mjs`, `backend/src/mcp/generated/training-science.ts` (generated), `backend/src/mcp/morning-plan.ts`, `backend/src/mcp/docs.ts`
- Modify: `backend/package.json` (scripts), `backend/src/mcp/registry.ts`
- Test: `backend/test/mcp-docs.test.ts`

**Interfaces:**
- Consumes: `loadPlanSettings`, `localDate`, `isLocalDate`, `addDays`, `TEMPLATE_DOC_HELP`.
- Produces: `TRAINING_SCIENCE_MD: string`, `TRAINING_SCIENCE_URI = 'eddy://docs/training-science'`, `buildMorningPlanPrompt(date, weekEnd, isToday): string`, `morningPlanText(ctx, date?): Promise<string>`, `registerDocsAndPrompts(server, ctx)`; resource `eddy://docs/training-science`; prompt `morning_plan(date?)`; tool `get_planning_instructions(date?)`.

- [ ] **Step 1: Write the generator**

```js
// backend/scripts/embed-docs.mjs
// Embeds docs/research/training-science.md as a TypeScript string module for the MCP resource.
// Usage: node scripts/embed-docs.mjs          (write)
//        node scripts/embed-docs.mjs --check  (exit 1 if the generated file is stale)
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const source = resolve(here, '../../docs/research/training-science.md');
const target = resolve(here, '../src/mcp/generated/training-science.ts');

const markdown = readFileSync(source, 'utf8');
const body =
  '// GENERATED by backend/scripts/embed-docs.mjs from docs/research/training-science.md. Do not edit.\n' +
  `export const TRAINING_SCIENCE_MD = ${JSON.stringify(markdown)};\n`;

if (process.argv.includes('--check')) {
  let current = '';
  try {
    current = readFileSync(target, 'utf8');
  } catch {
    current = '';
  }
  if (current !== body) {
    console.error('src/mcp/generated/training-science.ts is stale. Run: pnpm --filter backend docs:embed');
    process.exit(1);
  }
  console.log('training-science.ts is up to date');
} else {
  mkdirSync(dirname(target), { recursive: true });
  writeFileSync(target, body);
  console.log(`wrote ${target}`);
}
```

In `backend/package.json` `"scripts"`, add `"docs:embed": "node scripts/embed-docs.mjs"`, and prefix the existing `typecheck` script with `node scripts/embed-docs.mjs --check && `. For example, `"typecheck": "tsc --noEmit"` becomes:

```json
    "docs:embed": "node scripts/embed-docs.mjs",
    "typecheck": "node scripts/embed-docs.mjs --check && tsc --noEmit",
```

Run: `pnpm --filter backend docs:embed`
Expected: `wrote …/backend/src/mcp/generated/training-science.ts`.

- [ ] **Step 2: Write the failing test**

```ts
// backend/test/mcp-docs.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { connectDirect, textOf } from './mcp-harness';
import { setUserSettings } from './m4-fixtures';
import type { CallToolResult } from '@modelcontextprotocol/client';

async function setup() {
  const { userId } = await createTestUser(env);
  await setUserSettings(userId, { timezone: 'UTC' });
  return connectDirect(userId);
}

describe('training-science resource', () => {
  it('is listed and readable as markdown', async () => {
    const client = await setup();
    const { resources } = await client.listResources();
    expect(resources.map((r) => r.uri)).toContain('eddy://docs/training-science');
    const read = await client.readResource({ uri: 'eddy://docs/training-science' });
    const content = read.contents[0] as { text: string; mimeType: string };
    expect(content.mimeType).toBe('text/markdown');
    expect(content.text.startsWith('# Training science reference')).toBe(true);
    expect(content.text).toContain('10–20 hard sets per muscle');
  });
});

describe('morning_plan prompt', () => {
  it('builds the plan for a given date', async () => {
    const client = await setup();
    const { prompts } = await client.listPrompts();
    expect(prompts.map((p) => p.name)).toContain('morning_plan');
    const r = await client.getPrompt({ name: 'morning_plan', arguments: { date: '2027-03-01' } });
    const text = (r.messages[0].content as { text: string }).text;
    expect(text).toContain('Plan Eddy training for 2027-03-01');
    expect(text).toContain('get_planned_workouts with from = 2027-03-01 and to = 2027-03-07');
    expect(text).toContain('create_planned_workout');
    expect(text).toContain('"v":1');
  });

  it("defaults to today in the user's timezone and rejects bad dates", async () => {
    const client = await setup();
    const today = new Date().toISOString().slice(0, 10);
    const r = await client.getPrompt({ name: 'morning_plan', arguments: {} });
    expect((r.messages[0].content as { text: string }).text).toContain(`Plan Eddy training for today, ${today}`);
    await expect(client.getPrompt({ name: 'morning_plan', arguments: { date: 'tomorrow' } })).rejects.toThrow(/YYYY-MM-DD/);
  });

  it('get_planning_instructions returns the same text as the prompt', async () => {
    const client = await setup();
    const prompt = await client.getPrompt({ name: 'morning_plan', arguments: { date: '2026-10-02' } });
    const tool = (await client.callTool({ name: 'get_planning_instructions', arguments: { date: '2026-10-02' } })) as CallToolResult;
    expect(textOf(tool)).toBe((prompt.messages[0].content as { text: string }).text);
  });
});
```

- [ ] **Step 3: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/mcp-docs.test.ts`
Expected: FAIL. `listResources` fails with "Method not found" and the prompt is unknown.

- [ ] **Step 4: Write the prompt text builder**

```ts
// backend/src/mcp/morning-plan.ts
import { TEMPLATE_DOC_HELP } from './doc-help';

/** The planning logic, kept in one place on the server. Used by the morning_plan prompt and get_planning_instructions. */
export function buildMorningPlanPrompt(date: string, weekEnd: string, isToday: boolean): string {
  const day = isToday ? `today, ${date}` : date;
  return `Plan Eddy training for ${day}. Eddy is my training app. Its MCP tools are the source of truth for my training data. Work through these steps in order.

1. Call get_training_state. Note each muscle's recovery_pct, ready_at and weekly_hard_sets against target_min and target_max, each exercise's next_target and deload_flag, my skills, activities_7d, and equipment_profile_today.
2. Call get_planned_workouts with from = ${date} and to = ${weekEnd}.
   - If a plan for ${date} has status "planned", improve it with update_planned_workout instead of creating another one.
   - If a plan for ${date} is "started", "done" or "skipped", do not change it. Tell me, then stop.
   - Keep the rest of the week in mind so today's session fits the week.
3. Call list_equipment_profiles. Use equipment_profile_today when it is set. If you cannot tell where I will train on ${date}, create one plan per likely profile with variant_group "${date}".
4. Read the resource eddy://docs/training-science and follow it. The key rules:
   - Train a muscle only if it will be at least 85-90% recovered at my training time and is still under its weekly target_max. Prefer muscles furthest below target_min.
   - Count sets fractionally (primary 1, secondary 0.5). A hard set ends at RIR 4 or less.
   - Use double progression. Keep each exercise's rep range and use its next_target. Add load only when next_target says so.
   - If an exercise has a deload_flag, cut its sets by 30-50% or choose a variation.
   - Hard runs within 24 hours affect leg training: prefer upper body or cycling on those days.
5. Call get_workout_history for the 14 days before ${date} to see which exercises, loads and rep ranges I used. Call get_exercise_progress for the main lifts you plan to include.
6. Design the session:
   - Respect my preferences (goals, days per week, session length, notes).
   - Vary exercises across the week. Do not repeat yesterday's session.
   - Use only exercise ids from search_exercises, list_routines or get_workout_history. Use search_exercises(muscle=…, equipment=…) to find options that fit the equipment profile.
   - Start with a short warm-up block (ramp sets for the first compound lift). Set rir_target on working sets, usually 1-3.
   - If nothing is recovered enough, plan an easy session, mobility or a rest day, and say why.
7. Call create_planned_workout (or update_planned_workout) for ${date} with a short name, the doc, the equipment_profile, and a rationale of 2-5 sentences that cites the numbers you used (recovery %, weekly sets against target, progression targets).
8. Read the warnings it returns. For under_recovered, over_weekly_max or equipment_missing, change the plan and update it until the warnings are gone, or explain in the rationale why you accept one.
9. Finish with a summary of 3-6 lines: the plan name, the main lifts with their targets, and any warning you accepted.

${TEMPLATE_DOC_HELP}

Example doc: {"v":1,"blocks":[{"kind":"warmup","items":[{"exercise_id":"<squat id>","sets":[{"type":"warmup","reps_max":8,"weight_kg":40},{"type":"warmup","reps_max":5,"weight_kg":60}]}]},{"kind":"main","items":[{"exercise_id":"<squat id>","rest_s":180,"sets":[{"type":"normal","reps_min":5,"reps_max":8,"weight_kg":80,"rir_target":2},{"type":"normal","reps_min":5,"reps_max":8,"weight_kg":80,"rir_target":2},{"type":"normal","reps_min":5,"reps_max":8,"weight_kg":80,"rir_target":1}]}]}]}`;
}
```

- [ ] **Step 5: Implement the resource, prompt and tool**

```ts
// backend/src/mcp/docs.ts
import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { ApiError } from '../lib/errors';
import { localDate } from '../lib/time';
import { addDays, isLocalDate } from '../lib/zoned';
import { loadPlanSettings } from '../plans/settings';
import type { ToolContext } from './context';
import { TRAINING_SCIENCE_MD } from './generated/training-science';
import { buildMorningPlanPrompt } from './morning-plan';
import { toolError } from './result';

export const TRAINING_SCIENCE_URI = 'eddy://docs/training-science';

export async function morningPlanText(ctx: ToolContext, date?: string): Promise<string> {
  const { timezone } = await loadPlanSettings(ctx.db, ctx.userId);
  const today = localDate(new Date(ctx.now()).toISOString(), timezone);
  const target = date === undefined || date === '' ? today : date;
  if (!isLocalDate(target)) throw new ApiError(400, 'bad_request', `date '${date}' must be a local date in YYYY-MM-DD form`);
  return buildMorningPlanPrompt(target, addDays(target, 6), target === today);
}

const DateArg = z.string().optional().describe('Local date YYYY-MM-DD; defaults to today in the user timezone');

export function registerDocsAndPrompts(server: McpServer, ctx: ToolContext): void {
  server.registerResource(
    'training-science',
    TRAINING_SCIENCE_URI,
    {
      title: 'Eddy training science rules',
      description: 'Evidence-based rules that Eddy and Claude follow: recovery, weekly volume, progression, deloads, grease-the-groove, protein, cardio interference and stretching.',
      mimeType: 'text/markdown',
    },
    async (uri) => ({ contents: [{ uri: uri.href, mimeType: 'text/markdown', text: TRAINING_SCIENCE_MD }] }),
  );

  server.registerPrompt(
    'morning_plan',
    {
      title: 'Morning plan',
      description: "Plan the day's workout in Eddy: read training state, history and preferences, then write a planned workout with a rationale.",
      argsSchema: z.object({ date: DateArg }),
    },
    async ({ date }) => ({ messages: [{ role: 'user', content: { type: 'text', text: await morningPlanText(ctx, date) } }] }),
  );

  server.registerTool(
    'get_planning_instructions',
    {
      title: 'Get planning instructions',
      description: 'Returns the step-by-step planning procedure (the same text as the morning_plan prompt) for a date. Scheduled routines call this, then follow the steps.',
      inputSchema: z.object({ date: DateArg }),
      annotations: { readOnlyHint: true },
    },
    async ({ date }) => {
      try {
        return { content: [{ type: 'text', text: await morningPlanText(ctx, date) }] };
      } catch (e) {
        if (e instanceof ApiError) return toolError(e.message);
        throw e;
      }
    },
  );
}
```

In `backend/src/mcp/registry.ts`, add `import { registerDocsAndPrompts } from './docs';` and append `registerDocsAndPrompts` to `MCP_REGISTRARS`. The file now reads:

```ts
// backend/src/mcp/registry.ts
import type { McpRegistrar } from './context';
import { registerDocsAndPrompts } from './docs';
import { registerExerciseTools } from './tools/exercises';
import { registerHistoryTools } from './tools/history';
import { registerPlanTools } from './tools/plans';
import { registerPreferenceTools } from './tools/preferences';
import { registerProfileTools } from './tools/profiles';
import { registerRoutineTools } from './tools/routines';
import { registerTrainingTools } from './tools/training';

/**
 * Every tool, resource and prompt group on the Eddy MCP server.
 * Later milestones add a file under mcp/tools/ and append its registrar here.
 */
export const MCP_REGISTRARS: McpRegistrar[] = [
  registerTrainingTools,
  registerExerciseTools,
  registerHistoryTools,
  registerProfileTools,
  registerPreferenceTools,
  registerRoutineTools,
  registerPlanTools,
  registerDocsAndPrompts,
];
```

- [ ] **Step 6: Run the tests and the drift check**

Run: `pnpm --filter backend exec vitest run test/mcp-docs.test.ts && node backend/scripts/embed-docs.mjs --check`
Expected: PASS (4 tests), then `training-science.ts is up to date`.

- [ ] **Step 7: Commit**

```bash
git add backend/scripts/embed-docs.mjs backend/src/mcp/generated/training-science.ts backend/src/mcp/morning-plan.ts backend/src/mcp/docs.ts backend/src/mcp/registry.ts backend/package.json backend/test/mcp-docs.test.ts
git commit -m "feat(mcp): expose training-science resource and morning_plan prompt"
```

---

### Task 18: OAuth consent page with dev sign-in

**Files:**
- Create: `backend/src/oauth/users.ts`, `backend/src/oauth/pages.ts`, `backend/src/oauth/apple-web.ts` (authorize URL and config check only; Task 19 adds the rest), `backend/src/oauth/routes.ts`
- Modify: `backend/src/app.ts` (mount `/oauth`)
- Test: `backend/test/oauth-flow.test.ts`, helpers in `backend/test/oauth-harness.ts`

**Interfaces:**
- Consumes: `env.OAUTH_PROVIDER` (`parseAuthRequest`, `describeConsent`, `beginConsent`, `approveConsent`, `denyConsent`, `beginUpstream`, `completeAuthorization`), `AuthorizationError`, `CimdFetchError` from `@cloudflare/workers-oauth-provider`; `EddyAuthProps`.
- Produces:
  - `findOrCreateUserByAppleSub(db, appleSub, email): Promise<string>`
  - `consentPage(details, handle, devAuth): string`, `messagePage(title, message): string`, `htmlResponse(html, status?, headers?): Response`
  - `APPLE_AUTHORIZE_URL`, `buildAppleAuthorizeUrl({ clientId, redirectUri, state }): string`, `appleWebConfigured(env): boolean`
  - `APPLE_CALLBACK_PATH = '/oauth/apple/callback'`, `oauthRoutes` (GET and POST `/oauth/authorize`)

- [ ] **Step 1: Write the OAuth test harness**

```ts
// backend/test/oauth-harness.ts
import { expect } from 'vitest';
import { BASE, workerFetch } from './m4-fixtures';

export const REDIRECT = 'https://claude.ai/api/mcp/auth_callback';
export type Fetcher = (input: string, init?: RequestInit) => Promise<Response>;
const viaWorker: Fetcher = (input, init) => workerFetch(input, init);

function b64url(buf: ArrayBuffer | Uint8Array): string {
  const bytes = buf instanceof Uint8Array ? buf : new Uint8Array(buf);
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export async function pkce(): Promise<{ verifier: string; challenge: string }> {
  const verifier = b64url(crypto.getRandomValues(new Uint8Array(32)));
  return { verifier, challenge: b64url(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))) };
}

/** Cookie header built from Set-Cookie lines, dropping cookies that were cleared. */
export function cookieHeader(...responses: Response[]): string {
  const jar = new Map<string, string>();
  for (const r of responses) {
    for (const line of r.headers.getSetCookie()) {
      const [pair] = line.split(';');
      const eq = pair.indexOf('=');
      const name = pair.slice(0, eq);
      const value = pair.slice(eq + 1);
      if (value === '' || /max-age=0/i.test(line)) jar.delete(name);
      else jar.set(name, value);
    }
  }
  return [...jar].map(([k, v]) => `${k}=${v}`).join('; ');
}

export async function registerClient(fetcher: Fetcher = viaWorker): Promise<string> {
  const res = await fetcher(`${BASE()}/oauth/register`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ client_name: 'Claude', redirect_uris: [REDIRECT], token_endpoint_auth_method: 'none', grant_types: ['authorization_code', 'refresh_token'], response_types: ['code'] }),
  });
  expect(res.status).toBe(201);
  return (await res.json<{ client_id: string }>()).client_id;
}

export async function openConsent(clientId: string, challenge: string, fetcher: Fetcher = viaWorker) {
  const url = new URL(`${BASE()}/oauth/authorize`);
  for (const [k, v] of Object.entries({
    response_type: 'code', client_id: clientId, redirect_uri: REDIRECT, code_challenge: challenge,
    code_challenge_method: 'S256', state: 'st-123', resource: `${BASE()}/mcp`,
  })) url.searchParams.set(k, v);
  const res = await fetcher(url.toString());
  const html = await res.text();
  const handle = /name="handle" value="([^"]+)"/.exec(html)?.[1] ?? '';
  return { res, html, handle, url: url.toString() };
}

export function submitConsent(url: string, cookie: string, fields: Record<string, string>, fetcher: Fetcher = viaWorker): Promise<Response> {
  return fetcher(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded', Cookie: cookie },
    body: new URLSearchParams(fields).toString(),
    redirect: 'manual',
  });
}
```

- [ ] **Step 2: Write the failing test**

```ts
// backend/test/oauth-flow.test.ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { callJson, connectWithToken } from './mcp-harness';
import { BASE, insertEquipmentProfile, workerFetch } from './m4-fixtures';
import { cookieHeader, openConsent, pkce, REDIRECT, registerClient, submitConsent } from './oauth-harness';

describe('OAuth authorize flow', () => {
  it('shows a consent page that names the client and where tokens go', async () => {
    const clientId = await registerClient();
    const { challenge } = await pkce();
    const { res, html, handle } = await openConsent(clientId, challenge);
    expect(res.status).toBe(200);
    expect(res.headers.get('Content-Type')).toContain('text/html');
    expect(html).toContain('Allow Claude to use your Eddy training data?');
    expect(html).toContain('<strong>claude.ai</strong>');
    expect(html).toContain('Continue with Apple');
    expect(html).toContain('name="dev_sub"'); // DEV_AUTH=1 in tests
    expect(handle).not.toBe('');
  });

  it('dev sign-in issues a code, the code becomes a token, and the token reaches the MCP tools', async () => {
    const clientId = await registerClient();
    const { verifier, challenge } = await pkce();
    const consent = await openConsent(clientId, challenge);
    const approved = await submitConsent(consent.url, cookieHeader(consent.res), { handle: consent.handle, decision: 'approve', dev_sub: 'oauth-dev-sub-1' });
    expect(approved.status).toBe(302);
    const location = new URL(approved.headers.get('Location')!);
    expect(`${location.origin}${location.pathname}`).toBe(REDIRECT);
    expect(location.searchParams.get('state')).toBe('st-123');
    const code = location.searchParams.get('code')!;

    const token = await workerFetch(`${BASE()}/oauth/token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'authorization_code', code, redirect_uri: REDIRECT, client_id: clientId, code_verifier: verifier, resource: `${BASE()}/mcp` }).toString(),
    });
    expect(token.status).toBe(200);
    const { access_token } = await token.json<{ access_token: string }>();

    const user = await env.DB.prepare('SELECT id FROM users WHERE apple_sub = ?').bind('oauth-dev-sub-1').first<{ id: string }>();
    const profileId = await insertEquipmentProfile(user!.id, { name: 'Gym', equipment: ['barbell'] });
    const client = await connectWithToken(access_token);
    const r = await callJson<{ equipment_profiles: { id: string }[] }>(client, 'list_equipment_profiles');
    expect(r.equipment_profiles.map((p) => p.id)).toEqual([profileId]);
    await client.close();
  });

  it('Deny redirects back with access_denied', async () => {
    const clientId = await registerClient();
    const { challenge } = await pkce();
    const consent = await openConsent(clientId, challenge);
    const denied = await submitConsent(consent.url, cookieHeader(consent.res), { handle: consent.handle, decision: 'deny' });
    expect(denied.status).toBe(302);
    const location = new URL(denied.headers.get('Location')!);
    expect(location.searchParams.get('error')).toBe('access_denied');
    expect(location.searchParams.get('state')).toBe('st-123');
  });

  it('refuses a consent form posted without the browser binding cookie', async () => {
    const clientId = await registerClient();
    const { challenge } = await pkce();
    const consent = await openConsent(clientId, challenge);
    const forged = await submitConsent(consent.url, '', { handle: consent.handle, decision: 'approve', dev_sub: 'attacker' });
    expect(forged.status).toBe(400);
    expect(await forged.text()).toContain('Cannot connect to Eddy');
  });

  it('explains when Sign in with Apple is not configured', async () => {
    const clientId = await registerClient();
    const { challenge } = await pkce();
    const consent = await openConsent(clientId, challenge);
    const res = await submitConsent(consent.url, cookieHeader(consent.res), { handle: consent.handle, decision: 'approve' });
    expect(res.status).toBe(503);
    expect(await res.text()).toContain('Sign in with Apple is not configured');
  });

  it('renders an error page for an unknown client', async () => {
    const { challenge } = await pkce();
    const { res, html } = await openConsent('no-such-client', challenge);
    expect(res.status).toBe(400);
    expect(html).toContain('Cannot connect to Eddy');
  });
});
```

- [ ] **Step 3: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/oauth-flow.test.ts`
Expected: FAIL. `GET /oauth/authorize` reaches the Hono `notFound` handler and returns 404 JSON.

- [ ] **Step 4: Implement `users.ts` and `pages.ts`**

```ts
// backend/src/oauth/users.ts
import { uuidv7 } from '../lib/ids';
import { nowIso } from '../lib/time';

/** Same Apple `sub` as the iOS app: Apple user ids are stable across one developer team's apps and Services IDs. */
export async function findOrCreateUserByAppleSub(db: D1Database, appleSub: string, email: string | null): Promise<string> {
  const existing = await db.prepare('SELECT id FROM users WHERE apple_sub = ?').bind(appleSub).first<{ id: string }>();
  if (existing) return existing.id;
  await db
    .prepare('INSERT INTO users (id, apple_sub, email, created_at) VALUES (?, ?, ?, ?) ON CONFLICT(apple_sub) DO NOTHING')
    .bind(uuidv7(), appleSub, email, nowIso())
    .run();
  const row = await db.prepare('SELECT id FROM users WHERE apple_sub = ?').bind(appleSub).first<{ id: string }>();
  if (!row) throw new Error('user insert did not persist');
  return row.id;
}
```

```ts
// backend/src/oauth/pages.ts
import type { ConsentDescription } from '@cloudflare/workers-oauth-provider';

const escape = (v: string) => v.replace(/[&<>"']/g, (ch) => `&#${ch.charCodeAt(0)};`);

const STYLE = `body{font:16px/1.5 -apple-system,system-ui,sans-serif;max-width:30rem;margin:3rem auto;padding:0 1rem;color:#111;background:#fff}
h1{font-size:1.4rem;line-height:1.3}button{font:inherit;padding:.6rem 1rem;border-radius:.6rem;border:1px solid #111;background:#111;color:#fff;cursor:pointer}
button.secondary{background:transparent;color:inherit}.warn{background:#fff4e5;padding:.6rem .8rem;border-radius:.6rem}
fieldset{border:1px dashed #999;border-radius:.6rem;margin-top:1.5rem}input{font:inherit;padding:.4rem;margin-left:.4rem}
@media (prefers-color-scheme:dark){body{background:#111;color:#eee}button{background:#eee;color:#111;border-color:#eee}.warn{background:#3a2a10}}`;

function layout(title: string, body: string): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${escape(title)}</title><style>${STYLE}</style></head><body>${body}</body></html>`;
}

export function consentPage(d: ConsentDescription, handle: string, devAuth: boolean): string {
  const name = escape(d.clientName);
  const origin = d.clientDomain
    ? `Published by <strong>${escape(d.clientDomain)}</strong>.`
    : 'This app registered itself, so its name is not verified.';
  const loopback = d.redirectIsLoopback
    ? '<p class="warn"><strong>This sends access to an app on your computer.</strong> Continue only if you just started connecting Eddy from it.</p>'
    : '';
  const dev = devAuth
    ? '<fieldset><legend>Development sign-in</legend><label>Apple subject<input name="dev_sub" autocomplete="off"></label><p><button name="decision" value="approve" class="secondary">Dev sign-in</button></p></fieldset>'
    : '';
  return layout(
    `Connect ${d.clientName} to Eddy`,
    `<h1>Allow ${name} to use your Eddy training data?</h1>
<p>${origin} Access will be sent to <strong>${escape(d.redirectHost)}</strong>.</p>${loopback}
<p>${name} will be able to read your workouts, recovery and plans, and create or change planned workouts, routines and training preferences.</p>
<form method="post">
<input type="hidden" name="handle" value="${escape(handle)}">
<p><button name="decision" value="approve">Continue with Apple</button> <button name="decision" value="deny" class="secondary">Deny</button></p>
${dev}
</form>`,
  );
}

export function messagePage(title: string, message: string): string {
  return layout(title, `<h1>${escape(title)}</h1><p>${escape(message)}</p>`);
}

export function htmlResponse(html: string, status = 200, headers: Headers = new Headers()): Response {
  headers.set('Content-Type', 'text/html; charset=utf-8');
  return new Response(html, { status, headers });
}
```

- [ ] **Step 5: Implement the Apple authorize URL helpers**

```ts
// backend/src/oauth/apple-web.ts
import type { Env } from '../env';

export const APPLE_AUTHORIZE_URL = 'https://appleid.apple.com/auth/authorize';

/**
 * Sign in with Apple (web) authorize URL. It uses response_mode=query with no scopes: Apple requires form_post only
 * when name or email is requested, and a cross-site form_post would drop the SameSite=Lax cookie that binds `state`.
 */
export function buildAppleAuthorizeUrl(o: { clientId: string; redirectUri: string; state: string }): string {
  const url = new URL(APPLE_AUTHORIZE_URL);
  url.searchParams.set('client_id', o.clientId);
  url.searchParams.set('redirect_uri', o.redirectUri);
  url.searchParams.set('response_type', 'code');
  url.searchParams.set('response_mode', 'query');
  url.searchParams.set('state', o.state);
  return url.toString();
}

export function appleWebConfigured(env: Env): boolean {
  return Boolean(env.APPLE_SERVICES_ID && env.APPLE_TEAM_ID && env.APPLE_KEY_ID && env.APPLE_PRIVATE_KEY);
}
```

- [ ] **Step 6: Implement the routes**

```ts
// backend/src/oauth/routes.ts
import { AuthorizationError, CimdFetchError, type AuthRequest } from '@cloudflare/workers-oauth-provider';
import { Hono } from 'hono';
import type { AppEnv, Env } from '../env';
import type { EddyAuthProps } from '../mcp/context';
import { appleWebConfigured, buildAppleAuthorizeUrl } from './apple-web';
import { consentPage, htmlResponse, messagePage } from './pages';
import { findOrCreateUserByAppleSub } from './users';

export const APPLE_CALLBACK_PATH = '/oauth/apple/callback';

export const oauthRoutes = new Hono<AppEnv>();

export function redirectWith(headers: Headers, location: string): Response {
  headers.set('Location', location);
  return new Response(null, { status: 302, headers });
}

/** Redirects to the client only when the library says it is safe; otherwise renders the error locally. */
export function renderOAuthError(error: unknown): Response {
  if (error instanceof AuthorizationError && error.redirectTo) return Response.redirect(error.redirectTo, 302);
  if (error instanceof AuthorizationError) return htmlResponse(messagePage('Cannot connect to Eddy', error.description), 400);
  if (error instanceof CimdFetchError) return htmlResponse(messagePage('Cannot connect to Eddy', 'This app could not be verified. Try again later.'), 400);
  throw error;
}

export async function completeFor(env: Env, request: AuthRequest, userId: string, signedInWith: 'dev' | 'apple', headers: Headers): Promise<Response> {
  const props: EddyAuthProps = { userId, via: 'oauth' };
  const { redirectTo } = await env.OAUTH_PROVIDER.completeAuthorization({
    request, userId, metadata: { signed_in_with: signedInWith }, scope: request.scope, props,
  });
  return redirectWith(headers, redirectTo);
}

oauthRoutes.get('/authorize', async (c) => {
  try {
    const oauth = c.env.OAUTH_PROVIDER;
    const authRequest = await oauth.parseAuthRequest(c.req.raw);
    const details = await oauth.describeConsent(authRequest);
    const consent = await oauth.beginConsent(authRequest);
    return htmlResponse(consentPage(details, consent.handle, c.env.DEV_AUTH === '1'), 200, consent.headers);
  } catch (e) {
    return renderOAuthError(e);
  }
});

oauthRoutes.post('/authorize', async (c) => {
  try {
    const oauth = c.env.OAUTH_PROVIDER;
    const form = await c.req.raw.clone().formData();
    const handle = String(form.get('handle') ?? '');

    if (form.get('decision') !== 'approve') {
      const denied = await oauth.denyConsent(c.req.raw, handle);
      return new Response(null, { status: 302, headers: denied.headers });
    }

    const devSub = String(form.get('dev_sub') ?? '').trim();
    if (c.env.DEV_AUTH === '1' && devSub) {
      const approved = await oauth.approveConsent(c.req.raw, handle);
      const userId = await findOrCreateUserByAppleSub(c.env.DB, devSub, null);
      return await completeFor(c.env, approved.request, userId, 'dev', approved.headers);
    }

    if (!appleWebConfigured(c.env)) {
      return htmlResponse(
        messagePage('Sign in with Apple is not configured', 'This Eddy server has no Sign in with Apple web credentials. Set APPLE_TEAM_ID, APPLE_KEY_ID and APPLE_PRIVATE_KEY, then try again.'),
        503,
      );
    }
    const approved = await oauth.approveConsent(c.req.raw, handle);
    const { state, headers } = await oauth.beginUpstream(approved.request, { headers: approved.headers });
    return redirectWith(headers, buildAppleAuthorizeUrl({
      clientId: c.env.APPLE_SERVICES_ID, redirectUri: `${c.env.PUBLIC_BASE_URL}${APPLE_CALLBACK_PATH}`, state,
    }));
  } catch (e) {
    return renderOAuthError(e);
  }
});
```

In `backend/src/app.ts`:

```ts
import { oauthRoutes } from './oauth/routes';
// inside buildApp():
app.route('/oauth', oauthRoutes);
```

- [ ] **Step 7: Run the test to verify it passes**

Run: `pnpm --filter backend exec vitest run test/oauth-flow.test.ts`
Expected: PASS (6 tests).

- [ ] **Step 8: Commit**

```bash
git add backend/src/oauth/users.ts backend/src/oauth/pages.ts backend/src/oauth/apple-web.ts backend/src/oauth/routes.ts backend/src/app.ts backend/test/oauth-harness.ts backend/test/oauth-flow.test.ts
git commit -m "feat(oauth): add consent page with dev sign-in for the MCP connector"
```

---

### Task 19: Sign in with Apple (web) callback

**Files:**
- Modify: `backend/src/oauth/apple-web.ts` (append), `backend/src/oauth/routes.ts` (callback route)
- Test: `backend/test/apple-web.test.ts`

**Interfaces:**
- Consumes: M1 `verifyAppleIdentityToken(token, audience): Promise<{ sub: string; email?: string }>`; Task 18 helpers; `env.OAUTH_PROVIDER.finishUpstream`, `authorizationErrorRedirect`.
- Produces:
  - `createAppleClientSecret({ teamId, keyId, clientId, privateKeyPem, now }): Promise<string>` (ES256 JWT, 5-minute lifetime)
  - `exchangeAppleCode({ code, clientId, clientSecret, redirectUri, fetchFn? }): Promise<string>` (the `id_token`)
  - `appleWeb = { exchangeCode(env, code): Promise<string>; verifyIdToken(idToken, audience) }`, a mutable seam that tests spy on
  - `GET /oauth/apple/callback`

- [ ] **Step 1: Write the failing test**

```ts
// backend/test/apple-web.test.ts
import { createExecutionContext, env } from 'cloudflare:test';
import { afterEach, describe, expect, it, vi } from 'vitest';
import worker from '../src/index';
import { ApiError } from '../src/lib/errors';
import { appleWeb, buildAppleAuthorizeUrl, createAppleClientSecret, exchangeAppleCode } from '../src/oauth/apple-web';
import { BASE } from './m4-fixtures';
import { cookieHeader, openConsent, pkce, REDIRECT, registerClient, submitConsent } from './oauth-harness';

async function testKey(): Promise<{ pem: string; publicKey: CryptoKey }> {
  const pair = (await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify'])) as CryptoKeyPair;
  const der = new Uint8Array((await crypto.subtle.exportKey('pkcs8', pair.privateKey)) as ArrayBuffer);
  const b64 = btoa(String.fromCharCode(...der));
  return { pem: `-----BEGIN PRIVATE KEY-----\n${b64.match(/.{1,64}/g)!.join('\n')}\n-----END PRIVATE KEY-----`, publicKey: pair.publicKey };
}

const fromB64url = (s: string) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - (s.length % 4)) % 4)), (c) => c.charCodeAt(0));

afterEach(() => vi.restoreAllMocks());

describe('Apple web helpers', () => {
  it('builds a query-mode authorize URL without scopes', () => {
    const url = new URL(buildAppleAuthorizeUrl({ clientId: 'au.eddy.web', redirectUri: 'https://api.eddy.au/oauth/apple/callback', state: 's1' }));
    expect(url.origin + url.pathname).toBe('https://appleid.apple.com/auth/authorize');
    expect(Object.fromEntries(url.searchParams)).toEqual({
      client_id: 'au.eddy.web', redirect_uri: 'https://api.eddy.au/oauth/apple/callback', response_type: 'code', response_mode: 'query', state: 's1',
    });
  });

  it('signs an ES256 client secret that verifies with the public key', async () => {
    const { pem, publicKey } = await testKey();
    const now = Date.parse('2026-10-01T00:00:00.000Z');
    const jwt = await createAppleClientSecret({ teamId: 'TEAM123456', keyId: 'KEY1234567', clientId: 'au.eddy.web', privateKeyPem: pem.replace(/\n/g, '\\n'), now });
    const [h, p, s] = jwt.split('.');
    expect(JSON.parse(new TextDecoder().decode(fromB64url(h)))).toEqual({ alg: 'ES256', kid: 'KEY1234567', typ: 'JWT' });
    expect(JSON.parse(new TextDecoder().decode(fromB64url(p)))).toEqual({
      iss: 'TEAM123456', iat: now / 1000, exp: now / 1000 + 300, aud: 'https://appleid.apple.com', sub: 'au.eddy.web',
    });
    const ok = await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, publicKey, fromB64url(s), new TextEncoder().encode(`${h}.${p}`));
    expect(ok).toBe(true);
  });

  it('exchanges a code for an id_token and reports upstream failures', async () => {
    let seen: { url: string; body: URLSearchParams } | undefined;
    const fetchFn = (async (input: RequestInfo | URL, init?: RequestInit) => {
      seen = { url: String(input), body: new URLSearchParams(String(init?.body)) };
      return Response.json({ id_token: 'the.id.token', access_token: 'a' });
    }) as typeof fetch;
    const idToken = await exchangeAppleCode({ code: 'c1', clientId: 'au.eddy.web', clientSecret: 'jwt', redirectUri: 'https://api.eddy.au/oauth/apple/callback', fetchFn });
    expect(idToken).toBe('the.id.token');
    expect(seen?.url).toBe('https://appleid.apple.com/auth/token');
    expect(Object.fromEntries(seen!.body)).toEqual({
      client_id: 'au.eddy.web', client_secret: 'jwt', code: 'c1', grant_type: 'authorization_code', redirect_uri: 'https://api.eddy.au/oauth/apple/callback',
    });
    const failing = (async () => new Response('{"error":"invalid_grant"}', { status: 400 })) as typeof fetch;
    await expect(exchangeAppleCode({ code: 'c', clientId: 'x', clientSecret: 'y', redirectUri: 'z', fetchFn: failing }))
      .rejects.toMatchObject({ status: 502, code: 'upstream_error' });
  });
});

describe('GET /oauth/apple/callback', () => {
  async function appleEnv() {
    const { pem } = await testKey();
    return { ...env, DEV_AUTH: '0', APPLE_TEAM_ID: 'TEAM123456', APPLE_KEY_ID: 'KEY1234567', APPLE_PRIVATE_KEY: pem };
  }

  async function startAppleSignIn(e: typeof env) {
    const fetcher = (input: string, init?: RequestInit) =>
      worker.fetch(new Request(input, init) as Parameters<typeof worker.fetch>[0], e, createExecutionContext());
    const clientId = await registerClient(fetcher);
    const { challenge } = await pkce();
    const consent = await openConsent(clientId, challenge, fetcher);
    expect(consent.html).not.toContain('name="dev_sub"');
    const toApple = await submitConsent(consent.url, cookieHeader(consent.res), { handle: consent.handle, decision: 'approve' }, fetcher);
    expect(toApple.status).toBe(302);
    const appleUrl = new URL(toApple.headers.get('Location')!);
    expect(appleUrl.origin).toBe('https://appleid.apple.com');
    return { fetcher, state: appleUrl.searchParams.get('state')!, cookie: cookieHeader(consent.res, toApple) };
  }

  it('completes authorization for the Apple user', async () => {
    const e = await appleEnv();
    const exchange = vi.spyOn(appleWeb, 'exchangeCode').mockResolvedValue('fake.id.token');
    const verify = vi.spyOn(appleWeb, 'verifyIdToken').mockResolvedValue({ sub: 'apple-web-sub-1' });
    const { fetcher, state, cookie } = await startAppleSignIn(e);
    const res = await fetcher(`${BASE()}/oauth/apple/callback?code=apple-code&state=${encodeURIComponent(state)}`, { headers: { Cookie: cookie }, redirect: 'manual' });
    expect(res.status).toBe(302);
    const location = new URL(res.headers.get('Location')!);
    expect(`${location.origin}${location.pathname}`).toBe(REDIRECT);
    expect(location.searchParams.get('code')).toBeTruthy();
    expect(location.searchParams.get('state')).toBe('st-123');
    expect(exchange).toHaveBeenCalledWith(expect.anything(), 'apple-code');
    expect(verify).toHaveBeenCalledWith('fake.id.token', 'au.eddy.web');
    expect(await env.DB.prepare('SELECT id FROM users WHERE apple_sub = ?').bind('apple-web-sub-1').first()).not.toBeNull();
  });

  it('returns access_denied to the client when the user cancels at Apple', async () => {
    const e = await appleEnv();
    const { fetcher, state, cookie } = await startAppleSignIn(e);
    const res = await fetcher(`${BASE()}/oauth/apple/callback?error=user_cancelled_authorize&state=${encodeURIComponent(state)}`, { headers: { Cookie: cookie }, redirect: 'manual' });
    expect(res.status).toBe(302);
    expect(new URL(res.headers.get('Location')!).searchParams.get('error')).toBe('access_denied');
  });

  it('refuses a callback without the binding cookie', async () => {
    const e = await appleEnv();
    const { fetcher, state } = await startAppleSignIn(e);
    const res = await fetcher(`${BASE()}/oauth/apple/callback?code=x&state=${encodeURIComponent(state)}`);
    expect(res.status).toBe(400);
  });

  it('shows an error page when Apple rejects the code', async () => {
    const e = await appleEnv();
    vi.spyOn(appleWeb, 'exchangeCode').mockRejectedValue(new ApiError(502, 'upstream_error', 'Apple token exchange failed (400)'));
    const { fetcher, state, cookie } = await startAppleSignIn(e);
    const res = await fetcher(`${BASE()}/oauth/apple/callback?code=bad&state=${encodeURIComponent(state)}`, { headers: { Cookie: cookie } });
    expect(res.status).toBe(502);
    expect(await res.text()).toContain('Apple token exchange failed (400)');
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm --filter backend exec vitest run test/apple-web.test.ts`
Expected: FAIL with "does not provide an export named 'createAppleClientSecret'".

- [ ] **Step 3: Append the client secret, code exchange and seam to `apple-web.ts`**

```ts
// append to backend/src/oauth/apple-web.ts
import { verifyAppleIdentityToken } from '../auth/apple';
import { ApiError } from '../lib/errors';

export const APPLE_TOKEN_URL = 'https://appleid.apple.com/auth/token';
const CLIENT_SECRET_TTL_S = 300;

function b64url(bytes: ArrayBuffer | Uint8Array): string {
  const arr = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  let s = '';
  for (const b of arr) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function b64urlJson(value: unknown): string {
  return b64url(new TextEncoder().encode(JSON.stringify(value)));
}

/** Accepts a .p8 PEM with real or escaped ("\n") newlines, as stored in a Worker secret. */
function pemToPkcs8(pem: string): ArrayBuffer {
  const body = pem.replace(/\\n/g, '\n').replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s+/g, '');
  const bin = atob(body);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out.buffer;
}

/** Apple's client_secret: an ES256 JWT signed with the Sign in with Apple key (WebCrypto signatures are already JOSE r||s). */
export async function createAppleClientSecret(o: { teamId: string; keyId: string; clientId: string; privateKeyPem: string; now: number }): Promise<string> {
  const iat = Math.floor(o.now / 1000);
  const input = `${b64urlJson({ alg: 'ES256', kid: o.keyId, typ: 'JWT' })}.${b64urlJson({
    iss: o.teamId, iat, exp: iat + CLIENT_SECRET_TTL_S, aud: 'https://appleid.apple.com', sub: o.clientId,
  })}`;
  const key = await crypto.subtle.importKey('pkcs8', pemToPkcs8(o.privateKeyPem), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const signature = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(input));
  return `${input}.${b64url(signature)}`;
}

export async function exchangeAppleCode(o: {
  code: string; clientId: string; clientSecret: string; redirectUri: string; fetchFn?: typeof fetch;
}): Promise<string> {
  const res = await (o.fetchFn ?? fetch)(APPLE_TOKEN_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
    body: new URLSearchParams({
      client_id: o.clientId, client_secret: o.clientSecret, code: o.code, grant_type: 'authorization_code', redirect_uri: o.redirectUri,
    }).toString(),
  });
  if (!res.ok) throw new ApiError(502, 'upstream_error', `Apple token exchange failed (${res.status})`);
  const body = (await res.json()) as { id_token?: string };
  if (!body.id_token) throw new ApiError(502, 'upstream_error', 'Apple token response had no id_token');
  return body.id_token;
}

/** The two network steps of the callback, kept on an object so tests can replace them. */
export const appleWeb = {
  async exchangeCode(env: Env, code: string): Promise<string> {
    const clientSecret = await createAppleClientSecret({
      teamId: env.APPLE_TEAM_ID ?? '', keyId: env.APPLE_KEY_ID ?? '', clientId: env.APPLE_SERVICES_ID,
      privateKeyPem: env.APPLE_PRIVATE_KEY ?? '', now: Date.now(),
    });
    return exchangeAppleCode({ code, clientId: env.APPLE_SERVICES_ID, clientSecret, redirectUri: `${env.PUBLIC_BASE_URL}/oauth/apple/callback` });
  },
  verifyIdToken(idToken: string, audience: string): Promise<{ sub: string; email?: string }> {
    return verifyAppleIdentityToken(idToken, audience);
  },
};
```

(Move the two new `import` lines to the top of the file.)

- [ ] **Step 4: Add the callback route**

In `backend/src/oauth/routes.ts`, change the imports to:

```ts
import { AuthorizationError, authorizationErrorRedirect, CimdFetchError, type AuthRequest } from '@cloudflare/workers-oauth-provider';
import { ApiError } from '../lib/errors';
import { appleWeb, appleWebConfigured, buildAppleAuthorizeUrl } from './apple-web';
```

and append:

```ts
oauthRoutes.get('/apple/callback', async (c) => {
  let resumed: Awaited<ReturnType<typeof c.env.OAUTH_PROVIDER.finishUpstream>>;
  try {
    resumed = await c.env.OAUTH_PROVIDER.finishUpstream(c.req.raw);
  } catch (e) {
    return renderOAuthError(e);
  }
  const { request, headers } = resumed;
  const url = new URL(c.req.url);
  const code = url.searchParams.get('code');
  if (url.searchParams.get('error') || !code) {
    return redirectWith(headers, authorizationErrorRedirect(request, 'access_denied', 'Sign in with Apple was cancelled'));
  }
  try {
    const idToken = await appleWeb.exchangeCode(c.env, code);
    const { sub, email } = await appleWeb.verifyIdToken(idToken, c.env.APPLE_SERVICES_ID);
    const userId = await findOrCreateUserByAppleSub(c.env.DB, sub, email ?? null);
    return await completeFor(c.env, request, userId, 'apple', headers);
  } catch (e) {
    if (e instanceof ApiError) {
      return htmlResponse(messagePage('Sign in with Apple failed', `${e.message}. Close this window and try connecting again.`), e.status >= 500 ? 502 : 401);
    }
    throw e;
  }
});
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `pnpm --filter backend exec vitest run test/apple-web.test.ts test/oauth-flow.test.ts`
Expected: PASS (7 + 6 tests).

- [ ] **Step 6: Commit**

```bash
git add backend/src/oauth/apple-web.ts backend/src/oauth/routes.ts backend/test/apple-web.test.ts
git commit -m "feat(oauth): sign in with Apple on the web for claude.ai connectors"
```

---

### Task 20: iOS `PlannedWorkout` model and sync

**Files:**
- Create: `ios/Eddy/Core/Sync/JSONValue+Bridging.swift`, `ios/Eddy/Core/Models/PlannedWorkout.swift`
- Modify: `ios/Eddy/Core/Sync/SyncRegistry.swift`, the `ModelContainer` model list (find it with `grep -rn "ModelContainer(" ios/Eddy`)
- Test: `ios/EddyTests/PlannedWorkoutSyncTests.swift`

**Interfaces:**
- Consumes: M1 `JSONValue` (`Codable`), `SyncRecord`, `SyncRegistry`, `TemplateDoc`.
- Produces:
  - `JSONValue.bridged(_:)`, `JSONValue.bridged(rawJSON:)`, `JSONValue.bridgedNull`, `JSONValue.bridgedDecode(_:)`, `JSONValue.bridgedData`
  - `enum PlannedWorkoutStatus: String { planned, started, done, skipped }`
  - `struct PlanWarning: Codable, Hashable, Sendable { code, muscleId?, exerciseId?, message }`
  - `@Model final class PlannedWorkout: SyncRecord` with `id, date, name, status, createdBy, rationale, equipmentProfileId, variantGroup, docData, engineWarningsData, createdAt, updatedAt, deletedAt, serverSeq, needsSync`, plus computed `statusValue`, `warnings`, `templateDoc`
  - `enum PlannedWorkoutRowError: Error { case missing(String) }`

- [ ] **Step 1: Write the failing test**

```swift
// ios/EddyTests/PlannedWorkoutSyncTests.swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct PlannedWorkoutSyncTests {
    let container: ModelContainer
    let context: ModelContext

    init() throws {
        container = try ModelContainer(for: PlannedWorkout.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    static let docJSON = #"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"t-bench","sets":[{"type":"normal","reps_min":6,"reps_max":10,"rir_target":2}]}]}]}"#
    static let warningsJSON = #"[{"code":"under_recovered","muscle_id":"chest","message":"chest projected 70% recovered"}]"#
    static let profileId = "0192aaaa-0000-7000-8000-000000000001"

    func row(id: UUID, updatedAt: String, status: String = "planned", deletedAt: String? = nil) -> [String: JSONValue] {
        [
            "id": .bridged(id.uuidString.lowercased()),
            "date": .bridged("2026-10-01"),
            "name": .bridged("Push A"),
            "status": .bridged(status),
            "created_by": .bridged("claude"),
            "rationale": .bridged("Chest is fresh."),
            "equipment_profile_id": .bridged(Self.profileId),
            "variant_group": .bridged("2026-10-01"),
            "doc": .bridged(rawJSON: Data(Self.docJSON.utf8)),
            "engine_warnings": .bridged(rawJSON: Data(Self.warningsJSON.utf8)),
            "created_at": .bridged("2026-09-30T20:00:00.000Z"),
            "updated_at": .bridged(updatedAt),
            "deleted_at": .bridged(deletedAt),
            "server_seq": .bridged(42),
        ]
    }

    func fetchAll() throws -> [PlannedWorkout] { try context.fetch(FetchDescriptor<PlannedWorkout>()) }

    func canonical(_ value: JSONValue?) throws -> String {
        let object = try JSONSerialization.jsonObject(with: value?.bridgedData ?? Data("null".utf8), options: [.fragmentsAllowed])
        return String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .fragmentsAllowed]), as: UTF8.self)
    }

    @Test func appliesAServerRow() throws {
        let id = UUID()
        try PlannedWorkout.apply(row: row(id: id, updatedAt: "2026-09-30T21:00:00.000Z"), in: context)
        let plan = try #require(try fetchAll().first)
        #expect(plan.id == id)
        #expect(plan.name == "Push A")
        #expect(plan.statusValue == .planned)
        #expect(plan.createdBy == "claude")
        #expect(plan.rationale == "Chest is fresh.")
        #expect(plan.equipmentProfileId == UUID(uuidString: Self.profileId))
        #expect(plan.variantGroup == "2026-10-01")
        #expect(plan.serverSeq == 42)
        #expect(plan.needsSync == false)
        #expect(plan.warnings == [PlanWarning(code: "under_recovered", muscleId: "chest", exerciseId: nil, message: "chest projected 70% recovered")])
        #expect(plan.templateDoc != nil)
    }

    @Test func updatesFromANewerRowButKeepsNewerLocalEdits() throws {
        let id = UUID()
        try PlannedWorkout.apply(row: row(id: id, updatedAt: "2026-09-30T21:00:00.000Z"), in: context)
        try PlannedWorkout.apply(row: row(id: id, updatedAt: "2026-09-30T22:00:00.000Z", status: "skipped"), in: context)
        #expect(try fetchAll().first?.statusValue == .skipped)

        let plan = try #require(try fetchAll().first)
        plan.statusValue = .started
        plan.touch()
        plan.updatedAt = .distantFuture // a local edit newer than anything the server sends
        try PlannedWorkout.apply(row: row(id: id, updatedAt: "2026-09-30T22:30:00.000Z", status: "planned"), in: context)
        #expect(plan.statusValue == .started)
        #expect(plan.needsSync)
        #expect(try fetchAll().count == 1)
    }

    @Test func appliesTombstones() throws {
        let id = UUID()
        try PlannedWorkout.apply(row: row(id: id, updatedAt: "2026-09-30T21:00:00.000Z", deletedAt: "2026-09-30T21:00:00.000Z"), in: context)
        #expect(try fetchAll().first?.deletedAt != nil)
    }

    @Test func roundTripsThroughToRow() throws {
        let id = UUID()
        let original = row(id: id, updatedAt: "2026-09-30T21:00:00.000Z")
        try PlannedWorkout.apply(row: original, in: context)
        let out = try #require(try fetchAll().first).toRow()
        for key in ["id", "date", "name", "status", "created_by", "rationale", "equipment_profile_id", "variant_group", "doc", "engine_warnings", "created_at", "updated_at", "deleted_at"] {
            #expect(try canonical(out[key]) == canonical(original[key]), "\(key)")
        }
    }

    @Test func rejectsRowsWithoutId() {
        var bad = row(id: UUID(), updatedAt: "2026-09-30T21:00:00.000Z")
        bad["id"] = .bridgedNull
        #expect(throws: PlannedWorkoutRowError.missing("id")) { try PlannedWorkout.apply(row: bad, in: context) }
    }

    @Test func isRegisteredForSync() {
        #expect(SyncRegistry.types.contains { $0 == PlannedWorkout.self })
        #expect(PlannedWorkout.tableName == "planned_workouts")
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run:

```bash
xcodegen generate --spec ios/project.yml
xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2' -only-testing:EddyTests/PlannedWorkoutSyncTests
```

Expected: FAIL to compile with "cannot find 'PlannedWorkout' in scope".

- [ ] **Step 3: Add the JSONValue bridging helpers**

```swift
// ios/Eddy/Core/Sync/JSONValue+Bridging.swift
import Foundation

/// Converts between Swift values and `JSONValue` through JSON encoding, so this code needs only `JSONValue: Codable`.
extension JSONValue {
    static func bridged<T: Encodable>(_ value: T) -> JSONValue {
        guard let data = try? JSONEncoder().encode(value) else { return bridgedNull }
        return bridged(rawJSON: data)
    }

    static func bridged(rawJSON data: Data) -> JSONValue {
        (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? bridgedNull
    }

    static var bridgedNull: JSONValue {
        // A JSON null always decodes into JSONValue.
        try! JSONDecoder().decode(JSONValue.self, from: Data("null".utf8)) // swiftlint:disable:this force_try
    }

    func bridgedDecode<T: Decodable>(_ type: T.Type) -> T? {
        try? JSONDecoder().decode(T.self, from: bridgedData)
    }

    var bridgedData: Data {
        (try? JSONEncoder().encode(self)) ?? Data("null".utf8)
    }
}
```

- [ ] **Step 4: Add the model**

```swift
// ios/Eddy/Core/Models/PlannedWorkout.swift
import Foundation
import SwiftData

enum PlannedWorkoutStatus: String, Codable, Sendable, CaseIterable {
    case planned, started, done, skipped
}

/// One engine warning stored with a plan (`planned_workouts.engine_warnings`).
struct PlanWarning: Codable, Hashable, Sendable {
    let code: String
    let muscleId: String?
    let exerciseId: String?
    let message: String

    enum CodingKeys: String, CodingKey {
        case code, message
        case muscleId = "muscle_id"
        case exerciseId = "exercise_id"
    }
}

enum PlannedWorkoutRowError: Error, Equatable {
    case missing(String)
}

@Model
final class PlannedWorkout {
    @Attribute(.unique) var id: UUID
    /// Local date, YYYY-MM-DD.
    var date: String
    var name: String
    var status: String
    var createdBy: String
    var rationale: String?
    var equipmentProfileId: UUID?
    var variantGroup: String?
    /// TemplateDoc JSON, exactly as synced.
    var docData: Data
    /// [PlanWarning] JSON, exactly as synced.
    var engineWarningsData: Data
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    var needsSync: Bool

    init(
        id: UUID, date: String, name: String, status: PlannedWorkoutStatus = .planned, createdBy: String = "user",
        rationale: String? = nil, equipmentProfileId: UUID? = nil, variantGroup: String? = nil,
        docData: Data, engineWarningsData: Data = Data("[]".utf8), createdAt: Date = .now, updatedAt: Date = .now
    ) {
        self.id = id
        self.date = date
        self.name = name
        self.status = status.rawValue
        self.createdBy = createdBy
        self.rationale = rationale
        self.equipmentProfileId = equipmentProfileId
        self.variantGroup = variantGroup
        self.docData = docData
        self.engineWarningsData = engineWarningsData
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = false
    }

    var statusValue: PlannedWorkoutStatus {
        get { PlannedWorkoutStatus(rawValue: status) ?? .planned }
        set { status = newValue.rawValue }
    }

    var warnings: [PlanWarning] {
        (try? JSONDecoder().decode([PlanWarning].self, from: engineWarningsData)) ?? []
    }

    var templateDoc: TemplateDoc? {
        try? JSONDecoder().decode(TemplateDoc.self, from: docData)
    }
}

private enum WireDate {
    static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    static func format(_ date: Date) -> String { date.formatted(fractional) }
    static func parse(_ string: String) -> Date? {
        (try? fractional.parse(string)) ?? (try? Date.ISO8601FormatStyle().parse(string))
    }
}

extension PlannedWorkout: SyncRecord {
    static var tableName: String { "planned_workouts" }

    func toRow() -> [String: JSONValue] {
        [
            "id": .bridged(id.uuidString.lowercased()),
            "date": .bridged(date),
            "name": .bridged(name),
            "status": .bridged(status),
            "created_by": .bridged(createdBy),
            "rationale": .bridged(rationale),
            "equipment_profile_id": .bridged(equipmentProfileId?.uuidString.lowercased()),
            "variant_group": .bridged(variantGroup),
            "doc": .bridged(rawJSON: docData),
            "engine_warnings": .bridged(rawJSON: engineWarningsData),
            "created_at": .bridged(WireDate.format(createdAt)),
            "updated_at": .bridged(WireDate.format(updatedAt)),
            "deleted_at": .bridged(deletedAt.map(WireDate.format)),
        ]
    }

    static func apply(row: [String: JSONValue], in context: ModelContext) throws {
        func string(_ key: String) -> String? { row[key]?.bridgedDecode(String.self) }

        guard let idString = string("id"), let id = UUID(uuidString: idString) else { throw PlannedWorkoutRowError.missing("id") }
        guard let updatedAt = string("updated_at").flatMap(WireDate.parse) else { throw PlannedWorkoutRowError.missing("updated_at") }

        var descriptor = FetchDescriptor<PlannedWorkout>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        let existing = try context.fetch(descriptor).first
        if let existing, existing.updatedAt > updatedAt { return } // last writer wins; a newer local edit stays

        let docData = row["doc"]?.bridgedData ?? Data("null".utf8)
        let plan: PlannedWorkout
        if let existing {
            plan = existing
        } else {
            plan = PlannedWorkout(
                id: id, date: string("date") ?? "", name: string("name") ?? "", docData: docData,
                createdAt: string("created_at").flatMap(WireDate.parse) ?? updatedAt, updatedAt: updatedAt
            )
            context.insert(plan)
        }
        plan.date = string("date") ?? plan.date
        plan.name = string("name") ?? plan.name
        plan.status = string("status") ?? plan.status
        plan.createdBy = string("created_by") ?? plan.createdBy
        plan.rationale = string("rationale")
        plan.equipmentProfileId = string("equipment_profile_id").flatMap(UUID.init(uuidString:))
        plan.variantGroup = string("variant_group")
        plan.docData = docData
        plan.engineWarningsData = row["engine_warnings"]?.bridgedData ?? Data("[]".utf8)
        plan.updatedAt = updatedAt
        plan.deletedAt = string("deleted_at").flatMap(WireDate.parse)
        plan.serverSeq = row["server_seq"]?.bridgedDecode(Int.self) ?? plan.serverSeq
        plan.needsSync = false
    }
}
```

- [ ] **Step 5: Register the model**

In `ios/Eddy/Core/Sync/SyncRegistry.swift`, append `PlannedWorkout.self` to the `types` array literal.

Find where the app builds its `ModelContainer`:

Run: `grep -rn "ModelContainer(" ios/Eddy`
Expected: one or more lines (for example in `App/EddyApp.swift`) that list the model types. Add `PlannedWorkout.self` to that list.

- [ ] **Step 6: Run the test to verify it passes**

Run: `xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2' -only-testing:EddyTests/PlannedWorkoutSyncTests`
Expected: `** TEST SUCCEEDED **` (6 tests).

- [ ] **Step 7: Commit**

```bash
git add ios/Eddy/Core/Sync/JSONValue+Bridging.swift ios/Eddy/Core/Models/PlannedWorkout.swift ios/Eddy/Core/Sync/SyncRegistry.swift ios/Eddy/App ios/EddyTests/PlannedWorkoutSyncTests.swift
git commit -m "feat(ios): sync planned workouts"
```

---

### Task 21: iOS API keys in Settings

**Files:**
- Create: `ios/Eddy/Core/API/APIKeysService.swift`, `ios/Eddy/Features/Settings/APIKeysViewModel.swift`, `ios/Eddy/Features/Settings/APIKeysView.swift`
- Modify: `ios/Eddy/Features/Settings/SettingsView.swift`
- Test: `ios/EddyTests/APIKeysViewModelTests.swift`

**Interfaces:**
- Consumes: M1 `APIClient.data(method:path:body:)`; `GET/POST /v1/api-keys`, `DELETE /v1/api-keys/:id` (Task 6).
- Produces: `APIKeySummary`, `CreatedAPIKey`, `protocol APIKeysService`, `LiveAPIKeysService(client:)`, `@MainActor @Observable APIKeysViewModel`, `APIKeysView(service:)`.

- [ ] **Step 1: Write the failing test**

```swift
// ios/EddyTests/APIKeysViewModelTests.swift
import Foundation
import Testing
@testable import Eddy

actor MockAPIKeysService: APIKeysService {
    var keys: [APIKeySummary] = []
    var failNextCall = false
    private(set) var revokedIds: [String] = []

    func setFailNextCall(_ value: Bool) { failNextCall = value }

    private func maybeFail() throws {
        if failNextCall { failNextCall = false; throw URLError(.notConnectedToInternet) }
    }

    func list() async throws -> [APIKeySummary] { try maybeFail(); return keys }

    func create(name: String) async throws -> CreatedAPIKey {
        try maybeFail()
        let id = "key-\(keys.count + 1)"
        keys.insert(APIKeySummary(id: id, name: name, prefix: "eddy_AbCdEfG", createdAt: "2026-10-01T00:00:00.000Z", lastUsedAt: nil, revokedAt: nil), at: 0)
        return CreatedAPIKey(id: id, name: name, prefix: "eddy_AbCdEfG", key: "eddy_AbCdEfG\(String(repeating: "x", count: 36))", createdAt: "2026-10-01T00:00:00.000Z")
    }

    func revoke(id: String) async throws {
        try maybeFail()
        revokedIds.append(id)
        keys = keys.map { $0.id == id ? APIKeySummary(id: $0.id, name: $0.name, prefix: $0.prefix, createdAt: $0.createdAt, lastUsedAt: $0.lastUsedAt, revokedAt: "2026-10-02T00:00:00.000Z") : $0 }
    }
}

@MainActor
struct APIKeysViewModelTests {
    @Test func createsAKeyAndShowsItOnce() async {
        let service = MockAPIKeysService()
        let model = APIKeysViewModel(service: service)
        await model.create(name: "  Claude Code  ")
        #expect(model.newKey?.name == "Claude Code")
        #expect(model.newKey?.key.hasPrefix("eddy_") == true)
        #expect(model.activeKeys.map(\.name) == ["Claude Code"])
        model.dismissNewKey()
        #expect(model.newKey == nil)
    }

    @Test func rejectsBlankNames() async {
        let model = APIKeysViewModel(service: MockAPIKeysService())
        await model.create(name: "   ")
        #expect(model.newKey == nil)
        #expect(model.errorMessage?.contains("name") == true)
    }

    @Test func revokingMovesTheKeyToRevoked() async throws {
        let service = MockAPIKeysService()
        let model = APIKeysViewModel(service: service)
        await model.create(name: "Routine")
        let key = try #require(model.activeKeys.first)
        await model.revoke(key)
        #expect(model.activeKeys.isEmpty)
        #expect(model.revokedKeys.map(\.id) == [key.id])
        #expect(await service.revokedIds == [key.id])
    }

    @Test func surfacesLoadErrors() async {
        let service = MockAPIKeysService()
        await service.setFailNextCall(true)
        let model = APIKeysViewModel(service: service)
        await model.load()
        #expect(model.errorMessage?.hasPrefix("Couldn't load API keys.") == true)
        #expect(model.isLoading == false)
    }

    @Test func decodesServerJSON() throws {
        let json = #"{"api_keys":[{"id":"k1","name":"CLI","prefix":"eddy_AbCdEfG","created_at":"2026-10-01T00:00:00.000Z","last_used_at":null,"revoked_at":null}]}"#
        let decoded = try JSONDecoder().decode(APIKeyListResponse.self, from: Data(json.utf8))
        #expect(decoded.apiKeys.first?.isRevoked == false)
        let created = try JSONDecoder().decode(CreatedAPIKey.self, from: Data(#"{"id":"k1","name":"CLI","prefix":"eddy_AbCdEfG","key":"eddy_secret","created_at":"2026-10-01T00:00:00.000Z","last_used_at":null,"revoked_at":null}"#.utf8))
        #expect(created.key == "eddy_secret")
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `xcodegen generate --spec ios/project.yml && xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2' -only-testing:EddyTests/APIKeysViewModelTests`
Expected: FAIL to compile with "cannot find type 'APIKeysService' in scope".

- [ ] **Step 3: Implement the service**

```swift
// ios/Eddy/Core/API/APIKeysService.swift
import Foundation

struct APIKeySummary: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let prefix: String
    let createdAt: String
    let lastUsedAt: String?
    let revokedAt: String?

    var isRevoked: Bool { revokedAt != nil }

    enum CodingKeys: String, CodingKey {
        case id, name, prefix
        case createdAt = "created_at"
        case lastUsedAt = "last_used_at"
        case revokedAt = "revoked_at"
    }
}

/// Returned once by POST /v1/api-keys. `key` is never shown again.
struct CreatedAPIKey: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let prefix: String
    let key: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, name, prefix, key
        case createdAt = "created_at"
    }
}

struct APIKeyListResponse: Decodable, Sendable {
    let apiKeys: [APIKeySummary]
    enum CodingKeys: String, CodingKey { case apiKeys = "api_keys" }
}

protocol APIKeysService: Sendable {
    func list() async throws -> [APIKeySummary]
    func create(name: String) async throws -> CreatedAPIKey
    func revoke(id: String) async throws
}

/// The only file that depends on M1's APIClient surface for M4.
struct LiveAPIKeysService: APIKeysService {
    let client: APIClient

    func list() async throws -> [APIKeySummary] {
        let data = try await client.data(method: "GET", path: "/v1/api-keys", body: nil)
        return try JSONDecoder().decode(APIKeyListResponse.self, from: data).apiKeys
    }

    func create(name: String) async throws -> CreatedAPIKey {
        let body = try JSONEncoder().encode(["name": name])
        let data = try await client.data(method: "POST", path: "/v1/api-keys", body: body)
        return try JSONDecoder().decode(CreatedAPIKey.self, from: data)
    }

    func revoke(id: String) async throws {
        _ = try await client.data(method: "DELETE", path: "/v1/api-keys/\(id)", body: nil)
    }
}
```

- [ ] **Step 4: Implement the view model**

```swift
// ios/Eddy/Features/Settings/APIKeysViewModel.swift
import Foundation
import Observation

@MainActor
@Observable
final class APIKeysViewModel {
    private(set) var keys: [APIKeySummary] = []
    private(set) var isLoading = false
    var errorMessage: String?
    /// The plaintext of a key that was just created. The UI shows it once, then clears it.
    var newKey: CreatedAPIKey?

    private let service: any APIKeysService

    init(service: any APIKeysService) {
        self.service = service
    }

    var activeKeys: [APIKeySummary] { keys.filter { !$0.isRevoked } }
    var revokedKeys: [APIKeySummary] { keys.filter(\.isRevoked) }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            keys = try await service.list()
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't load API keys. \(error.localizedDescription)"
        }
    }

    func create(name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 60 else {
            errorMessage = "Give the key a name of up to 60 characters, for example \"Claude Code\"."
            return
        }
        do {
            newKey = try await service.create(name: trimmed)
            await load()
        } catch {
            errorMessage = "Couldn't create the key. \(error.localizedDescription)"
        }
    }

    func revoke(_ key: APIKeySummary) async {
        do {
            try await service.revoke(id: key.id)
            await load()
        } catch {
            errorMessage = "Couldn't revoke \(key.name). \(error.localizedDescription)"
        }
    }

    func dismissNewKey() {
        newKey = nil
    }
}
```

- [ ] **Step 5: Implement the view**

```swift
// ios/Eddy/Features/Settings/APIKeysView.swift
import SwiftUI
import UIKit

struct APIKeysView: View {
    @State private var model: APIKeysViewModel
    @State private var isNaming = false
    @State private var newName = "Claude Code"
    @State private var pendingRevoke: APIKeySummary?

    init(service: any APIKeysService) {
        _model = State(initialValue: APIKeysViewModel(service: service))
    }

    var body: some View {
        List {
            Section {
                Text("Claude Code and scheduled routines use API keys to reach Eddy's MCP server at https://api.eddy.au/mcp. A key can read and change your training data. Revoke any key you no longer use. For claude.ai, add Eddy as a connector instead; it signs in with Apple.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Active") {
                if model.activeKeys.isEmpty {
                    Text("No active keys").foregroundStyle(.secondary)
                }
                ForEach(model.activeKeys) { key in
                    APIKeyRow(key: key)
                        .swipeActions {
                            Button("Revoke", role: .destructive) { pendingRevoke = key }
                        }
                }
            }
            if !model.revokedKeys.isEmpty {
                Section("Revoked") {
                    ForEach(model.revokedKeys) { APIKeyRow(key: $0) }
                }
            }
        }
        .navigationTitle("Claude & API keys")
        .toolbar {
            Button { isNaming = true } label: { Label("New key", systemImage: "plus") }
        }
        .overlay { if model.isLoading && model.keys.isEmpty { ProgressView() } }
        .task { await model.load() }
        .refreshable { await model.load() }
        .alert("New API key", isPresented: $isNaming) {
            TextField("Name", text: $newName)
            Button("Create") { Task { await model.create(name: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Name the key after where you'll use it.")
        }
        .confirmationDialog(
            "Revoke this key?",
            isPresented: Binding(get: { pendingRevoke != nil }, set: { if !$0 { pendingRevoke = nil } }),
            presenting: pendingRevoke
        ) { key in
            Button("Revoke \(key.name)", role: .destructive) { Task { await model.revoke(key) } }
        } message: { key in
            Text("Anything using \(key.prefix)… stops working immediately.")
        }
        .sheet(item: Binding(get: { model.newKey }, set: { if $0 == nil { model.dismissNewKey() } })) { key in
            NewAPIKeySheet(key: key) { model.dismissNewKey() }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

private struct APIKeyRow: View {
    let key: APIKeySummary

    private static func display(_ iso: String?) -> String? {
        guard let iso, let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(iso) else { return nil }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(key.name).font(.headline)
            Text("\(key.prefix)…").font(.caption.monospaced()).foregroundStyle(.secondary)
            Group {
                if let revoked = Self.display(key.revokedAt) {
                    Text("Revoked \(revoked)")
                } else if let used = Self.display(key.lastUsedAt) {
                    Text("Last used \(used)")
                } else {
                    Text("Never used")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

private struct NewAPIKeySheet: View {
    let key: CreatedAPIKey
    let onDone: () -> Void

    private var command: String {
        #"claude mcp add --transport http eddy https://api.eddy.au/mcp --header "Authorization: Bearer \#(key.key)""#
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(key.key)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                    Button("Copy key", systemImage: "doc.on.doc") { UIPasteboard.general.string = key.key }
                } footer: {
                    Text("This is the only time Eddy shows this key. Store it in your password manager or Claude Code config now.")
                }
                Section("Add to Claude Code") {
                    Text(command)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    Button("Copy command", systemImage: "terminal") { UIPasteboard.general.string = command }
                }
            }
            .navigationTitle(key.name)
            .toolbar { Button("Done", action: onDone) }
        }
        .interactiveDismissDisabled()
    }
}
```

- [ ] **Step 6: Link it from Settings**

In `ios/Eddy/Features/Settings/SettingsView.swift`, add `@Environment(AppModel.self) private var app` to the view if it is not already there, and add this row to the `List` next to the other account rows:

```swift
NavigationLink {
    APIKeysView(service: LiveAPIKeysService(client: app.apiClient))
} label: {
    Label("Claude & API keys", systemImage: "key")
}
```

- [ ] **Step 7: Run the test to verify it passes**

Run: `xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2' -only-testing:EddyTests/APIKeysViewModelTests`
Expected: `** TEST SUCCEEDED **` (5 tests).

- [ ] **Step 8: Commit**

```bash
git add ios/Eddy/Core/API/APIKeysService.swift ios/Eddy/Features/Settings ios/EddyTests/APIKeysViewModelTests.swift
git commit -m "feat(ios): manage Claude API keys in Settings"
```

---

### Task 22: iOS Today logic: plan grouping, set summaries, start and skip

**Files:**
- Create: `ios/Eddy/Features/Today/PlanDocSummary.swift`, `ios/Eddy/Features/Today/TodayPlanner.swift`, `ios/Eddy/Features/Today/TodayActions.swift`, `ios/Eddy/Features/Today/AppModel+Today.swift`
- Test: `ios/EddyTests/TodayPlannerTests.swift`, `ios/EddyTests/TodayActionsTests.swift`

**Interfaces:**
- Consumes: `PlannedWorkout` (Task 20); M1 `AppModel.startWorkout(name:template:routineId:)`, `AppModel.syncNow()`, `Workout.plannedWorkoutId`, `Workout.equipmentProfileId`, `SyncRecord.touch()`.
- Produces:
  - `PlanDocSummary` (`blocks[].items[].sets[]`, `SetSpec.label`, `Item.setLines`, `static decode(_:)`)
  - `struct PlanGroup: Identifiable { id: String; variants: [PlannedWorkout] }`, `struct PlanDay: Identifiable { date: String; groups: [PlanGroup] }`
  - `TodayPlanner.localDateString(_:timeZone:)`, `.addDays(_:_:)`, `.groups(on:from:)`, `.defaultVariant(in:preferredProfileId:)`, `.upcoming(from:days:plans:)`, `.displayTitle(for:)`
  - `PlanStatusReconciler.reconcile(plans:finishedPlanIds:) -> Int`
  - `@MainActor protocol TodayWorkoutHost { startPlannedWorkout(name:template:plannedWorkoutId:equipmentProfileId:) throws; syncSoon() }`, `TodayActionError`, `TodayActions(host:)` with `start(_:)`, `skip(_:)`, `restore(_:)`
  - `extension AppModel: TodayWorkoutHost`

- [ ] **Step 1: Write the failing tests**

```swift
// ios/EddyTests/TodayPlannerTests.swift
import Foundation
import Testing
@testable import Eddy

private let doc = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"t-bench","sets":[{"type":"normal","reps_min":6,"reps_max":10,"weight_kg":60,"rir_target":2}]}]}]}"#.utf8)

@MainActor
private func plan(_ date: String, group: String? = nil, profile: UUID? = nil, status: PlannedWorkoutStatus = .planned, created: TimeInterval = 0) -> PlannedWorkout {
    PlannedWorkout(id: UUID(), date: date, name: "P", status: status, variantGroup: group, docData: doc,
                   createdAt: Date(timeIntervalSince1970: created), updatedAt: Date(timeIntervalSince1970: created))
        .with { $0.equipmentProfileId = profile }
}

private extension PlannedWorkout {
    func with(_ change: (PlannedWorkout) -> Void) -> PlannedWorkout { change(self); return self }
}

@MainActor
struct TodayPlannerTests {
    @Test func localDateUsesTheUserTimezone() {
        let instant = Date(timeIntervalSince1970: 1_790_802_000) // 2026-09-30T21:00:00Z
        #expect(TodayPlanner.localDateString(instant, timeZone: TimeZone(identifier: "Australia/Sydney")!) == "2026-10-01")
        #expect(TodayPlanner.localDateString(instant, timeZone: TimeZone(identifier: "UTC")!) == "2026-09-30")
    }

    @Test func addsDaysAcrossYearEnd() {
        #expect(TodayPlanner.addDays("2026-12-31", 1) == "2027-01-01")
        #expect(TodayPlanner.addDays("2026-03-01", -1) == "2026-02-28")
    }

    @Test func groupsVariantsAndIgnoresOtherDaysAndDeletedPlans() {
        let gym = plan("2026-10-01", group: "g", created: 1)
        let home = plan("2026-10-01", group: "g", created: 2)
        let extra = plan("2026-10-01", created: 3)
        let deleted = plan("2026-10-01", created: 4).with { $0.deletedAt = .now }
        let tomorrow = plan("2026-10-02", created: 5)
        let groups = TodayPlanner.groups(on: "2026-10-01", from: [extra, home, tomorrow, deleted, gym])
        #expect(groups.count == 2)
        #expect(groups[0].variants.map(\.id) == [gym.id, home.id])
        #expect(groups[1].variants.map(\.id) == [extra.id])
    }

    @Test func defaultVariantPrefersStartedThenProfileThenFirst() {
        let homeId = UUID()
        let gym = plan("2026-10-01", group: "g", profile: UUID(), created: 1)
        let home = plan("2026-10-01", group: "g", profile: homeId, created: 2)
        let group = PlanGroup(id: "g", variants: [gym, home])
        #expect(TodayPlanner.defaultVariant(in: group, preferredProfileId: nil).id == gym.id)
        #expect(TodayPlanner.defaultVariant(in: group, preferredProfileId: homeId).id == home.id)
        gym.statusValue = .started
        #expect(TodayPlanner.defaultVariant(in: group, preferredProfileId: homeId).id == gym.id)
    }

    @Test func upcomingCoversSevenDays() {
        let days = TodayPlanner.upcoming(from: "2026-10-01", days: 7, plans: [plan("2026-10-03")])
        #expect(days.map(\.date) == ["2026-10-01", "2026-10-02", "2026-10-03", "2026-10-04", "2026-10-05", "2026-10-06", "2026-10-07"])
        #expect(days[2].groups.count == 1)
    }

    @Test func summarisesSets() throws {
        let json = #"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"x","sets":[{"type":"warmup","reps_max":8,"weight_kg":40},{"type":"normal","reps_min":6,"reps_max":10,"weight_kg":60,"rir_target":2},{"type":"normal","reps_min":6,"reps_max":10,"weight_kg":60,"rir_target":2},{"type":"normal","hold_s":20,"added_kg":5}]}]}]}"#
        let summary = try #require(PlanDocSummary.decode(Data(json.utf8)))
        #expect(summary.blocks[0].items[0].setLines == ["1 × warm-up · 8 reps · 40 kg", "2 × 6–10 reps · 60 kg · RIR 2", "1 × 20 s hold · +5 kg"])
    }

    @Test func reconcilerMarksFinishedPlansDone() {
        let finished = plan("2026-10-01", status: .started)
        let untouched = plan("2026-10-01")
        let skipped = plan("2026-10-01", status: .skipped)
        let changed = PlanStatusReconciler.reconcile(plans: [finished, untouched, skipped], finishedPlanIds: [finished.id, skipped.id])
        #expect(changed == 1)
        #expect(finished.statusValue == .done)
        #expect(finished.needsSync)
        #expect(untouched.statusValue == .planned)
        #expect(skipped.statusValue == .skipped)
    }
}
```

```swift
// ios/EddyTests/TodayActionsTests.swift
import Foundation
import Testing
@testable import Eddy

@MainActor
final class FakeWorkoutHost: TodayWorkoutHost {
    var started: [(name: String, planId: UUID, profileId: UUID?)] = []
    var syncs = 0
    var failStart = false

    func startPlannedWorkout(name: String, template: TemplateDoc, plannedWorkoutId: UUID, equipmentProfileId: UUID?) throws {
        if failStart { throw URLError(.cancelled) }
        started.append((name, plannedWorkoutId, equipmentProfileId))
    }

    func syncSoon() { syncs += 1 }
}

@MainActor
struct TodayActionsTests {
    let docData = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"t-bench","sets":[{"type":"normal","reps_max":8}]}]}]}"#.utf8)

    func makePlan(status: PlannedWorkoutStatus = .planned, doc: Data? = nil) -> PlannedWorkout {
        let p = PlannedWorkout(id: UUID(), date: "2026-10-01", name: "Push A", status: status, docData: doc ?? docData)
        p.equipmentProfileId = UUID()
        return p
    }

    @Test func startLaunchesAPrefilledWorkoutAndMarksThePlanStarted() throws {
        let host = FakeWorkoutHost()
        let plan = makePlan()
        try TodayActions(host: host).start(plan)
        #expect(host.started.count == 1)
        #expect(host.started[0].name == "Push A")
        #expect(host.started[0].planId == plan.id)
        #expect(host.started[0].profileId == plan.equipmentProfileId)
        #expect(plan.statusValue == .started)
        #expect(plan.needsSync)
        #expect(host.syncs == 1)
    }

    @Test func onlyPlannedPlansCanStart() {
        let host = FakeWorkoutHost()
        #expect(throws: TodayActionError.notStartable(.done)) { try TodayActions(host: host).start(makePlan(status: .done)) }
        #expect(host.started.isEmpty)
    }

    @Test func unreadableDocsDoNotStart() {
        let host = FakeWorkoutHost()
        let plan = makePlan(doc: Data("{}".utf8))
        #expect(throws: TodayActionError.unreadablePlan) { try TodayActions(host: host).start(plan) }
        #expect(plan.statusValue == .planned)
    }

    @Test func failedStartsLeaveThePlanPlanned() {
        let host = FakeWorkoutHost()
        host.failStart = true
        let plan = makePlan()
        #expect(throws: URLError.self) { try TodayActions(host: host).start(plan) }
        #expect(plan.statusValue == .planned)
    }

    @Test func skipAndRestore() throws {
        let host = FakeWorkoutHost()
        let plan = makePlan()
        let actions = TodayActions(host: host)
        try actions.skip(plan)
        #expect(plan.statusValue == .skipped)
        #expect(plan.needsSync)
        actions.restore(plan)
        #expect(plan.statusValue == .planned)
        #expect(host.syncs == 2)
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `xcodegen generate --spec ios/project.yml && xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2' -only-testing:EddyTests/TodayPlannerTests -only-testing:EddyTests/TodayActionsTests`
Expected: FAIL to compile with "cannot find 'TodayPlanner' in scope".

- [ ] **Step 3: Implement `PlanDocSummary.swift`**

```swift
// ios/Eddy/Features/Today/PlanDocSummary.swift
import Foundation

/// A read-only view of a TemplateDoc for display. It decodes the synced JSON directly.
struct PlanDocSummary: Decodable, Sendable {
    struct SetSpec: Decodable, Sendable, Equatable {
        let type: String
        let repsMin: Int?
        let repsMax: Int?
        let weightKg: Double?
        let addedKg: Double?
        let assistKg: Double?
        let holdS: Double?
        let durationS: Double?
        let distanceM: Double?
        let rirTarget: Int?

        enum CodingKeys: String, CodingKey {
            case type
            case repsMin = "reps_min", repsMax = "reps_max", weightKg = "weight_kg", addedKg = "added_kg", assistKg = "assist_kg"
            case holdS = "hold_s", durationS = "duration_s", distanceM = "distance_m", rirTarget = "rir_target"
        }
    }

    struct Item: Decodable, Sendable {
        let exerciseId: String
        let superset: String?
        let notes: String?
        let sets: [SetSpec]

        enum CodingKeys: String, CodingKey {
            case exerciseId = "exercise_id", superset, notes, sets
        }
    }

    struct Block: Decodable, Sendable {
        let kind: String
        let items: [Item]
    }

    let blocks: [Block]

    static func decode(_ data: Data) -> PlanDocSummary? {
        try? JSONDecoder().decode(PlanDocSummary.self, from: data)
    }
}

private func kg(_ value: Double) -> String {
    "\(value.formatted(.number.precision(.fractionLength(0...1)))) kg"
}

extension PlanDocSummary.SetSpec {
    /// For example "6–10 reps · 60 kg · RIR 2" or "warm-up · 8 reps · 40 kg".
    var label: String {
        var parts: [String] = []
        switch type {
        case "warmup": parts.append("warm-up")
        case "drop": parts.append("drop set")
        case "failure": parts.append("to failure")
        case "negative": parts.append("negative")
        default: break
        }
        switch (repsMin, repsMax) {
        case let (min?, max?) where min != max: parts.append("\(min)–\(max) reps")
        case let (reps?, _), let (nil, reps?): parts.append("\(reps) reps")
        default: break
        }
        if let holdS { parts.append("\(Int(holdS)) s hold") }
        if let durationS { parts.append(durationS >= 120 ? "\(Int(durationS / 60)) min" : "\(Int(durationS)) s") }
        if let distanceM { parts.append(distanceM >= 1000 ? "\((distanceM / 1000).formatted(.number.precision(.fractionLength(0...2)))) km" : "\(Int(distanceM)) m") }
        if let weightKg { parts.append(kg(weightKg)) }
        if let addedKg { parts.append("+\(kg(addedKg))") }
        if let assistKg { parts.append("−\(kg(assistKg)) assist") }
        if let rirTarget { parts.append("RIR \(rirTarget)") }
        return parts.isEmpty ? "1 set" : parts.joined(separator: " · ")
    }
}

extension PlanDocSummary.Item {
    /// Consecutive identical sets collapse into one line: "3 × 6–10 reps · 60 kg · RIR 2".
    var setLines: [String] {
        var lines: [(spec: PlanDocSummary.SetSpec, count: Int)] = []
        for spec in sets {
            if let last = lines.last, last.spec == spec {
                lines[lines.count - 1].count += 1
            } else {
                lines.append((spec, 1))
            }
        }
        return lines.map { "\($0.count) × \($0.spec.label)" }
    }
}
```

- [ ] **Step 4: Implement `TodayPlanner.swift`**

```swift
// ios/Eddy/Features/Today/TodayPlanner.swift
import Foundation

/// Alternative plans for one session: several share a variant_group; a plan without one forms its own group.
struct PlanGroup: Identifiable {
    let id: String
    let variants: [PlannedWorkout]
}

struct PlanDay: Identifiable {
    let date: String
    let groups: [PlanGroup]
    var id: String { date }
}

enum TodayPlanner {
    private static let utc = TimeZone(identifier: "UTC")!

    static func localDateString(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func addDays(_ date: String, _ days: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let shifted = calendar.date(byAdding: .day, value: days, to: start) else { return date }
        return localDateString(shifted, timeZone: utc)
    }

    static func groups(on date: String, from plans: [PlannedWorkout]) -> [PlanGroup] {
        var order: [String] = []
        var buckets: [String: [PlannedWorkout]] = [:]
        let day = plans
            .filter { $0.date == date && $0.deletedAt == nil }
            .sorted { $0.createdAt < $1.createdAt }
        for plan in day {
            let key = plan.variantGroup ?? plan.id.uuidString
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(plan)
        }
        return order.map { PlanGroup(id: $0, variants: buckets[$0] ?? []) }
    }

    /// A started or finished variant wins, then the user's last chosen profile, then the first plan.
    static func defaultVariant(in group: PlanGroup, preferredProfileId: UUID?) -> PlannedWorkout {
        if let active = group.variants.first(where: { $0.statusValue == .started || $0.statusValue == .done }) { return active }
        if let preferredProfileId, let match = group.variants.first(where: { $0.equipmentProfileId == preferredProfileId }) { return match }
        return group.variants[0]
    }

    static func upcoming(from start: String, days: Int, plans: [PlannedWorkout]) -> [PlanDay] {
        (0..<days).map { offset in
            let date = addDays(start, offset)
            return PlanDay(date: date, groups: groups(on: date, from: plans))
        }
    }

    /// "Thu, 1 Oct" in the device locale.
    static func displayTitle(for date: String) -> String {
        guard let instant = try? Date("\(date)T12:00:00Z", strategy: .iso8601) else { return date }
        var style = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated)
        style.timeZone = utc
        return instant.formatted(style)
    }
}

enum PlanStatusReconciler {
    /// Marks planned or started plans as done when a finished workout references them. Returns how many changed.
    @discardableResult
    static func reconcile(plans: [PlannedWorkout], finishedPlanIds: Set<UUID>) -> Int {
        var changed = 0
        for plan in plans where plan.deletedAt == nil && finishedPlanIds.contains(plan.id) {
            guard plan.statusValue == .planned || plan.statusValue == .started else { continue }
            plan.statusValue = .done
            plan.touch()
            changed += 1
        }
        return changed
    }
}
```

- [ ] **Step 5: Implement `TodayActions.swift` and `AppModel+Today.swift`**

```swift
// ios/Eddy/Features/Today/TodayActions.swift
import Foundation

/// What the Today tab needs from the app shell. AppModel conforms in AppModel+Today.swift; tests use a fake.
@MainActor
protocol TodayWorkoutHost: AnyObject {
    func startPlannedWorkout(name: String, template: TemplateDoc, plannedWorkoutId: UUID, equipmentProfileId: UUID?) throws
    func syncSoon()
}

enum TodayActionError: LocalizedError, Equatable {
    case notStartable(PlannedWorkoutStatus)
    case unreadablePlan

    var errorDescription: String? {
        switch self {
        case .notStartable(let status):
            return "This plan is \(status.rawValue), so it can't be started."
        case .unreadablePlan:
            return "This plan's exercises couldn't be read. Pull down to refresh, or ask Claude to recreate the plan."
        }
    }
}

@MainActor
struct TodayActions {
    let host: any TodayWorkoutHost

    /// Turns the plan into a live workout prefilled from its TemplateDoc, then marks the plan started.
    func start(_ plan: PlannedWorkout) throws {
        guard plan.statusValue == .planned else { throw TodayActionError.notStartable(plan.statusValue) }
        guard let template = plan.templateDoc else { throw TodayActionError.unreadablePlan }
        try host.startPlannedWorkout(name: plan.name, template: template, plannedWorkoutId: plan.id, equipmentProfileId: plan.equipmentProfileId)
        plan.statusValue = .started
        plan.touch()
        host.syncSoon()
    }

    func skip(_ plan: PlannedWorkout) throws {
        guard plan.statusValue == .planned else { throw TodayActionError.notStartable(plan.statusValue) }
        plan.statusValue = .skipped
        plan.touch()
        host.syncSoon()
    }

    func restore(_ plan: PlannedWorkout) {
        guard plan.statusValue == .skipped else { return }
        plan.statusValue = .planned
        plan.touch()
        host.syncSoon()
    }
}
```

```swift
// ios/Eddy/Features/Today/AppModel+Today.swift
import Foundation

/// The only M4 file that calls M1's live-workout and sync APIs.
extension AppModel: TodayWorkoutHost {
    func startPlannedWorkout(name: String, template: TemplateDoc, plannedWorkoutId: UUID, equipmentProfileId: UUID?) throws {
        let workout = try startWorkout(name: name, template: template, routineId: nil)
        workout.plannedWorkoutId = plannedWorkoutId
        workout.equipmentProfileId = equipmentProfileId
    }

    func syncSoon() {
        Task { await syncNow() }
    }
}
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2' -only-testing:EddyTests/TodayPlannerTests -only-testing:EddyTests/TodayActionsTests`
Expected: `** TEST SUCCEEDED **` (7 + 5 tests). If `AppModel+Today.swift` fails to compile because M1 names these members differently, change only that file (see "Assumed from earlier milestones").

- [ ] **Step 7: Commit**

```bash
git add ios/Eddy/Features/Today/PlanDocSummary.swift ios/Eddy/Features/Today/TodayPlanner.swift ios/Eddy/Features/Today/TodayActions.swift ios/Eddy/Features/Today/AppModel+Today.swift ios/EddyTests/TodayPlannerTests.swift ios/EddyTests/TodayActionsTests.swift
git commit -m "feat(ios): add Today plan grouping, start and skip actions"
```

---

### Task 23: iOS Today tab and upcoming week

**Files:**
- Create: `ios/Eddy/Features/Today/PlanCardView.swift`, `ios/Eddy/Features/Today/TodayView.swift`, `ios/Eddy/Features/Today/UpcomingPlansView.swift`
- Modify: `ios/Eddy/App/RootView.swift` (Today tab shows `TodayView()`)
- Test: build plus a manual check in the simulator (views only; the logic was tested in Task 22)

**Interfaces:**
- Consumes: Tasks 20 and 22; `@Environment(AppModel.self)`; SwiftData queries on `PlannedWorkout`, `Workout`, `EquipmentProfile`, `Exercise`, `UserSettings`.
- Produces: `TodayView`, `PlanGroupCard`, `PlanCardView`, `StatusBadge`, `UpcomingPlansView`.

- [ ] **Step 1: Implement `PlanCardView.swift`**

```swift
// ios/Eddy/Features/Today/PlanCardView.swift
import SwiftUI

struct StatusBadge: View {
    let status: PlannedWorkoutStatus

    var body: some View {
        let (text, color): (String, Color) = switch status {
        case .planned: ("Planned", .blue)
        case .started: ("In progress", .orange)
        case .done: ("Done", .green)
        case .skipped: ("Skipped", .secondary)
        }
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: .capsule)
            .foregroundStyle(color)
    }
}

struct PlanCardView: View {
    let plan: PlannedWorkout
    let exerciseNames: [String: String]
    let profileName: String?
    var onStart: (() -> Void)?
    var onSkip: (() -> Void)?
    var onRestore: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.name).font(.title2.bold())
                    if let profileName {
                        Label(profileName, systemImage: "dumbbell").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                StatusBadge(status: plan.statusValue)
            }

            if let rationale = plan.rationale, !rationale.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Why this plan", systemImage: "sparkles").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(rationale).font(.callout)
                }
            }

            if !plan.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plan.warnings, id: \.self) { warning in
                        Label(warning.message, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }

            if let summary = PlanDocSummary.decode(plan.docData) {
                ForEach(Array(summary.blocks.enumerated()), id: \.offset) { _, block in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(block.kind.capitalized).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(Array(block.items.enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(exerciseNames[item.exerciseId] ?? item.exerciseId).font(.headline)
                                ForEach(Array(item.setLines.enumerated()), id: \.offset) { _, line in
                                    Text(line).font(.subheadline).foregroundStyle(.secondary)
                                }
                                if let notes = item.notes, !notes.isEmpty {
                                    Text(notes).font(.caption).foregroundStyle(.secondary).italic()
                                }
                            }
                        }
                    }
                }
            } else {
                Text("This plan's exercises couldn't be read.").foregroundStyle(.secondary)
            }

            switch plan.statusValue {
            case .planned:
                HStack {
                    if let onStart {
                        Button("Start", systemImage: "play.fill", action: onStart).buttonStyle(.borderedProminent)
                    }
                    if let onSkip {
                        Button("Skip", systemImage: "forward.end", action: onSkip).buttonStyle(.bordered)
                    }
                }
            case .skipped:
                if let onRestore {
                    Button("Restore plan", systemImage: "arrow.uturn.backward", action: onRestore).buttonStyle(.bordered)
                }
            case .started:
                Label("In progress. Finish the workout to mark this plan done.", systemImage: "figure.strengthtraining.traditional")
                    .font(.footnote).foregroundStyle(.secondary)
            case .done:
                Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 16))
    }
}

/// One session with its variants and a picker by equipment profile.
struct PlanGroupCard: View {
    let group: PlanGroup
    let preferredProfileId: UUID?
    let exerciseNames: [String: String]
    let profileNames: [UUID: String]
    let onSelectProfile: (UUID?) -> Void
    let onStart: (PlannedWorkout) -> Void
    let onSkip: (PlannedWorkout) -> Void
    let onRestore: (PlannedWorkout) -> Void

    @State private var selectedId: UUID?

    private var selected: PlannedWorkout {
        if let selectedId, let match = group.variants.first(where: { $0.id == selectedId }) { return match }
        return TodayPlanner.defaultVariant(in: group, preferredProfileId: preferredProfileId)
    }

    private func label(_ plan: PlannedWorkout) -> String {
        plan.equipmentProfileId.flatMap { profileNames[$0] } ?? plan.name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if group.variants.count > 1 {
                Picker("Where are you training?", selection: Binding(
                    get: { selected.id },
                    set: { id in
                        selectedId = id
                        onSelectProfile(group.variants.first { $0.id == id }?.equipmentProfileId)
                    }
                )) {
                    ForEach(group.variants) { variant in Text(label(variant)).tag(variant.id) }
                }
                .pickerStyle(.segmented)
            }
            let plan = selected
            PlanCardView(
                plan: plan,
                exerciseNames: exerciseNames,
                profileName: plan.equipmentProfileId.flatMap { profileNames[$0] },
                onStart: { onStart(plan) },
                onSkip: { onSkip(plan) },
                onRestore: { onRestore(plan) }
            )
        }
    }
}
```

- [ ] **Step 2: Implement `UpcomingPlansView.swift`**

```swift
// ios/Eddy/Features/Today/UpcomingPlansView.swift
import SwiftUI

struct UpcomingPlansView: View {
    let days: [PlanDay]
    let today: String
    let exerciseNames: [String: String]
    let profileNames: [UUID: String]

    var body: some View {
        List {
            ForEach(days) { day in
                Section(day.date == today ? "Today" : TodayPlanner.displayTitle(for: day.date)) {
                    if day.groups.isEmpty {
                        Text("Nothing planned").foregroundStyle(.secondary)
                    }
                    ForEach(day.groups) { group in
                        ForEach(group.variants) { plan in
                            NavigationLink {
                                ScrollView {
                                    PlanCardView(plan: plan, exerciseNames: exerciseNames, profileName: plan.equipmentProfileId.flatMap { profileNames[$0] })
                                        .padding()
                                }
                                .navigationTitle(plan.name)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(plan.name)
                                        if let profile = plan.equipmentProfileId.flatMap({ profileNames[$0] }) {
                                            Text(profile).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if !plan.warnings.isEmpty {
                                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                            .accessibilityLabel("\(plan.warnings.count) warnings")
                                    }
                                    StatusBadge(status: plan.statusValue)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("This week")
    }
}
```

- [ ] **Step 3: Implement `TodayView.swift`**

```swift
// ios/Eddy/Features/Today/TodayView.swift
import SwiftData
import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<PlannedWorkout> { $0.deletedAt == nil }, sort: \PlannedWorkout.date) private var plans: [PlannedWorkout]
    @Query(filter: #Predicate<Workout> { $0.deletedAt == nil && $0.plannedWorkoutId != nil }) private var linkedWorkouts: [Workout]
    @Query(filter: #Predicate<EquipmentProfile> { $0.deletedAt == nil }, sort: \EquipmentProfile.name) private var profiles: [EquipmentProfile]
    @Query private var exercises: [Exercise]
    @Query private var settings: [UserSettings]
    @AppStorage("eddy.today.profileId") private var preferredProfileId = ""
    @State private var errorMessage: String?

    private var timeZone: TimeZone { settings.first.flatMap { TimeZone(identifier: $0.timezone) } ?? .current }
    private var today: String { TodayPlanner.localDateString(.now, timeZone: timeZone) }
    private var exerciseNames: [String: String] { Dictionary(exercises.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }) }
    private var profileNames: [UUID: String] { Dictionary(profiles.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }) }
    private var actions: TodayActions { TodayActions(host: app) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(TodayPlanner.displayTitle(for: today)).font(.subheadline).foregroundStyle(.secondary)
                    let groups = TodayPlanner.groups(on: today, from: plans)
                    if groups.isEmpty {
                        ContentUnavailableView(
                            "No plan for today",
                            systemImage: "figure.strengthtraining.traditional",
                            description: Text("Run your morning Claude routine, or ask Claude to plan today's workout. Pull down to check for new plans.")
                        )
                    }
                    ForEach(groups) { group in
                        PlanGroupCard(
                            group: group,
                            preferredProfileId: UUID(uuidString: preferredProfileId),
                            exerciseNames: exerciseNames,
                            profileNames: profileNames,
                            onSelectProfile: { preferredProfileId = $0?.uuidString ?? "" },
                            onStart: perform { try actions.start($0) },
                            onSkip: perform { try actions.skip($0) },
                            onRestore: perform { actions.restore($0) }
                        )
                    }
                    NavigationLink {
                        UpcomingPlansView(days: TodayPlanner.upcoming(from: today, days: 7, plans: plans), today: today,
                                          exerciseNames: exerciseNames, profileNames: profileNames)
                    } label: {
                        Label("This week", systemImage: "calendar").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
            }
            .navigationTitle("Today")
            .refreshable { await app.syncNow() }
            .task(id: linkedWorkouts.map(\.endedAt)) { reconcile() }
            .alert("Couldn't update the plan", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func perform(_ action: @escaping (PlannedWorkout) throws -> Void) -> (PlannedWorkout) -> Void {
        { plan in
            do {
                try action(plan)
                try context.save()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// A finished workout that references a plan marks the plan done.
    private func reconcile() {
        let finished = Set(linkedWorkouts.filter { $0.endedAt != nil }.compactMap(\.plannedWorkoutId))
        if PlanStatusReconciler.reconcile(plans: plans, finishedPlanIds: finished) > 0 {
            try? context.save()
            app.syncSoon()
        }
    }
}
```

- [ ] **Step 4: Show it in the Today tab**

In `ios/Eddy/App/RootView.swift`, make the Today tab's content `TodayView()`. If `TodayView` already existed from an earlier milestone with other content (a mini heatmap, say), keep that content and add the M4 content from this file (the groups `ForEach`, the empty state and the "This week" link) above it, instead of replacing it. If RootView already wraps each tab in a `NavigationStack`, remove the `NavigationStack` from `TodayView.body`.

- [ ] **Step 5: Build and run all iOS tests**

Run:

```bash
xcodegen generate --spec ios/project.yml
xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2'
```

Expected: `** TEST SUCCEEDED **`. All earlier suites plus the 4 M4 suites pass.

- [ ] **Step 6: Manual check in the simulator**

1. Start the backend: `pnpm --filter backend exec wrangler dev` (serves `http://localhost:8787`, runs local D1 migrations with `wrangler d1 migrations apply eddy --local` first if needed).
2. Run the Debug app on `iPhone 17 Pro` and sign in with **Dev sign-in**.
3. In Settings → Claude & API keys, create a key named "Local test" and copy it.
4. Create a plan for today with the MCP server, replacing `<exercise id>` with an id from the library:

   ```bash
   KEY='<paste the key>'
   curl -s http://localhost:8787/mcp -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
     -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"1"}}}'
   curl -s http://localhost:8787/mcp -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
     -d "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"create_planned_workout\",\"arguments\":{\"date\":\"$(date +%F)\",\"name\":\"Curl test\",\"rationale\":\"Manual check.\",\"doc\":{\"v\":1,\"blocks\":[{\"kind\":\"main\",\"items\":[{\"exercise_id\":\"<exercise id>\",\"sets\":[{\"type\":\"normal\",\"reps_min\":6,\"reps_max\":10,\"rir_target\":2}]}]}]}}}}"
   ```

5. Pull to refresh on Today. Expected: "Curl test" appears with its rationale and any warnings. **Start** opens the live workout prefilled with the exercise; the plan shows "In progress"; finishing the workout marks it **Done**. **Skip** then **Restore plan** toggles the state. **This week** lists the next 7 days.

- [ ] **Step 7: Commit**

```bash
git add ios/Eddy/Features/Today ios/Eddy/App/RootView.swift
git commit -m "feat(ios): show Claude's planned workouts on the Today tab"
```

---

### Task 24: Claude setup guide and end-to-end check

**Files:**
- Create: `docs/claude-setup.md`
- Test: manual end-to-end with Claude Code against `wrangler dev`, plus the full automated suites

**Interfaces:**
- Consumes: everything above.
- Produces: user documentation for the claude.ai connector, Claude Code with an API key, and scheduled morning routines.

- [ ] **Step 1: Write the guide**

````markdown
<!-- docs/claude-setup.md -->
# Connecting Claude to Eddy

Eddy exposes a remote MCP server at **`https://api.eddy.au/mcp`**. Claude reads your training state, history and preferences there and writes planned workouts. The plans appear on the app's **Today** tab.

There are two ways to authenticate:

| Where you use Claude | How it signs in |
|---|---|
| claude.ai (web, desktop and mobile apps) and cloud routines | OAuth connector. You sign in with Apple once. |
| Claude Code on your computer, cron jobs, Desktop scheduled tasks | An Eddy API key (`eddy_…`) in the `Authorization` header |

## One-time server setup (owner only)

1. Apple Developer portal: create Services ID `au.eddy.web` with Sign in with Apple enabled, the domain `api.eddy.au`, and the return URL `https://api.eddy.au/oauth/apple/callback`. Create a Sign in with Apple key and download the `.p8` file.
2. Cloudflare:

   ```bash
   cd backend
   pnpm exec wrangler kv namespace create OAUTH_KV     # put the id in wrangler.jsonc
   pnpm exec wrangler secret put APPLE_TEAM_ID         # 10-character Team ID
   pnpm exec wrangler secret put APPLE_KEY_ID          # the key's 10-character Key ID
   pnpm exec wrangler secret put APPLE_PRIVATE_KEY     # paste the whole .p8 file
   pnpm exec wrangler d1 migrations apply eddy --remote
   pnpm exec wrangler deploy
   ```

3. Check it: `curl https://api.eddy.au/.well-known/oauth-protected-resource/mcp` returns JSON whose `resource` is `https://api.eddy.au/mcp`.

## claude.ai connector

1. In claude.ai open **Settings → Connectors → Add custom connector**.
2. Name: `Eddy`. URL: `https://api.eddy.au/mcp`. Leave the OAuth client fields empty; Eddy supports dynamic registration.
3. Select **Connect**. Eddy's page asks you to allow Claude. Select **Continue with Apple** and sign in with the Apple ID you use in the app.
4. In a chat, enable the Eddy connector and ask: "Plan today's workout with Eddy." To run the full planning procedure, pick the **morning_plan** prompt from the connector's prompt list.

To revoke access, remove the connector in claude.ai. Access tokens last one hour, and Claude can refresh them for up to 90 days.

## Claude Code with an API key

1. In the Eddy app open **Settings → Claude & API keys → +**. Name the key (for example "Claude Code") and copy it. Eddy shows it only once.
2. Add the server:

   ```bash
   claude mcp add --transport http eddy https://api.eddy.au/mcp --header "Authorization: Bearer eddy_..."
   ```

   Add `--scope user` to make it available in every project.
3. Check it: run `claude mcp list`, which should show `eddy` as connected. Or run `/mcp` inside Claude Code.
4. Plan interactively: in Claude Code, run the slash command `/mcp__eddy__morning_plan` (optionally with a date), or ask "Use Eddy to plan today's workout."

To revoke a key, swipe it in the app and select **Revoke**. Anything that uses it stops working immediately.

## Scheduled morning plan

Choose one of these options. Each runs the same planning procedure, which lives on the server (the `morning_plan` prompt and the `get_planning_instructions` tool). Updating the server updates every routine.

**Routine prompt** (paste it as the routine's instructions):

```text
Use the Eddy MCP server. Call get_planning_instructions (no arguments, so it plans for today in my timezone) and follow every step it returns exactly. Do not ask me questions; if something is ambiguous, choose the safest option and say so in the plan's rationale. End with the short summary the instructions ask for.
```

### Option A: Claude Code routine in the cloud, using the claude.ai connector (no key needed)

1. Add the claude.ai connector first (see above). Cloud routines use your claude.ai connectors, not servers added with `claude mcp add`.
2. In Claude Code run `/schedule daily at 6:07am plan my Eddy workout`, or create the routine at claude.ai/code/routines. Paste the routine prompt. Keep only the **Eddy** connector.
3. Select **Run now** once and open the run to confirm that it called `create_planned_workout`. Then open the Eddy app: the plan appears on Today with its rationale.

### Option B: cloud routine with the API key

Use this if the connector is unavailable in routines. In a repository the routine clones (for example this one), commit `.mcp.json`:

```json
{
  "mcpServers": {
    "eddy": {
      "type": "http",
      "url": "https://api.eddy.au/mcp",
      "headers": { "Authorization": "Bearer ${EDDY_API_KEY}" }
    }
  }
}
```

In the routine's cloud environment, add `EDDY_API_KEY` as an API credential (or an environment variable), and allow the domain `api.eddy.au` under **Network access → Custom**.

### Option C: on your Mac (Desktop scheduled task or cron), using the key from `claude mcp add`

Create a **Local** routine in the Claude desktop app (Code → Routines → New routine → Local) with the routine prompt. Or use cron:

```cron
7 6 * * * cd ~ && /usr/local/bin/claude -p "Use the Eddy MCP server. Call get_planning_instructions and follow every step it returns exactly." --allowedTools "mcp__eddy" >> ~/Library/Logs/eddy-morning.log 2>&1
```

## Troubleshooting

- **401 from `/mcp`:** the key was revoked or mistyped, or the OAuth token expired. Create a new key, or reconnect the connector.
- **"exercise 'x' not found; did you mean …":** Claude used an id that doesn't exist. It should retry with a suggested id. The server instructions tell it to use only ids returned by `search_exercises`.
- **Plan created but not visible:** pull to refresh on Today. Plans sync like any other data.
- **Two plans for the same day:** Claude created variants for different equipment profiles (same `variant_group`). Pick where you're training with the selector at the top of the card.
````

- [ ] **Step 2: Run every automated suite**

Run:

```bash
pnpm --filter backend typecheck && pnpm --filter backend test
xcodegen generate --spec ios/project.yml && xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2'
```

Expected: typecheck prints `training-science.ts is up to date` and no errors; all Vitest files PASS; `** TEST SUCCEEDED **`.

- [ ] **Step 3: End-to-end with Claude Code locally (the milestone's "done when")**

1. `pnpm --filter backend exec wrangler dev` and the Debug app in the simulator, signed in with Dev sign-in.
2. Create an API key in the app (Settings → Claude & API keys) and add the local server: `claude mcp add --transport http eddy-local http://localhost:8787/mcp --header "Authorization: Bearer eddy_..."`.
3. Run: `claude -p "Use the eddy-local MCP server. Call get_planning_instructions and follow every step it returns exactly." --allowedTools "mcp__eddy-local"`.
4. Expected: Claude calls `get_training_state`, `get_planned_workouts`, `list_equipment_profiles`, `get_workout_history`, then `create_planned_workout`, and prints a summary. In the simulator, pull to refresh on Today: the plan appears with Claude's rationale. `claude mcp remove eddy-local` afterwards.

- [ ] **Step 4: Commit**

```bash
git add docs/claude-setup.md
git commit -m "docs: explain how to connect Claude to Eddy"
```

---

## Self-review

**1. Spec coverage (spec §14 row 4 and the M4 scope)**

| Requirement | Task |
|---|---|
| `0004_claude.sql`: `planned_workouts` (synced) and `api_keys` (spec §5, contracts §4) | 1 |
| planned_workouts sync on the server | 1 (registry), 3 (server writes allocate `server_seq`) |
| planned_workouts sync on iOS (SwiftData model, LWW apply, registry) | 20 |
| API keys: `eddy_` prefix, SHA-256 hash, shown once, list, revoke (spec §8, §11) | 5, 6 |
| API keys iOS Settings UI | 21 |
| `validatePlan`: projection to the preferred training time including earlier planned sessions; `under_recovered` below 85%, `over_weekly_max`, `equipment_missing`; never blocks (spec §7.7) | 7, 8 |
| Hooks for straight-arm and interference rules (M5, M6) | 7 (`PLAN_RULES`, `PROJECTION_EVENT_SOURCES`), 11 (contracts §12) |
| `POST /v1/plans/validate` | 8 |
| `index.ts` wrapped by `OAuthProvider` (contracts §2, with the recorded deviation) | 11 |
| OAuth authorize with Sign in with Apple web, callback on `/oauth/apple/callback`, `DEV_AUTH` shortcut | 18, 19 |
| `/mcp` over streamable HTTP; OAuth tokens and `Authorization: Bearer eddy_…` (spec §9) | 10, 11 |
| Tools: `get_training_state`, `get_workout_history`, `get_exercise_progress`, `search_exercises`, `list_routines`, `get_planned_workouts`, `list_equipment_profiles`, `create/update/delete_planned_workout`, `create/update_routine`, `set_training_preferences` | 12–16 |
| One file per tool group plus a registry that later milestones extend | 10, 12–17 (`mcp/registry.ts`), 11 (contracts §12) |
| Server instructions (call `get_training_state` first, follow training-science, `variant_group`, always a rationale) | 10 |
| `training-science.md` as an MCP resource, bundled at build time | 17 |
| `morning_plan(date?)` prompt, full text | 17 |
| Actionable errors with name suggestions | 4, 8, 9, 12–16 (tested per tool) |
| Tests for every tool, through an MCP client (spec §12) | 12–17, plus the OAuth path in 11 and 18 |
| iOS Today: today's plans with rationale, variant picker by profile, warnings, Start → prefilled live workout, Skip; upcoming week | 22, 23 |
| `docs/claude-setup.md`: claude.ai connector, `claude mcp add … --header`, scheduled routine with example prompt | 24 |
| "Done when": a scheduled Claude Code routine creates today's plan and it appears in Today with its rationale | 24 Step 3 (local end to end); docs Options A–C for the real schedule |

No gaps found. Spec §9 tools for later milestones (skills, activities, protein, GTG, `log_food`) are out of scope, and the registry is where those milestones add them.

**2. Placeholder scan.** No "TBD", "TODO" or "similar to Task N" remains. Three steps depend on values that cannot exist in a plan, and each gives an exact procedure instead: the KV namespace id (Task 11 Step 1: run a command, or use the stated all-zeros id locally), the body of M3's `scheduled` handler (Task 11 Step 5: move it verbatim or re-export it), and an exercise id in the manual curl check (Task 23 Step 6).

**3. Type consistency.** Checked the names across tasks:
- `validatePlanForUser(db, userId, { date, doc, profile, excludePlanId? }, now)` (Tasks 8, 9, route)
- `resolveEquipmentProfile` / `findEquipmentProfile` → `EquipmentProfileDto`, structurally a `PlanProfile`
- `writeSyncedRow` / `readSyncedRow` / `decodeRow`
- `MCP_REGISTRARS`, whose final contents are shown in Task 17
- `serveMcp` / `mcpApiHandler`, `EddyAuthProps`, `completeFor` / `redirectWith` / `renderOAuthError` (exported in 18, used in 19)
- the test fixtures (`seedTestExercises` returns `{ bench, squat, pushup, fly }`) and `planDoc`
- Swift: `PlannedWorkout.statusValue`, `PlanGroup` / `PlanDay`, `TodayWorkoutHost.startPlannedWorkout(name:template:plannedWorkoutId:equipmentProfileId:)` / `syncSoon()`, `APIKeysService`

Fixes made during review:
- Tool output JSON became compact.
- The shared OAuth test helpers moved to `oauth-harness.ts` in Task 18, so test files never import each other.
- Fixture rows use `server_seq = 0`, so "the seq increases" assertions cannot collide with `allocateSeq`'s first value.
- A date-sensitive prompt test uses 2027 dates.
- The LWW iOS test sets `updatedAt = .distantFuture` instead of relying on the wall clock.

**4. Review Focus.** Each of the five lines has a pinning test: (1) Task 16 `other_plans_on_date` and Task 9; (2) Task 8 "projects to now when the preferred time has already passed today"; (3) Task 11 revoked, random and `user:grant:secret` tokens → 401 `invalid_token`, plus a session token → 401; (4) Task 2 DST cases and Task 13 23:30 Sydney session; (5) Task 9 409 on edit or delete after start or done, and Task 16 through MCP.

**Known risks for the executor**
- M4 builds on assumed M1–M3 shapes, listed above. Each has exactly one adaptation point (`exercises/catalog.ts`, `engine/plan-sets.ts`, `test/m4-fixtures.ts` `workerFetch`, `AppModel+Today.swift`, `LiveAPIKeysService`).
- The stateless MCP handler serves 2025-protocol clients through the Agents SDK's `legacy: "stateless"` lane (GET/DELETE return 405, and there is no session id). Test claude.ai and Claude Code against the deployed server once (Task 24). If a client insists on sessions, the documented fallback is `createLegacyMcpHandler` with `@modelcontextprotocol/sdk@1.30.0`.
- The zod 4 upgrade (Task 10) may touch M1–M3 schemas. The full suite run in Task 10 Step 9 catches this.
- Parallel M5, M6, M8 and M9 plans may still say `McpAgent`/`this.props`. After Task 11 updates contracts §12, those plans must register tool groups through `MCP_REGISTRARS` instead.
