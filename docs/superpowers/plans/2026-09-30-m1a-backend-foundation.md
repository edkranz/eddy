# Milestone 1a: Backend foundation + seed data Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stand up the Eddy backend (Cloudflare Worker + D1) with Sign in with Apple sessions, the sync protocol, reference data (muscles + exercises) built from free-exercise-db, exercise substitutes and the Hevy CSV importer, all tested locally with no deploy.

**Architecture:** A pnpm workspace with two packages. `backend/` is a Hono app on Cloudflare Workers; every route is a small router mounted in `buildApp()`, services take a `D1Database` and a `userId`, and tests run inside the real Workers runtime (`@cloudflare/vitest-pool-workers`) against a local D1 that `test/setup.ts` migrates and seeds. `data/` is a pure-TypeScript seed pipeline (fetch → transform → override → version → validate → emit) that writes `backend/seed/reference.sql` and `ios/Eddy/Resources/reference.json`, both committed.

**Tech Stack:** Node 26, pnpm 11, TypeScript 5.9 (strict), Hono 4, zod 4, jose 6, Wrangler 4, Vitest 3.2 + `@cloudflare/vitest-pool-workers` 0.12.21, tsx 4, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-09-30-aio-fit-design.md` (the backend/data half of §14 milestone 1).
**Binding contracts:** `docs/superpowers/plans/00-contracts.md`. Read both before starting.

### Contract deviations and additions (explicit, per contracts preamble)

No contract is broken. These are **additions or clarifications**. Task 20 writes them into `00-contracts.md` as a new §12 in the same commit as the README:

1. **Tooling pin:** Vitest 3 requires `@cloudflare/vitest-pool-workers` **0.12.21** (the last release that supports Vitest 3; 0.13+ needs Vitest 4). Its bundled workerd is dated 2026-03-10, so `compatibility_date` is pinned to **2026-03-01**. Moving to Vitest 4 is a later, separate change.
2. **Error code `internal` (500)** for unexpected exceptions, in addition to the §2 codes.
3. **Equipment vocabulary** (§9): `barbell, ez_bar, dumbbell, kettlebell, cable, machine, bands, medicine_ball, exercise_ball, foam_roller, bench, pull_up_bar, dip_bars, rings, other`. `[]` means bodyweight. Used by `exercises.equipment` and `equipment_profiles.equipment`.
4. **Reference rows on the wire:** `GET /v1/reference` and `reference.json` exercises carry every `exercises` column (including `user_id: null`, `created_at`, `updated_at`, `deleted_at`, `server_seq: 0`) in wire format. Muscles carry every `muscles` column with `musclemap_ids` as a JSON array.
5. **Sync details:** a column missing from a pushed row is left unchanged on update (and takes its DEFAULT on insert). Rejection reasons are `unknown_table`, `invalid_id`, `invalid_updated_at`, `invalid_created_at`, `invalid_deleted_at`, `invalid_value:<column>`, `invalid_doc` (routines.doc fails `TemplateDoc`), `forbidden`, and `constraint: <sqlite message>`.
6. **First sign-in** creates the user's `user_settings` row (id = user id) with defaults, so the first pull returns it.
7. **Hevy import:** `mappings` in `/import/hevy/commit` is optional (defaults to `{}`). Hevy supersets become `workout_exercises.superset = "hevy-<superset_id>"`. Imported cardio sets (`duration`, `distance_duration`) get `rir = null`. `import_jobs.payload` is gzip+base64 JSON (D1 caps one value at 2 MB).

## Global Constraints

- Node **26**, pnpm **11** (`"packageManager": "pnpm@11.11.0"`), TypeScript **~5.9.3** with `strict` and `noUncheckedIndexedAccess`.
- Backend deps: `hono ^4.13.12`, `zod ^4.6.5` (zod 4 API: `z.email()`, `z.record(key, value)`), `jose ^6.2.12`. Dev: `@cloudflare/vitest-pool-workers 0.12.21` (exact), `vitest ~3.2.4`, `wrangler ^4.72.0`.
- `wrangler.jsonc`: `compatibility_date: "2026-03-01"`, D1 binding `DB` → database `eddy`, `routes: [{ "pattern": "api.eddy.au", "custom_domain": true }]`, `triggers.crons: ["0 17 * * *"]`, var `APPLE_BUNDLE_ID = "au.eddy.app"`.
- Secrets: `SESSION_SECRET` (at least 32 characters). `DEV_AUTH = "1"` only in `.dev.vars` and tests; never in prod.
- Wire: snake_case JSON; timestamps ISO-8601 UTC with milliseconds (`2026-09-30T21:04:05.123Z`); IDs lowercase UUIDv7; reference IDs are slugs; booleans 0/1 in D1 and true/false on the wire; JSON columns are TEXT in D1 and real JSON on the wire; metric units only.
- Errors: `{ "error": { "code", "message", "details"? } }`; codes `bad_request` 400, `unauthorized` 401, `forbidden` 403, `not_found` 404, `conflict` 409, `upstream_error` 502, `internal` 500. Zod failures → `bad_request` with `details = issues`.
- Every query is scoped by `user_id`. Every synced table has the five sync columns and `idx_<table>_sync`.
- Access JWT: HS256, 1 h. Refresh token: 32 random bytes, stored as SHA-256 hex in `sessions.refresh_hash`, rotated on every refresh, 60-day expiry.
- Tests never deploy and never touch the network. (`pnpm seed:fetch` downloads once, by hand, in Task 13.)
- Backend test names must be ASCII (miniflare puts the test name in an HTTP header and warns on non-ASCII).
- Never hand a malformed token to jose: check it with `isCompactJws` first (jose rejects some malformed input synchronously inside an async function; workerd reports that as an unhandled rejection, which fails the Vitest run).
- Commands run from the repo root unless a step says otherwise. `pnpm -C backend …` runs in `backend/`.

## Review Focus

The spec implies these inputs, but no single requirement names them. Each has a test in the owning task.

1. **The same row pushed twice in one sync request** (a client retry merged into its outbox). Expected: one row; the newest `updated_at` wins; nothing is rejected. Test: Task 8, "collapses the same row pushed twice in one request to the newest version".
2. **Partial rows** (the client sends only the columns it changed). Expected: the update applies without wiping other columns and without a NOT NULL failure. Test: Task 8, "keeps a partial update from wiping columns it did not send".
3. **Hevy wall-clock times across daylight saving,** in the user's own time zone. Expected: Sydney AEDT (+11) and AEST (+10) convert correctly, and `user_settings.timezone` is used. Tests: Task 17 `parseHevyDate`, and Task 19 "uses the user time zone for Hevy local times".
4. **The same exercise appearing again later in one Hevy workout.** Expected: a separate `workout_exercises` entry, in order. Test: Task 17, "starts a new exercise block when the same exercise comes back later in the workout".
5. **A multi-year Hevy export** (6,000+ sets). Expected: the preview payload fits D1's 2 MB value limit (gzip), and the commit batches whole workouts. Test: Task 19, "handles a large export (compressed job payload)".

---

## File structure

```
package.json                     workspace root: scripts test, typecheck, seed:fetch, seed:build
pnpm-workspace.yaml              packages backend, data; allowBuilds for workerd/esbuild
.gitignore
README.md                        local dev, reference data, deploy
.github/workflows/ci.yml         backend+data typecheck/test; optional iOS; gated deploy
backend/
  package.json tsconfig.json wrangler.jsonc vitest.config.ts worker-configuration.d.ts .dev.vars.example
  migrations/0001_core.sql       contracts §4, verbatim with <SC> expanded
  seed/reference.sql             generated by data/ (Task 13)
  scripts/deploy.sh              prerequisite-checked deploy
  src/index.ts                   default export { fetch, scheduled }
  src/app.ts                     buildApp(): mounts /v1 routers
  src/env.ts                     Env, AppEnv
  src/lib/errors.ts              ApiError, errorHandler, notFound, helpers
  src/lib/http.ts                readJson(c, schema)
  src/lib/ids.ts                 uuidv7, isUuid
  src/lib/time.ts                nowIso, toIso, localDate, localToUtcIso
  src/lib/json.ts                parseJsonColumn, toJsonColumn
  src/lib/crypto.ts              sha256Hex, randomToken
  src/lib/jws.ts                 isCompactJws (pre-check before jose)
  src/lib/fuzzy.ts               normalizeName, trigrams, similarity, rankByName
  src/lib/compress.ts            gzipBase64, gunzipBase64
  src/db/sync-tables.ts          SYNC_TABLES registry, decodeRow
  src/db/seq.ts                  allocateSeq
  src/auth/users.ts              findOrCreateUser (+ default user_settings)
  src/auth/session.ts            issueSession, refreshSession, verifyAccessToken
  src/auth/apple.ts              verifyAppleIdentityToken, setAppleKeySetForTesting
  src/auth/middleware.ts         requireUser
  src/auth/routes.ts             /v1/auth/apple|refresh|dev
  src/shared/template-doc.ts     TemplateDoc zod (contracts §8)
  src/sync/protocol.ts           SyncRequest/SyncResponse zod
  src/sync/service.ts            applyChanges, pullChanges
  src/sync/routes.ts             POST /v1/sync
  src/reference/routes.ts        GET /v1/reference
  src/exercises/repo.ts          loadExercises, ExerciseRow
  src/exercises/substitutes.ts   findSubstitutes (pure)
  src/exercises/routes.ts        GET /v1/exercises/:id/substitutes
  src/import/hevy/parse.ts       CSV + Hevy parsing
  src/import/hevy/match.ts       name matching
  src/import/hevy/service.ts     preview/commit
  src/import/hevy/routes.ts      /v1/import/hevy/*
  test/setup.ts env.d.ts raw.d.ts helpers.ts apple-keys.ts fixtures/*.csv *.test.ts
data/
  package.json tsconfig.json .gitignore version.json
  curated/muscles.json fedb-muscle-map.json exercise-overrides.json exercises-extra.json
  scripts/fetch-sources.ts build.ts
  src/types.ts vocab.ts muscles.ts transform.ts overrides.ts versioning.ts emit.ts validate.ts pipeline.ts
  test/muscles.test.ts transform.test.ts pipeline.test.ts outputs.test.ts
ios/Eddy/Resources/reference.json   generated by data/ (Task 13); the iOS project itself is milestone 1b
```

---

### Task 1: Workspace root and backend scaffold

**Files:**
- Create: `package.json`, `pnpm-workspace.yaml`, `.gitignore`
- Create: `backend/package.json`, `backend/tsconfig.json`, `backend/wrangler.jsonc`, `backend/vitest.config.ts`, `backend/.dev.vars.example`, `backend/migrations/.gitkeep`
- Create: `backend/src/env.ts`, `backend/src/lib/errors.ts`, `backend/src/lib/http.ts`, `backend/src/app.ts`, `backend/src/index.ts`
- Create: `backend/test/env.d.ts`, `backend/test/setup.ts`
- Generate: `backend/worker-configuration.d.ts` (`wrangler types`, after `src/index.ts` exists)
- Test: `backend/test/app.test.ts`

**Interfaces:**
- Produces: `buildApp(): Hono<AppEnv>`; `type Env = { DB: D1Database; SESSION_SECRET: string; APPLE_BUNDLE_ID: string; DEV_AUTH?: string }`; `type AppEnv = { Bindings: Env; Variables: { userId: string } }`; `class ApiError(status, code, message, details?)`; `badRequest(msg, details?)`, `unauthorized(msg?)`, `forbidden(msg?)`, `notFoundError(msg, details?)`; `errorHandler`; `notFound`; `readJson<T extends z.ZodType>(c, schema): Promise<z.output<T>>`.
- Test env (`cloudflare:test` `env`): the `Env` bindings plus `DEV_AUTH: "1"`, `TEST_MIGRATIONS: D1Migration[]`, `TEST_SEED: string[]`.

- [ ] **Step 1: Create the workspace root**

`package.json`:

```json
{
  "name": "eddy",
  "private": true,
  "packageManager": "pnpm@11.11.0",
  "engines": { "node": ">=26" },
  "scripts": {
    "test": "pnpm -r test",
    "typecheck": "pnpm -r typecheck"
  }
}
```

`pnpm-workspace.yaml` (pnpm 11 blocks dependency build scripts unless they are allowed here; workerd and esbuild need theirs):

```yaml
packages:
  - backend
allowBuilds:
  esbuild: true
  workerd: true
  sharp: false
```

`.gitignore`:

```text
node_modules/
.wrangler/
.dev.vars
data/sources/
ios/Eddy.xcodeproj/
ios/Config/Local.xcconfig
.DS_Store
coverage/
```

- [ ] **Step 2: Create the backend package files**

`backend/package.json`:

```json
{
  "name": "@eddy/backend",
  "private": true,
  "type": "module",
  "scripts": {
    "dev": "wrangler dev",
    "test": "vitest run",
    "typecheck": "tsc --noEmit",
    "cf-typegen": "wrangler types",
    "db:migrate:local": "wrangler d1 migrations apply eddy --local",
    "db:seed:local": "wrangler d1 execute eddy --local --file seed/reference.sql",
    "deploy": "bash scripts/deploy.sh"
  },
  "dependencies": {
    "hono": "^4.13.12",
    "jose": "^6.2.12",
    "zod": "^4.6.5"
  },
  "devDependencies": {
    "@cloudflare/vitest-pool-workers": "0.12.21",
    "typescript": "~5.9.3",
    "vitest": "~3.2.4",
    "wrangler": "^4.72.0"
  }
}
```

`backend/tsconfig.json`:

```json
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "ES2022",
    "moduleResolution": "Bundler",
    "lib": ["ES2022"],
    "strict": true,
    "noUncheckedIndexedAccess": true,
    "noEmit": true,
    "skipLibCheck": true,
    "isolatedModules": true,
    "resolveJsonModule": true,
    "types": ["@cloudflare/vitest-pool-workers"]
  },
  "include": ["worker-configuration.d.ts", "src/**/*.ts", "test/**/*.ts"]
}
```

`backend/wrangler.jsonc`. The `database_id` is a placeholder that `scripts/deploy.sh` replaces (Task 20). Local dev and tests ignore it.

`backend/wrangler.jsonc`:

```jsonc
{
  "$schema": "node_modules/wrangler/config-schema.json",
  "name": "eddy-api",
  "main": "src/index.ts",
  // Must not be newer than the workerd bundled with @cloudflare/vitest-pool-workers 0.12.21 (2026-03-10).
  "compatibility_date": "2026-03-01",
  "compatibility_flags": ["nodejs_compat"],
  "routes": [{ "pattern": "api.eddy.au", "custom_domain": true }],
  // 17:00 UTC = 03:00 AEST. The nightly recovery snapshot lands in M3; M1 registers a no-op handler.
  "triggers": { "crons": ["0 17 * * *"] },
  "vars": { "APPLE_BUNDLE_ID": "au.eddy.app" },
  "d1_databases": [
    {
      "binding": "DB",
      "database_name": "eddy",
      // Replaced by scripts/deploy.sh with the real ID from `wrangler d1 create eddy`. Local dev and tests ignore it.
      "database_id": "00000000-0000-0000-0000-000000000000",
      "migrations_dir": "migrations"
    }
  ],
  "observability": { "enabled": true }
}
```

`backend/vitest.config.ts`. It reads the migrations and the seed in Node, then passes them into the Workers runtime as bindings. `test/setup.ts` applies them for every test file. Storage is isolated per test, so writes in one test never leak into another.

`backend/vitest.config.ts`:

```ts
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { defineWorkersConfig, readD1Migrations } from '@cloudflare/vitest-pool-workers/config';

export default defineWorkersConfig(async () => {
  const migrations = await readD1Migrations(path.join(__dirname, 'migrations'));
  const seedPath = path.join(__dirname, 'seed', 'reference.sql');
  // The seed builder emits exactly one SQL statement per line.
  const seed = existsSync(seedPath)
    ? readFileSync(seedPath, 'utf8').split('\n').filter((line) => line.trim().length > 0)
    : [];
  return {
    test: {
      setupFiles: ['./test/setup.ts'],
      poolOptions: {
        workers: {
          singleWorker: true,
          wrangler: { configPath: './wrangler.jsonc' },
          miniflare: {
            bindings: {
              TEST_MIGRATIONS: migrations,
              TEST_SEED: seed,
              DEV_AUTH: '1',
              SESSION_SECRET: 'test-session-secret-at-least-32-bytes-long',
            },
          },
        },
      },
    },
  };
});
```

`backend/.dev.vars.example`:

```text
# Copy to backend/.dev.vars (gitignored) for `pnpm dev`.
DEV_AUTH=1
SESSION_SECRET=local-dev-secret-change-me-0123456789abcdef
```

Create an empty `backend/migrations/.gitkeep` so `readD1Migrations` has a directory to read (it returns `[]` for an empty one).

- [ ] **Step 3: Install**

Run: `pnpm install`
Expected: install ends with `Done in …`, and the workerd and esbuild postinstall scripts run. If pnpm appends a `minimumReleaseAgeExclude:` block to `pnpm-workspace.yaml` (because a pinned version is less than a day old), keep it and commit it.

- [ ] **Step 4: Write the test-environment typings and setup**

`backend/test/env.d.ts`:

```ts
import type { Env } from '../src/env';

declare module 'cloudflare:test' {
  interface ProvidedEnv extends Env {
    DEV_AUTH: string;
    TEST_MIGRATIONS: import('cloudflare:test').D1Migration[];
    TEST_SEED: string[];
  }
}
```

`backend/test/setup.ts`:

```ts
import { applyD1Migrations, env } from 'cloudflare:test';

await applyD1Migrations(env.DB, env.TEST_MIGRATIONS);
if (env.TEST_SEED.length > 0) {
  await env.DB.batch(env.TEST_SEED.map((sql) => env.DB.prepare(sql)));
}
```

- [ ] **Step 5: Write the failing test**

`backend/test/app.test.ts`:

```ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { buildApp } from '../src/app';
import { ApiError } from '../src/lib/errors';

describe('app shell', () => {
  it('serves /v1/health', async () => {
    const res = await buildApp().request('/v1/health', {}, env);
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true });
  });

  it('returns the JSON error shape for unknown routes', async () => {
    const res = await buildApp().request('/nope', {}, env);
    expect(res.status).toBe(404);
    expect(await res.json()).toEqual({ error: { code: 'not_found', message: 'No route for GET /nope' } });
  });

  it('maps ApiError and unexpected errors', async () => {
    const app = buildApp();
    app.get('/boom/api', () => {
      throw new ApiError(409, 'conflict', 'Already exists', { id: 'x' });
    });
    app.get('/boom/other', () => {
      throw new Error('kaput');
    });
    const a = await app.request('/boom/api', {}, env);
    expect(a.status).toBe(409);
    expect(await a.json()).toEqual({ error: { code: 'conflict', message: 'Already exists', details: { id: 'x' } } });
    const b = await app.request('/boom/other', {}, env);
    expect(b.status).toBe(500);
    expect(await b.json()).toEqual({ error: { code: 'internal', message: 'Internal error' } });
  });
});
```

- [ ] **Step 6: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/app.test.ts`
Expected: FAIL. The imports `../src/app` and `../src/lib/errors` cannot be resolved.

- [ ] **Step 7: Implement env, errors, http, app, index**

`backend/src/env.ts`:

```ts
export interface Env {
  DB: D1Database;
  SESSION_SECRET: string;
  APPLE_BUNDLE_ID: string;
  /** "1" only in .dev.vars and tests. Never set in production. */
  DEV_AUTH?: string;
}

export type AppEnv = { Bindings: Env; Variables: { userId: string } };
```

`backend/src/lib/errors.ts`:

```ts
import type { ErrorHandler, NotFoundHandler } from 'hono';
import type { ContentfulStatusCode } from 'hono/utils/http-status';
import { ZodError } from 'zod';

export class ApiError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
    readonly details?: unknown,
  ) {
    super(message);
    this.name = 'ApiError';
  }
}

export const badRequest = (message: string, details?: unknown) => new ApiError(400, 'bad_request', message, details);
export const unauthorized = (message = 'Unauthorized') => new ApiError(401, 'unauthorized', message);
export const forbidden = (message = 'Forbidden') => new ApiError(403, 'forbidden', message);
export const notFoundError = (message: string, details?: unknown) => new ApiError(404, 'not_found', message, details);

function errorBody(code: string, message: string, details?: unknown) {
  return { error: details === undefined ? { code, message } : { code, message, details } };
}

export const errorHandler: ErrorHandler = (err, c) => {
  if (err instanceof ApiError) {
    return c.json(errorBody(err.code, err.message, err.details), err.status as ContentfulStatusCode);
  }
  if (err instanceof ZodError) {
    return c.json(errorBody('bad_request', 'Invalid request', err.issues), 400);
  }
  console.error(err);
  return c.json(errorBody('internal', 'Internal error'), 500);
};

export const notFound: NotFoundHandler = (c) =>
  c.json(errorBody('not_found', `No route for ${c.req.method} ${c.req.path}`), 404);
```

`backend/src/lib/http.ts`:

```ts
import type { Context } from 'hono';
import type { z } from 'zod';
import { badRequest } from './errors';

/** Parses the JSON body with a zod schema. Malformed JSON and schema failures become 400 bad_request. */
export async function readJson<T extends z.ZodType>(c: Context, schema: T): Promise<z.output<T>> {
  let raw: unknown;
  try {
    raw = await c.req.json();
  } catch {
    throw badRequest('Body must be valid JSON');
  }
  const parsed = schema.safeParse(raw);
  if (!parsed.success) throw badRequest('Invalid request body', parsed.error.issues);
  return parsed.data;
}
```

Routers are added in later tasks.

`backend/src/app.ts`:

```ts
import { Hono } from 'hono';
import type { AppEnv } from './env';
import { errorHandler, notFound } from './lib/errors';

export function buildApp(): Hono<AppEnv> {
  const app = new Hono<AppEnv>();
  app.onError(errorHandler);
  app.notFound(notFound);
  app.get('/v1/health', (c) => c.json({ ok: true }));
  return app;
}
```

`backend/src/index.ts`:

```ts
import { buildApp } from './app';
import type { Env } from './env';

const app = buildApp();

export default {
  fetch: app.fetch,
  // The nightly recovery snapshot (M3) replaces this no-op.
  async scheduled(_controller: ScheduledController, _env: Env, _ctx: ExecutionContext): Promise<void> {},
} satisfies ExportedHandler<Env>;
```

- [ ] **Step 8: Generate runtime types, run the tests and the typecheck**

Run: `pnpm -C backend exec wrangler types && pnpm -C backend exec vitest run test/app.test.ts && pnpm -C backend typecheck`
Expected:
- `backend/worker-configuration.d.ts` is created (about 16k lines). Its header includes `mainModule: typeof import("./src/index")`, so generate it only after `src/index.ts` exists.
- The tests report `Test Files  1 passed (1)`, `Tests  3 passed (3)`. The stderr line `Error: kaput` is expected: the 500 path logs it.
- `tsc` prints nothing.

- [ ] **Step 9: Commit**

```bash
git add package.json pnpm-workspace.yaml pnpm-lock.yaml .gitignore backend
git commit -m "feat(backend): workspace root, Hono worker scaffold, error handling"
```

---

### Task 2: Shared lib (ids, time, json, crypto)

**Files:**
- Create: `backend/src/lib/ids.ts`, `backend/src/lib/time.ts`, `backend/src/lib/json.ts`, `backend/src/lib/crypto.ts`
- Test: `backend/test/lib.test.ts`

**Interfaces:**
- Produces: `uuidv7(nowMs?: number): string`; `isUuid(s: unknown): s is string`; `nowIso(): string`; `toIso(v: unknown): string | null`; `localDate(iso: string, timeZone: string): string`; `localToUtcIso(local: 'YYYY-MM-DDTHH:mm[:ss]', timeZone: string): string | null`; `parseJsonColumn<T>(v: unknown): T`; `toJsonColumn(v: unknown): string`; `sha256Hex(s: string): Promise<string>`; `randomToken(bytes?: number): string`.

- [ ] **Step 1: Write the failing test**

`backend/test/lib.test.ts`:

```ts
import { describe, expect, it } from 'vitest';
import { randomToken, sha256Hex } from '../src/lib/crypto';
import { isUuid, uuidv7 } from '../src/lib/ids';
import { parseJsonColumn, toJsonColumn } from '../src/lib/json';
import { localDate, localToUtcIso, nowIso, toIso } from '../src/lib/time';

describe('ids', () => {
  it('generates lowercase version-7 UUIDs with the timestamp prefix', () => {
    const id = uuidv7(Date.UTC(2026, 8, 30, 21, 4, 5, 123));
    expect(isUuid(id)).toBe(true);
    expect(id[14]).toBe('7');
    expect(['8', '9', 'a', 'b']).toContain(id[19]);
    const ms = parseInt(id.replace(/-/g, '').slice(0, 12), 16);
    expect(ms).toBe(Date.UTC(2026, 8, 30, 21, 4, 5, 123));
  });
  it('generates unique ids that sort by time', () => {
    const a = uuidv7(1_000);
    const b = uuidv7(2_000);
    expect(a < b).toBe(true);
    expect(new Set(Array.from({ length: 1000 }, () => uuidv7())).size).toBe(1000);
  });
  it('rejects non-uuids and uppercase', () => {
    expect(isUuid('barbell-bench-press')).toBe(false);
    expect(isUuid(uuidv7().toUpperCase())).toBe(false);
    expect(isUuid(42)).toBe(false);
  });
});

describe('time', () => {
  it('nowIso has millisecond precision and Z', () => {
    expect(nowIso()).toMatch(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/);
  });
  it('toIso normalises and rejects garbage', () => {
    expect(toIso('2026-09-30T21:04:05Z')).toBe('2026-09-30T21:04:05.000Z');
    expect(toIso('2026-10-01T07:04:05.123+10:00')).toBe('2026-09-30T21:04:05.123Z');
    expect(toIso('not a date')).toBeNull();
    expect(toIso('')).toBeNull();
    expect(toIso(null)).toBeNull();
  });
  it('localDate uses the zone', () => {
    expect(localDate('2026-09-30T21:04:05.123Z', 'Australia/Sydney')).toBe('2026-10-01');
    expect(localDate('2026-09-30T21:04:05.123Z', 'UTC')).toBe('2026-09-30');
  });
  it('localToUtcIso handles standard and daylight time', () => {
    // Sydney is UTC+10 in winter (AEST) and UTC+11 in summer (AEDT).
    expect(localToUtcIso('2025-07-15T09:52', 'Australia/Sydney')).toBe('2025-07-14T23:52:00.000Z');
    expect(localToUtcIso('2025-01-15T09:52', 'Australia/Sydney')).toBe('2025-01-14T22:52:00.000Z');
    expect(localToUtcIso('2025-03-28T17:29:30', 'UTC')).toBe('2025-03-28T17:29:30.000Z');
    expect(localToUtcIso('28 Mar 2025', 'UTC')).toBeNull();
  });
});

describe('json columns', () => {
  it('round-trips', () => {
    const v = [{ muscle_id: 'chest', role: 'primary' }];
    expect(parseJsonColumn(toJsonColumn(v))).toEqual(v);
    expect(parseJsonColumn(null)).toBeNull();
    expect(toJsonColumn(undefined)).toBe('null');
  });
});

describe('crypto', () => {
  it('hashes with sha-256', async () => {
    expect(await sha256Hex('abc')).toBe('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  });
  it('makes url-safe tokens', () => {
    const t = randomToken();
    expect(t).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(randomToken()).not.toBe(t);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/lib.test.ts`
Expected: FAIL. `../src/lib/crypto` (and the other lib modules) cannot be resolved.

- [ ] **Step 3: Implement**

`backend/src/lib/ids.ts`:

```ts
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** RFC 9562 UUIDv7: 48-bit Unix ms timestamp, version 7, variant 10, random tail. Lowercase. */
export function uuidv7(nowMs: number = Date.now()): string {
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  let t = nowMs;
  for (let i = 5; i >= 0; i--) {
    bytes[i] = t % 256;
    t = Math.floor(t / 256);
  }
  bytes[6] = (bytes[6]! & 0x0f) | 0x70;
  bytes[8] = (bytes[8]! & 0x3f) | 0x80;
  const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

/** True for a lowercase, hyphenated UUID of any version. */
export function isUuid(s: unknown): s is string {
  return typeof s === 'string' && UUID_RE.test(s);
}
```

`backend/src/lib/time.ts`:

```ts
export function nowIso(): string {
  return new Date().toISOString();
}

/** Normalises a date string or epoch ms to ISO-8601 UTC with milliseconds. Returns null when invalid. */
export function toIso(v: unknown): string | null {
  if (typeof v !== 'string' && typeof v !== 'number') return null;
  if (typeof v === 'string' && v.trim() === '') return null;
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
}

function zonedParts(utcMs: number, timeZone: string): Record<string, number> {
  const fmt = new Intl.DateTimeFormat('en-US', {
    timeZone,
    hourCycle: 'h23',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
  });
  const out: Record<string, number> = {};
  for (const p of fmt.formatToParts(new Date(utcMs))) {
    if (p.type !== 'literal') out[p.type] = Number(p.value);
  }
  return out;
}

/** Offset of `timeZone` from UTC at the instant `utcMs`, in ms (Sydney in winter: +36_000_000). */
function tzOffsetMs(utcMs: number, timeZone: string): number {
  const p = zonedParts(utcMs, timeZone);
  const asUtc = Date.UTC(p.year!, p.month! - 1, p.day!, p.hour!, p.minute!, p.second!);
  return asUtc - Math.floor(utcMs / 1000) * 1000;
}

/** The local calendar date (YYYY-MM-DD) of an instant in an IANA time zone. */
export function localDate(iso: string, timeZone: string): string {
  const p = zonedParts(new Date(iso).getTime(), timeZone);
  const pad = (n: number, w = 2) => String(n).padStart(w, '0');
  return `${pad(p.year!, 4)}-${pad(p.month!)}-${pad(p.day!)}`;
}

/**
 * Converts a wall-clock time in `timeZone` to a UTC ISO string.
 * `local` is `YYYY-MM-DDTHH:mm` or `YYYY-MM-DDTHH:mm:ss`. Returns null when malformed.
 */
export function localToUtcIso(local: string, timeZone: string): string | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?$/.exec(local);
  if (!m) return null;
  const [y, mo, d, h, mi, s] = m.slice(1).map((x) => Number(x ?? 0)) as [number, number, number, number, number, number];
  const naive = Date.UTC(y, mo - 1, d, h, mi, s);
  let utc = naive - tzOffsetMs(naive, timeZone);
  const second = tzOffsetMs(utc, timeZone);
  if (naive - utc !== second) utc = naive - second;
  return new Date(utc).toISOString();
}
```

`backend/src/lib/json.ts`:

```ts
/** Reads a TEXT JSON column. null/undefined stay null; non-strings are returned unchanged. */
export function parseJsonColumn<T>(v: unknown): T {
  if (v === null || v === undefined) return null as T;
  if (typeof v !== 'string') return v as T;
  return JSON.parse(v) as T;
}

/** Serialises a value for a TEXT JSON column. undefined is stored as JSON null. */
export function toJsonColumn(v: unknown): string {
  return JSON.stringify(v === undefined ? null : v);
}
```

`backend/src/lib/crypto.ts`:

```ts
export async function sha256Hex(input: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(input));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, '0')).join('');
}

/** URL-safe random token with `bytes` bytes of entropy (default 32). */
export function randomToken(bytes = 32): string {
  const buf = new Uint8Array(bytes);
  crypto.getRandomValues(buf);
  let bin = '';
  for (const b of buf) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/lib.test.ts`
Expected: `Tests  10 passed (10)`.

- [ ] **Step 5: Commit**

```bash
git add backend/src/lib backend/test/lib.test.ts
git commit -m "feat(backend): uuidv7, time zone helpers, JSON columns, hashing"
```

---

### Task 3: Migration 0001_core.sql

**Files:**
- Create: `backend/migrations/0001_core.sql` (delete `backend/migrations/.gitkeep`)
- Test: `backend/test/schema.test.ts`

**Interfaces:**
- Produces: every M1 table exactly as in contracts §4. `<SC>` is expanded to `user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0`, and every synced table gets `idx_<table>_sync`. (`exercises` keeps its nullable `user_id`, as the contract states.)

- [ ] **Step 1: Write the failing test**

`backend/test/schema.test.ts`:

```ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';

const SC = ['user_id', 'created_at', 'updated_at', 'deleted_at', 'server_seq'];
const SYNCED = ['user_settings', 'equipment_profiles', 'routine_folders', 'routines', 'workouts', 'workout_exercises', 'sets', 'exercises'];

async function columns(table: string): Promise<string[]> {
  const { results } = await env.DB.prepare(`SELECT name FROM pragma_table_info(?)`).bind(table).all<{ name: string }>();
  return results.map((r) => r.name);
}

describe('0001_core migration', () => {
  it('creates every M1 table', async () => {
    const { results } = await env.DB.prepare(
      `SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE '_cf_%' AND name <> 'd1_migrations'`,
    ).all<{ name: string }>();
    expect(results.map((r) => r.name).sort()).toEqual(
      [
        'equipment_profiles', 'exercises', 'hevy_exercise_map', 'import_jobs', 'muscles', 'reference_meta',
        'routine_folders', 'routines', 'sessions', 'sets', 'sync_counters', 'user_settings', 'users',
        'workout_exercises', 'workouts',
      ].sort(),
    );
  });

  it.each(SYNCED)('%s has the standard sync columns and a _sync index', async (table) => {
    expect(await columns(table)).toEqual(expect.arrayContaining(SC));
    const idx = await env.DB.prepare(`SELECT name FROM sqlite_master WHERE type = 'index' AND name = ?`)
      .bind(`idx_${table}_sync`)
      .first();
    expect(idx).not.toBeNull();
  });

  it('enforces one external_ref per user on workouts', async () => {
    const ins = (id: string, user: string) =>
      env.DB.prepare(
        `INSERT INTO workouts (id, name, started_at, external_ref, user_id, created_at, updated_at) VALUES (?, 'W', 'x', 'hevy:1', ?, 'x', 'x')`,
      ).bind(id, user);
    await ins('w1', 'u1').run();
    await ins('w2', 'u2').run();
    await expect(ins('w3', 'u1').run()).rejects.toThrow(/UNIQUE/);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/schema.test.ts`
Expected: FAIL. The table list is empty, `pragma_table_info` returns no columns, and the insert fails with `no such table: workouts`.

- [ ] **Step 3: Write the migration**

`backend/migrations/0001_core.sql`:

```sql
-- Eddy M1 core schema. Owned by milestone 1 (see docs/superpowers/plans/00-contracts.md §4).
-- Synced tables carry the standard sync columns: user_id, created_at, updated_at, deleted_at, server_seq.

CREATE TABLE users (id TEXT PRIMARY KEY, apple_sub TEXT NOT NULL UNIQUE, email TEXT, created_at TEXT NOT NULL);
CREATE TABLE sessions (id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id), refresh_hash TEXT NOT NULL UNIQUE,
  created_at TEXT NOT NULL, expires_at TEXT NOT NULL, revoked_at TEXT);
CREATE TABLE sync_counters (user_id TEXT PRIMARY KEY, value INTEGER NOT NULL);
CREATE TABLE reference_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);

CREATE TABLE muscles (id TEXT PRIMARY KEY, name TEXT NOT NULL, region TEXT NOT NULL,
  musclemap_ids TEXT NOT NULL, tau_h REAL NOT NULL, capacity_c REAL NOT NULL,
  weekly_target_min REAL NOT NULL, weekly_target_max REAL NOT NULL, ref_version INTEGER NOT NULL);

CREATE TABLE exercises (id TEXT PRIMARY KEY, user_id TEXT,
  name TEXT NOT NULL, source TEXT NOT NULL,
  category TEXT NOT NULL,
  equipment TEXT NOT NULL, mechanic TEXT, force TEXT, level TEXT, instructions TEXT NOT NULL,
  tracking_type TEXT NOT NULL,
  bw_factor REAL, eccentric_heavy INTEGER NOT NULL DEFAULT 0, straight_arm INTEGER NOT NULL DEFAULT 0,
  muscles TEXT NOT NULL, media TEXT NOT NULL, aliases TEXT NOT NULL, ref_version INTEGER,
  created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_exercises_sync ON exercises(user_id, server_seq);

CREATE TABLE user_settings (id TEXT PRIMARY KEY,
  units TEXT NOT NULL DEFAULT 'metric', timezone TEXT NOT NULL DEFAULT 'Australia/Sydney',
  sex TEXT, birth_year INTEGER, training_status TEXT NOT NULL DEFAULT 'trained',
  preferred_training_time TEXT NOT NULL DEFAULT '07:00', hr_rest REAL, hr_max REAL,
  protein_g_per_kg REAL NOT NULL DEFAULT 1.6, bar_kg REAL NOT NULL DEFAULT 20,
  plates TEXT NOT NULL,
  bands TEXT NOT NULL,
  default_rest_s INTEGER NOT NULL DEFAULT 120, preferences TEXT NOT NULL,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_user_settings_sync ON user_settings(user_id, server_seq);

CREATE TABLE equipment_profiles (id TEXT PRIMARY KEY, name TEXT NOT NULL, equipment TEXT NOT NULL,
  default_weekdays TEXT NOT NULL, sort INTEGER NOT NULL DEFAULT 0,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_equipment_profiles_sync ON equipment_profiles(user_id, server_seq);

CREATE TABLE routine_folders (id TEXT PRIMARY KEY, name TEXT NOT NULL, sort INTEGER NOT NULL DEFAULT 0,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_routine_folders_sync ON routine_folders(user_id, server_seq);

CREATE TABLE routines (id TEXT PRIMARY KEY, folder_id TEXT, name TEXT NOT NULL, notes TEXT, doc TEXT NOT NULL,
  sort INTEGER NOT NULL DEFAULT 0,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_routines_sync ON routines(user_id, server_seq);

CREATE TABLE workouts (id TEXT PRIMARY KEY, name TEXT NOT NULL, started_at TEXT NOT NULL, ended_at TEXT,
  routine_id TEXT, planned_workout_id TEXT, equipment_profile_id TEXT, source TEXT NOT NULL DEFAULT 'app',
  notes TEXT, external_ref TEXT,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_workouts_sync ON workouts(user_id, server_seq);
CREATE UNIQUE INDEX idx_workouts_external ON workouts(user_id, external_ref) WHERE external_ref IS NOT NULL;
CREATE INDEX idx_workouts_started ON workouts(user_id, started_at);

CREATE TABLE workout_exercises (id TEXT PRIMARY KEY, workout_id TEXT NOT NULL, exercise_id TEXT NOT NULL,
  sort INTEGER NOT NULL, superset TEXT, notes TEXT,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_workout_exercises_sync ON workout_exercises(user_id, server_seq);
CREATE INDEX idx_wex_workout ON workout_exercises(workout_id);

CREATE TABLE sets (id TEXT PRIMARY KEY, workout_exercise_id TEXT NOT NULL, sort INTEGER NOT NULL,
  type TEXT NOT NULL,
  side TEXT,
  weight_kg REAL, added_kg REAL, assist_kg REAL, reps INTEGER, hold_s REAL, duration_s REAL, distance_m REAL,
  rir INTEGER, rir_estimated INTEGER NOT NULL DEFAULT 0, completed_at TEXT, is_max_test INTEGER NOT NULL DEFAULT 0,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_sets_sync ON sets(user_id, server_seq);
CREATE INDEX idx_sets_wex ON sets(workout_exercise_id);

CREATE TABLE hevy_exercise_map (user_id TEXT NOT NULL, hevy_name TEXT NOT NULL, exercise_id TEXT NOT NULL,
  PRIMARY KEY (user_id, hevy_name));
CREATE TABLE import_jobs (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, payload TEXT NOT NULL, created_at TEXT NOT NULL);
```

Then run `rm backend/migrations/.gitkeep`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/schema.test.ts`
Expected: `Tests  10 passed (10)`.

- [ ] **Step 5: Commit**

```bash
git add -A backend/migrations backend/test/schema.test.ts
git commit -m "feat(backend): D1 migration 0001_core"
```

---

### Task 4: Sync registry and sequence allocator

**Files:**
- Create: `backend/src/db/sync-tables.ts`, `backend/src/db/seq.ts`
- Test: `backend/test/seq.test.ts`

**Interfaces:**
- Produces: `interface SyncTableDef { columns: readonly string[]; json: readonly string[]; bool: readonly string[] }`; `SYNC_TABLES: Record<string, SyncTableDef>`, which registers `user_settings, equipment_profiles, exercises, routine_folders, routines, workouts, workout_exercises, sets`; `SC_COLUMNS`; `decodeRow(def, row): Record<string, unknown>` (D1 row → wire row); `allocateSeq(db, userId, n): Promise<number>` (returns the first of `n` consecutive values).

- [ ] **Step 1: Write the failing test**

`backend/test/seq.test.ts`:

```ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { allocateSeq } from '../src/db/seq';
import { decodeRow, SYNC_TABLES } from '../src/db/sync-tables';

describe('allocateSeq', () => {
  it('hands out consecutive ranges per user', async () => {
    expect(await allocateSeq(env.DB, 'u1', 1)).toBe(1);
    expect(await allocateSeq(env.DB, 'u1', 3)).toBe(2);
    expect(await allocateSeq(env.DB, 'u1', 1)).toBe(5);
  });
  it('keeps users independent', async () => {
    expect(await allocateSeq(env.DB, 'a', 2)).toBe(1);
    expect(await allocateSeq(env.DB, 'b', 1)).toBe(1);
    expect(await allocateSeq(env.DB, 'a', 1)).toBe(3);
  });
  it('rejects n < 1', async () => {
    await expect(allocateSeq(env.DB, 'a', 0)).rejects.toThrow(/positive integer/);
  });
});

describe('SYNC_TABLES', () => {
  it('registers the M1 tables', () => {
    expect(Object.keys(SYNC_TABLES).sort()).toEqual(
      ['equipment_profiles', 'exercises', 'routine_folders', 'routines', 'sets', 'user_settings', 'workout_exercises', 'workouts'],
    );
  });
  it('matches the D1 columns exactly (registry columns + SC)', async () => {
    for (const [table, def] of Object.entries(SYNC_TABLES)) {
      const { results } = await env.DB.prepare(`SELECT name FROM pragma_table_info(?)`).bind(table).all<{ name: string }>();
      const expected = [...def.columns, 'user_id', 'created_at', 'updated_at', 'deleted_at', 'server_seq'].sort();
      expect(results.map((r) => r.name).sort(), table).toEqual(expected);
      for (const c of [...def.json, ...def.bool]) expect(def.columns, `${table}.${c}`).toContain(c);
    }
  });
  it('decodes json and bool columns', () => {
    const out = decodeRow(SYNC_TABLES.sets!, { id: 'x', rir_estimated: 1, is_max_test: 0, rir: null });
    expect(out).toEqual({ id: 'x', rir_estimated: true, is_max_test: false, rir: null });
    expect(decodeRow(SYNC_TABLES.routines!, { doc: '{"v":1}' }).doc).toEqual({ v: 1 });
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/seq.test.ts`
Expected: FAIL. `../src/db/seq` cannot be resolved.

- [ ] **Step 3: Implement**

`backend/src/db/sync-tables.ts`:

```ts
export interface SyncTableDef {
  /** Every column except the standard sync columns (SC), which the sync service handles itself. */
  columns: readonly string[];
  /** Columns stored as TEXT JSON in D1 and sent as real JSON values on the wire. */
  json: readonly string[];
  /** Columns stored as INTEGER 0/1 in D1 and sent as true/false on the wire. */
  bool: readonly string[];
}

export const SC_COLUMNS = ['user_id', 'created_at', 'updated_at', 'deleted_at', 'server_seq'] as const;

export const SYNC_TABLES: Record<string, SyncTableDef> = {
  user_settings: {
    columns: [
      'id', 'units', 'timezone', 'sex', 'birth_year', 'training_status', 'preferred_training_time', 'hr_rest', 'hr_max',
      'protein_g_per_kg', 'bar_kg', 'plates', 'bands', 'default_rest_s', 'preferences',
    ],
    json: ['plates', 'bands', 'preferences'],
    bool: [],
  },
  equipment_profiles: {
    columns: ['id', 'name', 'equipment', 'default_weekdays', 'sort'],
    json: ['equipment', 'default_weekdays'],
    bool: [],
  },
  // Custom exercises only: global reference rows (user_id NULL) are never accepted or returned by sync.
  exercises: {
    columns: [
      'id', 'name', 'source', 'category', 'equipment', 'mechanic', 'force', 'level', 'instructions', 'tracking_type',
      'bw_factor', 'eccentric_heavy', 'straight_arm', 'muscles', 'media', 'aliases', 'ref_version',
    ],
    json: ['equipment', 'instructions', 'muscles', 'media', 'aliases'],
    bool: ['eccentric_heavy', 'straight_arm'],
  },
  routine_folders: { columns: ['id', 'name', 'sort'], json: [], bool: [] },
  routines: { columns: ['id', 'folder_id', 'name', 'notes', 'doc', 'sort'], json: ['doc'], bool: [] },
  workouts: {
    columns: [
      'id', 'name', 'started_at', 'ended_at', 'routine_id', 'planned_workout_id', 'equipment_profile_id', 'source',
      'notes', 'external_ref',
    ],
    json: [],
    bool: [],
  },
  workout_exercises: { columns: ['id', 'workout_id', 'exercise_id', 'sort', 'superset', 'notes'], json: [], bool: [] },
  sets: {
    columns: [
      'id', 'workout_exercise_id', 'sort', 'type', 'side', 'weight_kg', 'added_kg', 'assist_kg', 'reps', 'hold_s',
      'duration_s', 'distance_m', 'rir', 'rir_estimated', 'completed_at', 'is_max_test',
    ],
    json: [],
    bool: ['rir_estimated', 'is_max_test'],
  },
};

/** Converts a D1 row to its wire form: JSON columns parsed, 0/1 booleans to true/false. */
export function decodeRow(def: SyncTableDef, row: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = { ...row };
  for (const col of def.json) {
    const v = out[col];
    if (typeof v === 'string') out[col] = JSON.parse(v);
  }
  for (const col of def.bool) {
    const v = out[col];
    if (v !== null && v !== undefined) out[col] = v === 1 || v === true;
  }
  return out;
}
```

`backend/src/db/seq.ts`:

```ts
/**
 * Reserves `n` consecutive server_seq values for a user and returns the first.
 * Atomic in SQLite: a single UPSERT ... RETURNING.
 */
export async function allocateSeq(db: D1Database, userId: string, n: number): Promise<number> {
  if (!Number.isInteger(n) || n < 1) throw new Error(`allocateSeq: n must be a positive integer, got ${n}`);
  const row = await db
    .prepare(
      `INSERT INTO sync_counters (user_id, value) VALUES (?1, ?2)
       ON CONFLICT(user_id) DO UPDATE SET value = value + excluded.value
       RETURNING value`,
    )
    .bind(userId, n)
    .first<{ value: number }>();
  if (!row) throw new Error('allocateSeq: counter upsert returned no row');
  return row.value - n + 1;
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/seq.test.ts`
Expected: `Tests  6 passed (6)`. The registry test proves every registered column exists in D1 and nothing is missing.

- [ ] **Step 5: Commit**

```bash
git add backend/src/db backend/test/seq.test.ts
git commit -m "feat(backend): sync table registry and per-user server_seq allocator"
```

---

### Task 5: Users and sessions (access JWT + rotating refresh token)

**Files:**
- Create: `backend/src/lib/jws.ts`, `backend/src/auth/users.ts`, `backend/src/auth/session.ts`
- Test: `backend/test/jws.test.ts`, `backend/test/session.test.ts`

**Interfaces:**
- Consumes: `allocateSeq` (Task 4); `uuidv7`, `nowIso`, `toJsonColumn`, `sha256Hex`, `randomToken` (Task 2); `ApiError`, `unauthorized` (Task 1).
- Produces: `isCompactJws(token, alg): boolean`; `findOrCreateUser(db, appleSub, email?): Promise<{ id: string; created: boolean }>`; `DEFAULT_PLATES`, `DEFAULT_BANDS`; `interface SessionTokens { access_token; refresh_token; expires_in; user_id }`; `issueSession(db, secret, userId)`; `refreshSession(db, secret, refreshToken)`; `verifyAccessToken(token, secret): Promise<{ userId; sessionId }>`; `ACCESS_TTL_S = 3600`; `REFRESH_TTL_MS` (60 days).

- [ ] **Step 1: Write the failing tests**

`backend/test/jws.test.ts`:

```ts
import { describe, expect, it } from 'vitest';
import { isCompactJws } from '../src/lib/jws';

describe('isCompactJws', () => {
  it('accepts a well-formed token with the expected alg only', () => {
    const header = btoa(JSON.stringify({ alg: 'RS256', kid: 'k' })).replace(/=+$/, '');
    expect(isCompactJws(`${header}.e30.c2ln`, 'RS256')).toBe(true);
    expect(isCompactJws(`${header}.e30.c2ln`, 'HS256')).toBe(false);
    expect(isCompactJws('not.a.jwt', 'RS256')).toBe(false);
    expect(isCompactJws('a.b', 'RS256')).toBe(false);
    expect(isCompactJws('', 'RS256')).toBe(false);
  });
});
```

`backend/test/session.test.ts`:

```ts
import { env } from 'cloudflare:test';
import { SignJWT } from 'jose';
import { describe, expect, it } from 'vitest';
import { issueSession, refreshSession, verifyAccessToken } from '../src/auth/session';
import { DEFAULT_BANDS, findOrCreateUser } from '../src/auth/users';
import { sha256Hex } from '../src/lib/crypto';
import { isUuid } from '../src/lib/ids';

const SECRET = env.SESSION_SECRET;

describe('findOrCreateUser', () => {
  it('creates a user with default settings once', async () => {
    const a = await findOrCreateUser(env.DB, 'apple-sub-1', 'a@example.com');
    const b = await findOrCreateUser(env.DB, 'apple-sub-1');
    expect(a.created).toBe(true);
    expect(b).toEqual({ id: a.id, created: false });
    expect(isUuid(a.id)).toBe(true);
    const s = await env.DB.prepare(`SELECT * FROM user_settings WHERE id = ?`).bind(a.id).first<Record<string, unknown>>();
    expect(s).toMatchObject({ user_id: a.id, units: 'metric', timezone: 'Australia/Sydney', server_seq: 1 });
    expect(JSON.parse(s!.bands as string)).toEqual(DEFAULT_BANDS);
    const u = await env.DB.prepare(`SELECT email FROM users WHERE id = ?`).bind(a.id).first<{ email: string }>();
    expect(u!.email).toBe('a@example.com');
  });
});

describe('sessions', () => {
  it('issues tokens that verify', async () => {
    const { id } = await findOrCreateUser(env.DB, 'apple-sub-2');
    const s = await issueSession(env.DB, SECRET, id);
    expect(s.expires_in).toBe(3600);
    expect(s.user_id).toBe(id);
    const v = await verifyAccessToken(s.access_token, SECRET);
    expect(v.userId).toBe(id);
    const row = await env.DB.prepare(`SELECT refresh_hash FROM sessions WHERE id = ?`).bind(v.sessionId).first<{ refresh_hash: string }>();
    expect(row!.refresh_hash).toBe(await sha256Hex(s.refresh_token));
  });

  it('rotates the refresh token and rejects the old one', async () => {
    const { id } = await findOrCreateUser(env.DB, 'apple-sub-3');
    const first = await issueSession(env.DB, SECRET, id);
    const second = await refreshSession(env.DB, SECRET, first.refresh_token);
    expect(second.refresh_token).not.toBe(first.refresh_token);
    expect((await verifyAccessToken(second.access_token, SECRET)).userId).toBe(id);
    await expect(refreshSession(env.DB, SECRET, first.refresh_token)).rejects.toMatchObject({ status: 401 });
    const third = await refreshSession(env.DB, SECRET, second.refresh_token);
    expect(third.user_id).toBe(id);
  });

  it('rejects revoked and expired sessions', async () => {
    const { id } = await findOrCreateUser(env.DB, 'apple-sub-4');
    const a = await issueSession(env.DB, SECRET, id);
    await env.DB.prepare(`UPDATE sessions SET revoked_at = '2026-01-01T00:00:00.000Z' WHERE user_id = ?`).bind(id).run();
    await expect(refreshSession(env.DB, SECRET, a.refresh_token)).rejects.toMatchObject({ status: 401 });
    const b = await issueSession(env.DB, SECRET, id);
    await env.DB.prepare(`UPDATE sessions SET expires_at = '2000-01-01T00:00:00.000Z' WHERE refresh_hash = ?`)
      .bind(await sha256Hex(b.refresh_token))
      .run();
    await expect(refreshSession(env.DB, SECRET, b.refresh_token)).rejects.toMatchObject({ status: 401 });
  });

  it('rejects tampered, foreign and expired access tokens', async () => {
    const { id } = await findOrCreateUser(env.DB, 'apple-sub-5');
    const s = await issueSession(env.DB, SECRET, id);
    await expect(verifyAccessToken(s.access_token + 'x', SECRET)).rejects.toMatchObject({ status: 401 });
    await expect(verifyAccessToken(s.access_token, 'another-secret-that-is-32-bytes-long!!')).rejects.toMatchObject({ status: 401 });
    const expired = await new SignJWT({ sid: 's' })
      .setProtectedHeader({ alg: 'HS256' })
      .setIssuer('https://api.eddy.au')
      .setAudience('eddy-api')
      .setSubject(id)
      .setIssuedAt(Math.floor(Date.now() / 1000) - 7200)
      .setExpirationTime(Math.floor(Date.now() / 1000) - 3600)
      .sign(new TextEncoder().encode(SECRET));
    await expect(verifyAccessToken(expired, SECRET)).rejects.toMatchObject({ status: 401, code: 'unauthorized' });
  });

  it('refuses to run with a short secret', async () => {
    await expect(issueSession(env.DB, 'short', 'u')).rejects.toMatchObject({ status: 500 });
  });
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `pnpm -C backend exec vitest run test/jws.test.ts test/session.test.ts`
Expected: FAIL. `../src/lib/jws`, `../src/auth/session` and `../src/auth/users` cannot be resolved.

- [ ] **Step 3: Implement**

`backend/src/lib/jws.ts`:

```ts
/**
 * Cheap structural check for a compact JWS with the expected `alg`.
 * Call it before jose's jwtVerify: jose rejects malformed input synchronously inside an async
 * function, which workerd reports as an unhandled rejection (and fails the Vitest run).
 */
export function isCompactJws(token: string, alg: string): boolean {
  const parts = token.split('.');
  if (parts.length !== 3 || parts.some((p) => !/^[A-Za-z0-9_-]+$/.test(p))) return false;
  try {
    const header: unknown = JSON.parse(atob(parts[0]!.replace(/-/g, '+').replace(/_/g, '/')));
    return typeof header === 'object' && header !== null && (header as { alg?: unknown }).alg === alg;
  } catch {
    return false;
  }
}
```

`backend/src/auth/users.ts`:

```ts
import { allocateSeq } from '../db/seq';
import { uuidv7 } from '../lib/ids';
import { toJsonColumn } from '../lib/json';
import { nowIso } from '../lib/time';

/** Plates per side of the bar. */
export const DEFAULT_PLATES = [
  { kg: 25, count: 2 },
  { kg: 20, count: 1 },
  { kg: 15, count: 1 },
  { kg: 10, count: 1 },
  { kg: 5, count: 1 },
  { kg: 2.5, count: 1 },
  { kg: 1.25, count: 1 },
];

/** Rogue Monster Band ratings (docs/research/calisthenics-progressions.md). */
export const DEFAULT_BANDS = [
  { color: 'orange', kg: 4 },
  { color: 'red', kg: 8 },
  { color: 'blue', kg: 14 },
  { color: 'green', kg: 18 },
  { color: 'black', kg: 29 },
  { color: 'purple', kg: 43 },
];

export interface UserRecord {
  id: string;
  created: boolean;
}

/**
 * Finds the user for an Apple `sub`, or creates it together with a default user_settings row
 * (id == user id) so the first sync pull delivers settings to the device.
 */
export async function findOrCreateUser(db: D1Database, appleSub: string, email?: string): Promise<UserRecord> {
  const existing = await db.prepare(`SELECT id FROM users WHERE apple_sub = ?`).bind(appleSub).first<{ id: string }>();
  if (existing) {
    if (email) await db.prepare(`UPDATE users SET email = ? WHERE id = ?`).bind(email, existing.id).run();
    return { id: existing.id, created: false };
  }
  const id = uuidv7();
  const now = nowIso();
  const seq = await allocateSeq(db, id, 1);
  await db.batch([
    db.prepare(`INSERT INTO users (id, apple_sub, email, created_at) VALUES (?, ?, ?, ?)`).bind(id, appleSub, email ?? null, now),
    db
      .prepare(
        `INSERT INTO user_settings (id, plates, bands, preferences, user_id, created_at, updated_at, server_seq)
         VALUES (?, ?, ?, '{}', ?, ?, ?, ?)`,
      )
      .bind(id, toJsonColumn(DEFAULT_PLATES), toJsonColumn(DEFAULT_BANDS), id, now, now, seq),
  ]);
  return { id, created: true };
}
```

`backend/src/auth/session.ts`:

```ts
import { jwtVerify, SignJWT } from 'jose';
import { randomToken, sha256Hex } from '../lib/crypto';
import { ApiError, unauthorized } from '../lib/errors';
import { isCompactJws } from '../lib/jws';
import { uuidv7 } from '../lib/ids';
import { nowIso } from '../lib/time';

export const ACCESS_TTL_S = 3600;
export const REFRESH_TTL_MS = 60 * 24 * 3600 * 1000;
const ISSUER = 'https://api.eddy.au';
const AUDIENCE = 'eddy-api';

export interface SessionTokens {
  access_token: string;
  refresh_token: string;
  expires_in: number;
  user_id: string;
}

function secretKey(secret: string | undefined): Uint8Array {
  if (!secret || secret.length < 32) {
    throw new ApiError(500, 'internal', 'SESSION_SECRET is not configured (need at least 32 characters)');
  }
  return new TextEncoder().encode(secret);
}

async function signAccess(secret: string, userId: string, sessionId: string): Promise<string> {
  return new SignJWT({ sid: sessionId })
    .setProtectedHeader({ alg: 'HS256', typ: 'JWT' })
    .setIssuer(ISSUER)
    .setAudience(AUDIENCE)
    .setSubject(userId)
    .setIssuedAt()
    .setExpirationTime(`${ACCESS_TTL_S}s`)
    .sign(secretKey(secret));
}

/** Creates a session row and returns a fresh access + refresh token pair. */
export async function issueSession(db: D1Database, secret: string, userId: string): Promise<SessionTokens> {
  secretKey(secret);
  const sessionId = uuidv7();
  const refresh = randomToken();
  const now = Date.now();
  await db
    .prepare(`INSERT INTO sessions (id, user_id, refresh_hash, created_at, expires_at) VALUES (?, ?, ?, ?, ?)`)
    .bind(sessionId, userId, await sha256Hex(refresh), new Date(now).toISOString(), new Date(now + REFRESH_TTL_MS).toISOString())
    .run();
  return {
    access_token: await signAccess(secret, userId, sessionId),
    refresh_token: refresh,
    expires_in: ACCESS_TTL_S,
    user_id: userId,
  };
}

/**
 * Exchanges a refresh token for a new pair. The refresh token rotates: the old one stops working.
 * Throws 401 for unknown, revoked, expired or already-rotated tokens.
 */
export async function refreshSession(db: D1Database, secret: string, refreshToken: string): Promise<SessionTokens> {
  secretKey(secret);
  const oldHash = await sha256Hex(refreshToken);
  const row = await db
    .prepare(`SELECT id, user_id, expires_at, revoked_at FROM sessions WHERE refresh_hash = ?`)
    .bind(oldHash)
    .first<{ id: string; user_id: string; expires_at: string; revoked_at: string | null }>();
  if (!row || row.revoked_at !== null || row.expires_at <= nowIso()) throw unauthorized('Invalid refresh token');
  const next = randomToken();
  const result = await db
    .prepare(`UPDATE sessions SET refresh_hash = ?, expires_at = ? WHERE id = ? AND refresh_hash = ?`)
    .bind(await sha256Hex(next), new Date(Date.now() + REFRESH_TTL_MS).toISOString(), row.id, oldHash)
    .run();
  if (result.meta.changes !== 1) throw unauthorized('Invalid refresh token');
  return {
    access_token: await signAccess(secret, row.user_id, row.id),
    refresh_token: next,
    expires_in: ACCESS_TTL_S,
    user_id: row.user_id,
  };
}

/** Verifies an access JWT. Throws 401 on any failure. */
export async function verifyAccessToken(token: string, secret: string): Promise<{ userId: string; sessionId: string }> {
  const key = secretKey(secret);
  if (!isCompactJws(token, 'HS256')) throw unauthorized('Invalid or expired access token');
  try {
    const { payload } = await jwtVerify(token, key, { issuer: ISSUER, audience: AUDIENCE, algorithms: ['HS256'] });
    if (typeof payload.sub !== 'string' || typeof payload.sid !== 'string') throw new Error('missing claims');
    return { userId: payload.sub, sessionId: payload.sid };
  } catch {
    throw unauthorized('Invalid or expired access token');
  }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/jws.test.ts test/session.test.ts`
Expected: `Tests  7 passed (7)`. There must be no `Unhandled Rejection` block.

- [ ] **Step 5: Commit**

```bash
git add backend/src/lib/jws.ts backend/src/auth/users.ts backend/src/auth/session.ts backend/test/jws.test.ts backend/test/session.test.ts
git commit -m "feat(backend): users with default settings, HS256 access tokens, rotating refresh tokens"
```

---

### Task 6: Apple identity token verification

**Files:**
- Create: `backend/src/auth/apple.ts`
- Create: `backend/test/apple-keys.ts` (test helper: local RS256 JWKS)
- Test: `backend/test/apple.test.ts`

**Interfaces:**
- Consumes: `isCompactJws` (Task 5), `ApiError`, `unauthorized` (Task 1).
- Produces: `verifyAppleIdentityToken(token: string, audience: string | string[]): Promise<{ sub: string; email?: string }>`, `APPLE_ISSUER`, `setAppleKeySetForTesting(ks: JWTVerifyGetKey | null)`. Test helpers: `installTestAppleKeys()`, `removeTestAppleKeys()`, `appleToken(claims?, { foreignKey?, aud?, iss?, exp?, sub? })`.
- Errors: invalid token → 401 `unauthorized`; Apple JWKS unreachable or timed out → 502 `upstream_error`.

- [ ] **Step 1: Write the test helper and the failing test**

`backend/test/apple-keys.ts`:

```ts
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT, type JWK } from 'jose';
import { setAppleKeySetForTesting } from '../src/auth/apple';

let privateKey: CryptoKey | null = null;
let otherPrivateKey: CryptoKey | null = null;

/** Replaces Apple's JWKS with a locally generated RS256 key (kid "test-kid"). Call in beforeAll. */
export async function installTestAppleKeys(): Promise<void> {
  const pair = await generateKeyPair('RS256');
  privateKey = pair.privateKey;
  otherPrivateKey = (await generateKeyPair('RS256')).privateKey;
  const jwk: JWK = { ...(await exportJWK(pair.publicKey)), kid: 'test-kid', alg: 'RS256', use: 'sig' };
  setAppleKeySetForTesting(createLocalJWKSet({ keys: [jwk] }));
}

/** Restores the real Apple JWKS. Call in afterAll. */
export function removeTestAppleKeys(): void {
  setAppleKeySetForTesting(null);
}

export interface AppleTokenOptions {
  /** Sign with a key that is not in the JWKS. */
  foreignKey?: boolean;
  aud?: string;
  iss?: string;
  /** Expiry, epoch seconds. */
  exp?: number;
  sub?: string;
}

/** A Sign in with Apple identity token signed by the test key. */
export async function appleToken(claims: Record<string, unknown> = {}, opts: AppleTokenOptions = {}): Promise<string> {
  const key = opts.foreignKey ? otherPrivateKey : privateKey;
  if (!key) throw new Error('call installTestAppleKeys() first');
  const now = Math.floor(Date.now() / 1000);
  return new SignJWT({ email: 'ed@example.com', ...claims })
    .setProtectedHeader({ alg: 'RS256', kid: 'test-kid' })
    .setIssuer(opts.iss ?? 'https://appleid.apple.com')
    .setAudience(opts.aud ?? 'au.eddy.app')
    .setSubject(opts.sub ?? '001234.abcdef.1234')
    .setIssuedAt(now - 10)
    .setExpirationTime(opts.exp ?? now + 600)
    .sign(key);
}
```

`backend/test/apple.test.ts`:

```ts
import { SignJWT } from 'jose';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { verifyAppleIdentityToken } from '../src/auth/apple';
import { appleToken, installTestAppleKeys, removeTestAppleKeys } from './apple-keys';

beforeAll(installTestAppleKeys);
afterAll(removeTestAppleKeys);

describe('verifyAppleIdentityToken', () => {
  it('accepts a valid token and returns sub and email', async () => {
    expect(await verifyAppleIdentityToken(await appleToken(), 'au.eddy.app')).toEqual({
      sub: '001234.abcdef.1234',
      email: 'ed@example.com',
    });
  });

  it('omits email when the token has none', async () => {
    expect(await verifyAppleIdentityToken(await appleToken({ email: undefined }), 'au.eddy.app')).toEqual({
      sub: '001234.abcdef.1234',
    });
  });

  it.each([
    ['wrong audience', { aud: 'com.someone.else' }],
    ['wrong issuer', { iss: 'https://evil.example.com' }],
    ['expired', { exp: Math.floor(Date.now() / 1000) - 60 }],
    ['signed by a key not in the JWKS', { foreignKey: true }],
  ])('rejects a token with %s', async (_name, opts) => {
    await expect(verifyAppleIdentityToken(await appleToken({}, opts), 'au.eddy.app')).rejects.toMatchObject({
      status: 401,
      code: 'unauthorized',
    });
  });

  it('rejects garbage and wrong algorithms without calling jose', async () => {
    await expect(verifyAppleIdentityToken('not.a.jwt', 'au.eddy.app')).rejects.toMatchObject({ status: 401 });
    await expect(verifyAppleIdentityToken('', 'au.eddy.app')).rejects.toMatchObject({ status: 401 });
    const hs = await new SignJWT({}).setProtectedHeader({ alg: 'HS256' }).sign(new TextEncoder().encode('k'.repeat(32)));
    await expect(verifyAppleIdentityToken(hs, 'au.eddy.app')).rejects.toMatchObject({ status: 401 });
  });

  it('accepts any of several audiences (app bundle ID or web Services ID)', async () => {
    const t = await appleToken({}, { aud: 'au.eddy.web' });
    expect((await verifyAppleIdentityToken(t, ['au.eddy.app', 'au.eddy.web'])).sub).toBe('001234.abcdef.1234');
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/apple.test.ts`
Expected: FAIL. `../src/auth/apple` cannot be resolved.

- [ ] **Step 3: Implement**

`jwtVerify` with a `createRemoteJWKSet` resolver fetches `https://appleid.apple.com/auth/keys`, caches it, and picks the key by `kid`. Tests swap in a `createLocalJWKSet`. Tests call `verifyAppleIdentityToken` in the same module graph as the app, so the override applies to route tests too.

`backend/src/auth/apple.ts`:

```ts
import { createRemoteJWKSet, errors, jwtVerify, type JWTVerifyGetKey } from 'jose';
import { ApiError, unauthorized } from '../lib/errors';
import { isCompactJws } from '../lib/jws';

export const APPLE_ISSUER = 'https://appleid.apple.com';
const APPLE_JWKS_URL = new URL('https://appleid.apple.com/auth/keys');

let keySet: JWTVerifyGetKey | null = null;

/** Tests inject a local JWKS here. Pass null to go back to Apple's published keys. */
export function setAppleKeySetForTesting(ks: JWTVerifyGetKey | null): void {
  keySet = ks;
}

function appleKeySet(): JWTVerifyGetKey {
  keySet ??= createRemoteJWKSet(APPLE_JWKS_URL);
  return keySet;
}

/**
 * Verifies a Sign in with Apple identity token: RS256 signature against Apple's JWKS,
 * issuer https://appleid.apple.com, audience = our bundle ID (or Services ID for web), not expired.
 */
export async function verifyAppleIdentityToken(
  token: string,
  audience: string | string[],
): Promise<{ sub: string; email?: string }> {
  if (!isCompactJws(token, 'RS256')) throw unauthorized('Invalid Apple identity token');
  try {
    const { payload } = await jwtVerify(token, appleKeySet(), {
      issuer: APPLE_ISSUER,
      audience,
      algorithms: ['RS256'],
    });
    if (typeof payload.sub !== 'string' || payload.sub.length === 0) throw unauthorized('Apple token has no subject');
    const email = typeof payload.email === 'string' ? payload.email : undefined;
    return email ? { sub: payload.sub, email } : { sub: payload.sub };
  } catch (err) {
    if (err instanceof ApiError) throw err;
    if (err instanceof errors.JWKSTimeout) throw new ApiError(502, 'upstream_error', 'Apple key service timed out');
    if (err instanceof errors.JOSEError) throw unauthorized('Invalid Apple identity token');
    throw new ApiError(502, 'upstream_error', 'Could not reach Apple key service');
  }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/apple.test.ts`
Expected: `Tests  8 passed (8)`, with no `Unhandled Rejection`.

- [ ] **Step 5: Commit**

```bash
git add backend/src/auth/apple.ts backend/test/apple-keys.ts backend/test/apple.test.ts
git commit -m "feat(backend): verify Sign in with Apple identity tokens against Apple JWKS"
```

---

### Task 7: Auth routes, requireUser middleware, test helpers

**Files:**
- Create: `backend/src/auth/middleware.ts`, `backend/src/auth/routes.ts`, `backend/test/helpers.ts`
- Modify: `backend/src/app.ts` (mount `/v1/auth`)
- Test: `backend/test/auth.test.ts`

**Interfaces:**
- Consumes: Tasks 1, 5, 6.
- Produces: `requireUser: MiddlewareHandler<AppEnv>` (sets `c.var.userId`; 401 otherwise); `authRoutes` (`POST /apple {identity_token, email?}`, `POST /refresh {refresh_token}`, `POST /dev {apple_sub}`, which is 404 unless `DEV_AUTH === "1"`). All three return `SessionTokens`. Test helpers: `type FetchLike = (path, init?) => Promise<Response>`; `api: FetchLike` (in-process app with test bindings); `authed(fetchFn, accessToken): FetchLike`; `createTestUser(env?, appleSub?): Promise<{ userId; accessToken; refreshToken }>`; `jsonBody(body, method = 'POST'): RequestInit`.
- Convention for later tasks: every protected router calls `router.use('*', requireUser)` itself.

- [ ] **Step 1: Write the test helpers and the failing test**

`backend/test/helpers.ts`:

```ts
import { env } from 'cloudflare:test';
import { buildApp } from '../src/app';
import { issueSession } from '../src/auth/session';
import { findOrCreateUser } from '../src/auth/users';
import type { Env } from '../src/env';

export type FetchLike = (path: string, init?: RequestInit) => Promise<Response>;

const app = buildApp();

/** Calls the Hono app in-process with the test bindings. */
export const api: FetchLike = async (path, init) => app.request(path, init, env);

/** Wraps a fetch so every request carries the bearer token. */
export function authed(fetchFn: FetchLike, accessToken: string): FetchLike {
  return (path, init = {}) => {
    const headers = new Headers(init.headers);
    headers.set('Authorization', `Bearer ${accessToken}`);
    return fetchFn(path, { ...init, headers });
  };
}

export async function createTestUser(
  e: Env = env,
  appleSub = `test-${crypto.randomUUID()}`,
): Promise<{ userId: string; accessToken: string; refreshToken: string }> {
  const { id } = await findOrCreateUser(e.DB, appleSub);
  const s = await issueSession(e.DB, e.SESSION_SECRET, id);
  return { userId: id, accessToken: s.access_token, refreshToken: s.refresh_token };
}

export function jsonBody(body: unknown, method = 'POST'): RequestInit {
  return { method, headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) };
}
```

`backend/test/auth.test.ts`:

```ts
import { env } from 'cloudflare:test';
import { Hono } from 'hono';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { requireUser } from '../src/auth/middleware';
import type { AppEnv } from '../src/env';
import { errorHandler } from '../src/lib/errors';
import { appleToken, installTestAppleKeys, removeTestAppleKeys } from './apple-keys';
import { api, authed, createTestUser, jsonBody } from './helpers';

beforeAll(installTestAppleKeys);
afterAll(removeTestAppleKeys);

interface Tokens {
  access_token: string;
  refresh_token: string;
  expires_in: number;
  user_id: string;
}

describe('POST /v1/auth/apple', () => {
  it('signs in, and the same Apple user gets the same account next time', async () => {
    const r1 = await api('/v1/auth/apple', jsonBody({ identity_token: await appleToken() }));
    expect(r1.status).toBe(200);
    const b1 = await r1.json<Tokens>();
    expect(b1.expires_in).toBe(3600);
    expect(b1.refresh_token.length).toBeGreaterThan(20);
    const r2 = await api('/v1/auth/apple', jsonBody({ identity_token: await appleToken() }));
    expect((await r2.json<Tokens>()).user_id).toBe(b1.user_id);
  });

  it('returns 401 for a bad token and 400 for a bad body', async () => {
    const bad = await api('/v1/auth/apple', jsonBody({ identity_token: await appleToken({}, { aud: 'x' }) }));
    expect(bad.status).toBe(401);
    expect((await bad.json<{ error: { code: string } }>()).error.code).toBe('unauthorized');
    expect((await api('/v1/auth/apple', jsonBody({}))).status).toBe(400);
    expect((await api('/v1/auth/apple', { method: 'POST', body: '{' })).status).toBe(400);
  });
});

describe('POST /v1/auth/refresh', () => {
  it('rotates tokens; the old refresh token stops working', async () => {
    const u = await createTestUser();
    const r = await api('/v1/auth/refresh', jsonBody({ refresh_token: u.refreshToken }));
    expect(r.status).toBe(200);
    expect((await r.json<Tokens>()).user_id).toBe(u.userId);
    expect((await api('/v1/auth/refresh', jsonBody({ refresh_token: u.refreshToken }))).status).toBe(401);
  });
});

describe('POST /v1/auth/dev', () => {
  it('signs in by apple_sub when DEV_AUTH=1', async () => {
    const r = await api('/v1/auth/dev', jsonBody({ apple_sub: 'dev-user' }));
    expect(r.status).toBe(200);
    const again = await api('/v1/auth/dev', jsonBody({ apple_sub: 'dev-user' }));
    expect((await again.json<Tokens>()).user_id).toBe((await r.json<Tokens>()).user_id);
  });

  it('is 404 when DEV_AUTH is not set', async () => {
    const { buildApp } = await import('../src/app');
    const r = await buildApp().request('/v1/auth/dev', jsonBody({ apple_sub: 'x' }), { ...env, DEV_AUTH: undefined });
    expect(r.status).toBe(404);
  });
});

describe('requireUser', () => {
  const app = new Hono<AppEnv>();
  app.onError(errorHandler);
  app.use('/p/*', requireUser);
  app.get('/p/me', (c) => c.json({ user_id: c.var.userId }));
  const call = async (path: string, init?: RequestInit) => app.request(path, init, env);

  it('sets userId from a valid token', async () => {
    const u = await createTestUser();
    expect(await (await authed(call, u.accessToken)('/p/me')).json()).toEqual({ user_id: u.userId });
  });

  it('rejects missing and invalid tokens with 401', async () => {
    expect((await call('/p/me')).status).toBe(401);
    expect((await authed(call, 'nope')('/p/me')).status).toBe(401);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/auth.test.ts`
Expected: FAIL. `../src/auth/middleware` cannot be resolved.

- [ ] **Step 3: Implement the middleware and routes**

`backend/src/auth/middleware.ts`:

```ts
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { unauthorized } from '../lib/errors';
import { verifyAccessToken } from './session';

/** Requires `Authorization: Bearer <access JWT>` and sets `c.var.userId`. */
export const requireUser: MiddlewareHandler<AppEnv> = async (c, next) => {
  const match = /^Bearer\s+(\S+)$/i.exec(c.req.header('Authorization') ?? '');
  if (!match) throw unauthorized('Missing bearer token');
  const { userId } = await verifyAccessToken(match[1]!, c.env.SESSION_SECRET);
  c.set('userId', userId);
  await next();
};
```

`backend/src/auth/routes.ts`:

```ts
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { notFoundError } from '../lib/errors';
import { readJson } from '../lib/http';
import { verifyAppleIdentityToken } from './apple';
import { issueSession, refreshSession } from './session';
import { findOrCreateUser } from './users';

const AppleBody = z.object({ identity_token: z.string().min(1), email: z.email().optional() });
const RefreshBody = z.object({ refresh_token: z.string().min(1) });
const DevBody = z.object({ apple_sub: z.string().min(1).max(200) });

export const authRoutes = new Hono<AppEnv>();

authRoutes.post('/apple', async (c) => {
  const body = await readJson(c, AppleBody);
  const apple = await verifyAppleIdentityToken(body.identity_token, c.env.APPLE_BUNDLE_ID);
  const user = await findOrCreateUser(c.env.DB, apple.sub, apple.email ?? body.email);
  return c.json(await issueSession(c.env.DB, c.env.SESSION_SECRET, user.id));
});

authRoutes.post('/refresh', async (c) => {
  const body = await readJson(c, RefreshBody);
  return c.json(await refreshSession(c.env.DB, c.env.SESSION_SECRET, body.refresh_token));
});

authRoutes.post('/dev', async (c) => {
  if (c.env.DEV_AUTH !== '1') throw notFoundError(`No route for POST ${c.req.path}`);
  const body = await readJson(c, DevBody);
  const user = await findOrCreateUser(c.env.DB, body.apple_sub);
  return c.json(await issueSession(c.env.DB, c.env.SESSION_SECRET, user.id));
});
```

Replace `backend/src/app.ts` with:

```ts
import { Hono } from 'hono';
import { authRoutes } from './auth/routes';
import type { AppEnv } from './env';
import { errorHandler, notFound } from './lib/errors';

export function buildApp(): Hono<AppEnv> {
  const app = new Hono<AppEnv>();
  app.onError(errorHandler);
  app.notFound(notFound);
  app.get('/v1/health', (c) => c.json({ ok: true }));
  app.route('/v1/auth', authRoutes);
  return app;
}
```

- [ ] **Step 4: Run the whole backend suite**

Run: `pnpm -C backend exec vitest run && pnpm -C backend typecheck`
Expected: `Test Files  8 passed (8)`, `Tests  51 passed (51)`. tsc is clean.

- [ ] **Step 5: Commit**

```bash
git add backend/src/auth/middleware.ts backend/src/auth/routes.ts backend/src/app.ts backend/test/helpers.ts backend/test/auth.test.ts
git commit -m "feat(backend): /v1/auth apple, refresh and dev sign-in; requireUser middleware"
```

---

### Task 8: Sync service (applyChanges, pullChanges)

**Files:**
- Create: `backend/src/shared/template-doc.ts`, `backend/src/sync/protocol.ts`, `backend/src/sync/service.ts`
- Test: `backend/test/sync-service.test.ts`

**Interfaces:**
- Consumes: `SYNC_TABLES`, `decodeRow`, `allocateSeq` (Task 4); `isUuid`, `toIso`, `toJsonColumn` (Task 2); `createTestUser` (Task 7).
- Produces: `TemplateDoc`, `TemplateBlock`, `TemplateItem`, `TemplateSet` (zod + types, contracts §8); `SyncChange`, `SyncRequest`, `SyncResponse`, `Rejection` (zod + types); `MAX_PUSH = 500`; `MAX_PULL = 1000`; `applyChanges(db, userId, changes): Promise<{ applied: number; rejected: Rejection[] }>`; `pullChanges(db, userId, cursor, limit = 1000): Promise<{ cursor: number; has_more: boolean; changes: SyncChange[] }>`.
- Rules implemented (contracts §5):
  1. Unknown table → rejected; unknown columns are ignored.
  2. `user_id` is forced to the caller.
  3. A row owned by someone else (including global exercises) → `forbidden`.
  4. LWW with `>=`; an older row is skipped silently.
  5. A fresh `server_seq` per applied row.
  6. Pull ordered by `server_seq`, limit 1000, `has_more`.
  7. Tombstones sync like any other row.
- Existing rows get an `UPDATE`, new rows an `INSERT`. Not an UPSERT: SQLite checks NOT NULL on the proposed insert row before conflict resolution, so a partial row could never update an existing one.

- [ ] **Step 1: Write the failing test**

`backend/test/sync-service.test.ts`:

```ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { applyChanges, pullChanges } from '../src/sync/service';
import { createTestUser } from './helpers';

const T1 = '2026-09-30T10:00:00.000Z';
const T2 = '2026-09-30T11:00:00.000Z';
const T0 = '2026-09-30T09:00:00.000Z';

function folder(id: string, name: string, updated_at: string, extra: Record<string, unknown> = {}) {
  return { table: 'routine_folders', row: { id, name, sort: 0, created_at: T0, updated_at, ...extra } };
}

async function getFolder(id: string) {
  return env.DB.prepare(`SELECT * FROM routine_folders WHERE id = ?`).bind(id).first<Record<string, unknown>>();
}

describe('applyChanges', () => {
  it('inserts a new row, forcing user_id and assigning server_seq', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    const res = await applyChanges(env.DB, userId, [folder(id, 'Push', T1, { user_id: 'someone-else', server_seq: 999 })]);
    expect(res).toEqual({ applied: 1, rejected: [] });
    const row = await getFolder(id);
    expect(row).toMatchObject({ name: 'Push', user_id: userId, created_at: T0, updated_at: T1, deleted_at: null });
    expect(row!.server_seq).toBe(2); // seq 1 went to the default user_settings row
  });

  it('last writer wins: newer and equal updated_at apply, older is skipped without rejection', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    await applyChanges(env.DB, userId, [folder(id, 'A', T1)]);
    expect(await applyChanges(env.DB, userId, [folder(id, 'older', T0)])).toEqual({ applied: 0, rejected: [] });
    expect((await getFolder(id))!.name).toBe('A');
    await applyChanges(env.DB, userId, [folder(id, 'same-time', T1)]);
    expect((await getFolder(id))!.name).toBe('same-time');
    await applyChanges(env.DB, userId, [folder(id, 'newer', T2)]);
    expect(await getFolder(id)).toMatchObject({ name: 'newer', updated_at: T2, created_at: T0 });
  });

  it('is idempotent on retry: same row twice leaves one row with the same content', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    await applyChanges(env.DB, userId, [folder(id, 'Legs', T1)]);
    await applyChanges(env.DB, userId, [folder(id, 'Legs', T1)]);
    const { results } = await env.DB.prepare(`SELECT name FROM routine_folders WHERE id = ?`).bind(id).all();
    expect(results).toEqual([{ name: 'Legs' }]);
  });

  it('rejects another user row as forbidden and leaves it untouched', async () => {
    const a = await createTestUser();
    const b = await createTestUser();
    const id = uuidv7();
    await applyChanges(env.DB, a.userId, [folder(id, 'Mine', T1)]);
    const res = await applyChanges(env.DB, b.userId, [folder(id, 'Stolen', T2)]);
    expect(res.rejected).toEqual([{ table: 'routine_folders', id, reason: 'forbidden' }]);
    expect(await getFolder(id)).toMatchObject({ name: 'Mine', user_id: a.userId });
  });

  it('rejects writes to global reference exercises', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    await env.DB.prepare(
      `INSERT INTO exercises (id, user_id, name, source, category, equipment, instructions, tracking_type, muscles, media, aliases, created_at, updated_at)
       VALUES (?, NULL, 'Ref', 'curated', 'strength', '[]', '[]', 'weight_reps', '[]', '[]', '[]', ?, ?)`,
    ).bind(id, T0, T0).run();
    const res = await applyChanges(env.DB, userId, [{ table: 'exercises', row: { id, name: 'Mine now', updated_at: T2 } }]);
    expect(res.rejected[0]).toMatchObject({ id, reason: 'forbidden' });
  });

  it('rejects unknown tables, bad ids, bad timestamps and bad values', async () => {
    const { userId } = await createTestUser();
    const res = await applyChanges(env.DB, userId, [
      { table: 'users', row: { id: uuidv7(), updated_at: T1 } },
      { table: 'routine_folders', row: { id: 'not-a-uuid', name: 'x', updated_at: T1 } },
      { table: 'routine_folders', row: { id: uuidv7(), name: 'x', updated_at: 'yesterday' } },
      { table: 'routine_folders', row: { id: uuidv7(), name: { nested: true }, updated_at: T1 } },
      { table: 'sets', row: { id: uuidv7(), is_max_test: 'yes', updated_at: T1 } },
      { table: 'user_settings', row: { id: uuidv7(), updated_at: T1, plates: [], bands: [], preferences: {} } },
    ]);
    expect(res.applied).toBe(0);
    expect(res.rejected.map((r) => r.reason)).toEqual([
      'unknown_table',
      'invalid_id',
      'invalid_updated_at',
      'invalid_value:name',
      'invalid_value:is_max_test',
      'forbidden',
    ]);
  });

  it('collapses the same row pushed twice in one request to the newest version', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    const res = await applyChanges(env.DB, userId, [folder(id, 'newest', T2), folder(id, 'stale', T1)]);
    expect(res).toEqual({ applied: 1, rejected: [] });
    expect((await getFolder(id))!.name).toBe('newest');
  });

  it('ignores unknown columns', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    const res = await applyChanges(env.DB, userId, [folder(id, 'F', T1, { colour: 'red', 'x; DROP TABLE users': 1 })]);
    expect(res).toEqual({ applied: 1, rejected: [] });
  });

  it('stores json and bool columns and returns them as real values', async () => {
    const { userId } = await createTestUser();
    const profileId = uuidv7();
    const setId = uuidv7();
    await applyChanges(env.DB, userId, [
      { table: 'equipment_profiles', row: { id: profileId, name: 'Home', equipment: ['dumbbell', 'pull_up_bar'], default_weekdays: [6, 7], updated_at: T1 } },
      { table: 'sets', row: { id: setId, workout_exercise_id: uuidv7(), sort: 0, type: 'normal', reps: 8, rir: 2, rir_estimated: true, is_max_test: false, updated_at: T1 } },
    ]);
    const raw = await env.DB.prepare(`SELECT equipment FROM equipment_profiles WHERE id = ?`).bind(profileId).first<{ equipment: string }>();
    expect(raw!.equipment).toBe('["dumbbell","pull_up_bar"]');
    const pulled = await pullChanges(env.DB, userId, 1);
    expect(pulled.changes.map((c) => c.table)).toEqual(['equipment_profiles', 'sets']);
    expect(pulled.changes[0]!.row).toMatchObject({ equipment: ['dumbbell', 'pull_up_bar'], default_weekdays: [6, 7] });
    expect(pulled.changes[1]!.row).toMatchObject({ rir_estimated: true, is_max_test: false, reps: 8 });
  });

  it('keeps the good rows when one row violates a constraint', async () => {
    const { userId } = await createTestUser();
    const good = uuidv7();
    const bad = uuidv7();
    const res = await applyChanges(env.DB, userId, [
      folder(good, 'Good', T1),
      { table: 'routine_folders', row: { id: bad, updated_at: T1 } }, // name is NOT NULL
    ]);
    expect(res.applied).toBe(1);
    expect(res.rejected).toHaveLength(1);
    expect(res.rejected[0]).toMatchObject({ id: bad });
    expect(res.rejected[0]!.reason).toMatch(/^constraint: .*NOT NULL/);
    expect(await getFolder(good)).not.toBeNull();
  });

  it('syncs tombstones like any other row', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    await applyChanges(env.DB, userId, [folder(id, 'Old', T1)]);
    await applyChanges(env.DB, userId, [folder(id, 'Old', T2, { deleted_at: T2 })]);
    expect((await getFolder(id))!.deleted_at).toBe(T2);
    const pulled = await pullChanges(env.DB, userId, 0);
    expect(pulled.changes.find((c) => c.row.id === id)!.row.deleted_at).toBe(T2);
  });

  it('validates routine docs', async () => {
    const { userId } = await createTestUser();
    const good = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'pullups', sets: [{ type: 'normal', reps_min: 5, reps_max: 8 }] }] }] };
    const res = await applyChanges(env.DB, userId, [
      { table: 'routines', row: { id: uuidv7(), name: 'Pull', doc: good, updated_at: T1 } },
      { table: 'routines', row: { id: uuidv7(), name: 'Bad', doc: { v: 2 }, updated_at: T1 } },
    ]);
    expect(res.applied).toBe(1);
    expect(res.rejected.map((r) => r.reason)).toEqual(['invalid_doc']);
  });

  it('keeps a partial update from wiping columns it did not send', async () => {
    const { userId } = await createTestUser();
    // The default settings row was stamped with the real clock at sign-up, so use a later time.
    const later = new Date(Date.now() + 60_000).toISOString();
    await applyChanges(env.DB, userId, [{ table: 'user_settings', row: { id: userId, timezone: 'Europe/London', updated_at: later } }]);
    const s = await env.DB.prepare(`SELECT timezone, units, bands FROM user_settings WHERE id = ?`).bind(userId).first<Record<string, string>>();
    expect(s!.timezone).toBe('Europe/London');
    expect(s!.units).toBe('metric');
    expect(JSON.parse(s!.bands!)).toHaveLength(6);
  });
});

describe('pullChanges', () => {
  it('pages by server_seq with has_more', async () => {
    const { userId } = await createTestUser();
    const changes = Array.from({ length: 5 }, (_, i) => folder(uuidv7(), `F${i}`, T1));
    await applyChanges(env.DB, userId, changes);
    const p1 = await pullChanges(env.DB, userId, 0, 3);
    expect(p1.has_more).toBe(true);
    expect(p1.changes).toHaveLength(3);
    expect(p1.changes[0]!.table).toBe('user_settings');
    const p2 = await pullChanges(env.DB, userId, p1.cursor, 3);
    expect(p2.has_more).toBe(false);
    expect(p2.changes.map((c) => c.row.name)).toEqual(['F2', 'F3', 'F4']);
    expect(p2.cursor).toBe(6);
    const p3 = await pullChanges(env.DB, userId, p2.cursor, 3);
    expect(p3).toEqual({ cursor: 6, has_more: false, changes: [] });
  });

  it('never returns another user rows or global exercises', async () => {
    const a = await createTestUser();
    const b = await createTestUser();
    await applyChanges(env.DB, a.userId, [folder(uuidv7(), 'A only', T1)]);
    const pulled = await pullChanges(env.DB, b.userId, 0);
    expect(pulled.changes.every((c) => c.row.user_id === b.userId)).toBe(true);
    expect(pulled.changes.some((c) => c.table === 'exercises')).toBe(false);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/sync-service.test.ts`
Expected: FAIL. `../src/sync/service` cannot be resolved.

- [ ] **Step 3: Implement**

`backend/src/shared/template-doc.ts`:

```ts
import { z } from 'zod';

export const TemplateSet = z.object({
  type: z.enum(['warmup', 'normal', 'drop', 'failure', 'negative']),
  reps_min: z.number().int().optional(),
  reps_max: z.number().int().optional(),
  weight_kg: z.number().optional(),
  added_kg: z.number().optional(),
  assist_kg: z.number().optional(),
  hold_s: z.number().optional(),
  duration_s: z.number().optional(),
  distance_m: z.number().optional(),
  rir_target: z.number().int().min(0).max(5).optional(),
});
export const TemplateItem = z.object({
  exercise_id: z.string(),
  superset: z.string().optional(),
  rest_s: z.number().int().optional(),
  notes: z.string().optional(),
  sets: z.array(TemplateSet).min(1),
});
export const TemplateBlock = z.object({ kind: z.enum(['warmup', 'main', 'cooldown']), items: z.array(TemplateItem) });
export const TemplateDoc = z.object({ v: z.literal(1), guided: z.boolean().optional(), blocks: z.array(TemplateBlock).min(1) });

export type TemplateSet = z.infer<typeof TemplateSet>;
export type TemplateItem = z.infer<typeof TemplateItem>;
export type TemplateBlock = z.infer<typeof TemplateBlock>;
export type TemplateDoc = z.infer<typeof TemplateDoc>;
```

`backend/src/sync/protocol.ts`:

```ts
import { z } from 'zod';

export const MAX_PUSH = 500;
export const MAX_PULL = 1000;

export const SyncChange = z.object({ table: z.string().min(1), row: z.record(z.string(), z.unknown()) });
export const SyncRequest = z.object({
  cursor: z.number().int().min(0),
  changes: z.array(SyncChange).max(MAX_PUSH),
});
export const Rejection = z.object({ table: z.string(), id: z.string(), reason: z.string() });
export const SyncResponse = z.object({
  cursor: z.number().int().min(0),
  has_more: z.boolean(),
  changes: z.array(SyncChange),
  rejected: z.array(Rejection),
});

export type SyncChange = z.infer<typeof SyncChange>;
export type SyncRequest = z.infer<typeof SyncRequest>;
export type Rejection = z.infer<typeof Rejection>;
export type SyncResponse = z.infer<typeof SyncResponse>;
```

`backend/src/sync/service.ts`:

```ts
import { allocateSeq } from '../db/seq';
import { decodeRow, SYNC_TABLES, type SyncTableDef } from '../db/sync-tables';
import { isUuid } from '../lib/ids';
import { toJsonColumn } from '../lib/json';
import { toIso } from '../lib/time';
import { TemplateDoc } from '../shared/template-doc';
import { MAX_PULL, type Rejection, type SyncChange } from './protocol';

/** Extra per-table checks on the decoded wire row. Return a rejection reason, or null when valid. */
const ROW_VALIDATORS: Record<string, (row: Record<string, unknown>) => string | null> = {
  routines: (row) => (!('doc' in row) || TemplateDoc.safeParse(row.doc).success ? null : 'invalid_doc'),
};

interface Candidate {
  table: string;
  def: SyncTableDef;
  id: string;
  updatedAt: string;
  /** Column → D1 value, only for columns present in the incoming row (plus SC columns). */
  values: Map<string, unknown>;
}

type Encoded = { ok: true; candidate: Candidate } | { ok: false; reason: string };

function encodeValue(def: SyncTableDef, col: string, v: unknown): { ok: true; value: unknown } | { ok: false } {
  if (def.json.includes(col)) return { ok: true, value: v === null ? null : toJsonColumn(v) };
  if (def.bool.includes(col)) {
    if (v === null) return { ok: true, value: null };
    if (v === true || v === 1) return { ok: true, value: 1 };
    if (v === false || v === 0) return { ok: true, value: 0 };
    return { ok: false };
  }
  if (v === null || typeof v === 'string' || (typeof v === 'number' && Number.isFinite(v))) return { ok: true, value: v };
  if (typeof v === 'boolean') return { ok: true, value: v ? 1 : 0 };
  return { ok: false };
}

function encode(userId: string, change: SyncChange): Encoded {
  const def = SYNC_TABLES[change.table];
  if (!def) return { ok: false, reason: 'unknown_table' };
  const row = change.row;
  const id = row.id;
  if (!isUuid(id)) return { ok: false, reason: 'invalid_id' };
  if (change.table === 'user_settings' && id !== userId) return { ok: false, reason: 'forbidden' };
  const updatedAt = toIso(row.updated_at);
  if (!updatedAt) return { ok: false, reason: 'invalid_updated_at' };
  const createdAt = row.created_at === undefined ? updatedAt : toIso(row.created_at);
  if (!createdAt) return { ok: false, reason: 'invalid_created_at' };

  const validator = ROW_VALIDATORS[change.table];
  const invalid = validator ? validator(row) : null;
  if (invalid) return { ok: false, reason: invalid };

  const values = new Map<string, unknown>();
  for (const col of def.columns) {
    if (!Object.hasOwn(row, col)) continue;
    const enc = encodeValue(def, col, row[col]);
    if (!enc.ok) return { ok: false, reason: `invalid_value:${col}` };
    values.set(col, enc.value);
  }
  values.set('user_id', userId);
  values.set('created_at', createdAt);
  values.set('updated_at', updatedAt);
  if (Object.hasOwn(row, 'deleted_at')) {
    if (row.deleted_at === null) values.set('deleted_at', null);
    else {
      const deletedAt = toIso(row.deleted_at);
      if (!deletedAt) return { ok: false, reason: 'invalid_deleted_at' };
      values.set('deleted_at', deletedAt);
    }
  }
  return { ok: true, candidate: { table: change.table, def, id, updatedAt, values } };
}

async function loadExisting(
  db: D1Database,
  table: string,
  ids: string[],
): Promise<Map<string, { user_id: string | null; updated_at: string }>> {
  const out = new Map<string, { user_id: string | null; updated_at: string }>();
  for (let i = 0; i < ids.length; i += 90) {
    const chunk = ids.slice(i, i + 90);
    const { results } = await db
      .prepare(`SELECT id, user_id, updated_at FROM ${table} WHERE id IN (${chunk.map(() => '?').join(', ')})`)
      .bind(...chunk)
      .all<{ id: string; user_id: string | null; updated_at: string }>();
    for (const r of results) out.set(r.id, { user_id: r.user_id, updated_at: r.updated_at });
  }
  return out;
}

/**
 * INSERT for new rows, UPDATE for existing ones. (An UPSERT would not do: SQLite checks NOT NULL on the
 * proposed insert row before conflict resolution, so a partial row could never update an existing one.)
 */
function writeStatement(db: D1Database, c: Candidate, exists: boolean, seq: number): D1PreparedStatement {
  if (exists) {
    const cols = [...c.values.keys()].filter((col) => col !== 'id' && col !== 'user_id' && col !== 'created_at');
    const params = cols.map((col) => c.values.get(col));
    const sql = `UPDATE ${c.table} SET ${[...cols, 'server_seq'].map((col) => `${col} = ?`).join(', ')} WHERE id = ? AND user_id = ?`;
    return db.prepare(sql).bind(...params, seq, c.id, c.values.get('user_id'));
  }
  const cols = [...c.values.keys(), 'server_seq'];
  const sql = `INSERT INTO ${c.table} (${cols.join(', ')}) VALUES (${cols.map(() => '?').join(', ')})`;
  return db.prepare(sql).bind(...c.values.values(), seq);
}

/**
 * Applies pushed rows with last-writer-wins on updated_at (contracts §5 rules 1–5).
 * Rows that lose LWW are skipped silently; rows that break a rule are returned in `rejected`.
 */
export async function applyChanges(
  db: D1Database,
  userId: string,
  changes: SyncChange[],
): Promise<{ applied: number; rejected: Rejection[] }> {
  const rejected: Rejection[] = [];
  // Last occurrence of the same (table, id) in one request wins, unless an earlier one is newer.
  const byKey = new Map<string, Candidate>();
  for (const change of changes) {
    const enc = encode(userId, change);
    if (!enc.ok) {
      rejected.push({ table: change.table, id: String(change.row.id ?? ''), reason: enc.reason });
      continue;
    }
    const key = `${enc.candidate.table}\u0000${enc.candidate.id}`;
    const prev = byKey.get(key);
    if (!prev || enc.candidate.updatedAt >= prev.updatedAt) byKey.set(key, enc.candidate);
  }

  const accepted: { c: Candidate; exists: boolean }[] = [];
  const byTable = new Map<string, Candidate[]>();
  for (const c of byKey.values()) byTable.set(c.table, [...(byTable.get(c.table) ?? []), c]);
  for (const [table, list] of byTable) {
    const existing = await loadExisting(db, table, list.map((c) => c.id));
    for (const c of list) {
      const cur = existing.get(c.id);
      if (cur && cur.user_id !== userId) {
        rejected.push({ table, id: c.id, reason: 'forbidden' });
        continue;
      }
      if (cur && c.updatedAt < cur.updated_at) continue; // older than the server copy: the pull returns the newer row
      accepted.push({ c, exists: cur !== undefined });
    }
  }
  if (accepted.length === 0) return { applied: 0, rejected };

  const first = await allocateSeq(db, userId, accepted.length);
  const statements = accepted.map((a, i) => writeStatement(db, a.c, a.exists, first + i));
  try {
    await db.batch(statements);
    return { applied: accepted.length, rejected };
  } catch {
    // One bad row (e.g. a NOT NULL column missing on insert) aborts the whole batch. Retry row by row
    // so the good rows land and the bad ones are reported.
    let applied = 0;
    for (let i = 0; i < statements.length; i++) {
      try {
        await statements[i]!.run();
        applied++;
      } catch (err) {
        const { c } = accepted[i]!;
        const message = err instanceof Error ? err.message : String(err);
        rejected.push({ table: c.table, id: c.id, reason: `constraint: ${message}` });
      }
    }
    return { applied, rejected };
  }
}

/** Returns the user's rows with server_seq > cursor across all synced tables, oldest first. */
export async function pullChanges(
  db: D1Database,
  userId: string,
  cursor: number,
  limit: number = MAX_PULL,
): Promise<{ cursor: number; has_more: boolean; changes: SyncChange[] }> {
  const merged: { seq: number; change: SyncChange }[] = [];
  for (const [table, def] of Object.entries(SYNC_TABLES)) {
    const { results } = await db
      .prepare(`SELECT * FROM ${table} WHERE user_id = ? AND server_seq > ? ORDER BY server_seq LIMIT ?`)
      .bind(userId, cursor, limit + 1)
      .all<Record<string, unknown>>();
    for (const r of results) merged.push({ seq: r.server_seq as number, change: { table, row: decodeRow(def, r) } });
  }
  merged.sort((a, b) => a.seq - b.seq);
  const page = merged.slice(0, limit);
  return {
    cursor: page.length > 0 ? page[page.length - 1]!.seq : cursor,
    has_more: merged.length > limit,
    changes: page.map((p) => p.change),
  };
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/sync-service.test.ts`
Expected: `Tests  15 passed (15)`.

- [ ] **Step 5: Commit**

```bash
git add backend/src/shared backend/src/sync/protocol.ts backend/src/sync/service.ts backend/test/sync-service.test.ts
git commit -m "feat(backend): sync apply (LWW, tombstones, ownership) and paged pull"
```

---

### Task 9: POST /v1/sync

**Files:**
- Create: `backend/src/sync/routes.ts`
- Modify: `backend/src/app.ts` (mount `/v1/sync`)
- Test: `backend/test/sync-route.test.ts`

**Interfaces:**
- Consumes: `SyncRequest`, `SyncResponse` (Task 8); `applyChanges`, `pullChanges` (Task 8); `requireUser`, `readJson`.
- Produces: `syncRoutes`. The route pushes first, then pulls: response = `{ cursor, has_more, changes, rejected }`.

- [ ] **Step 1: Write the failing test**

`backend/test/sync-route.test.ts`:

```ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import type { SyncResponse } from '../src/sync/protocol';
import { api, authed, createTestUser, jsonBody } from './helpers';

describe('POST /v1/sync', () => {
  it('requires auth', async () => {
    expect((await api('/v1/sync', jsonBody({ cursor: 0, changes: [] }))).status).toBe(401);
  });

  it('pushes then pulls, including the just-pushed row', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const id = uuidv7();
    const res = await call(
      '/v1/sync',
      jsonBody({ cursor: 0, changes: [{ table: 'routine_folders', row: { id, name: 'Upper', sort: 1, updated_at: '2026-09-30T10:00:00.000Z' } }] }),
    );
    expect(res.status).toBe(200);
    const body = await res.json<SyncResponse>();
    expect(body.rejected).toEqual([]);
    expect(body.has_more).toBe(false);
    expect(body.changes.map((c) => c.table)).toEqual(['user_settings', 'routine_folders']);
    expect(body.cursor).toBe(2);
    const again = await (await call('/v1/sync', jsonBody({ cursor: body.cursor, changes: [] }))).json<SyncResponse>();
    expect(again).toEqual({ cursor: 2, has_more: false, changes: [], rejected: [] });
  });

  it('pages past 1000 rows with has_more', async () => {
    const u = await createTestUser();
    const stmts = Array.from({ length: 1001 }, (_, i) =>
      env.DB.prepare(
        `INSERT INTO routine_folders (id, name, sort, user_id, created_at, updated_at, server_seq) VALUES (?, ?, 0, ?, 'x', 'x', ?)`,
      ).bind(uuidv7(), `F${i}`, u.userId, 100 + i),
    );
    await env.DB.batch(stmts);
    const call = authed(api, u.accessToken);
    const p1 = await (await call('/v1/sync', jsonBody({ cursor: 0, changes: [] }))).json<SyncResponse>();
    expect(p1.changes).toHaveLength(1000);
    expect(p1.has_more).toBe(true);
    const p2 = await (await call('/v1/sync', jsonBody({ cursor: p1.cursor, changes: [] }))).json<SyncResponse>();
    expect(p2.changes).toHaveLength(2);
    expect(p2.has_more).toBe(false);
    expect(p2.cursor).toBe(1100);
  });

  it('rejects malformed requests with 400', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    expect((await call('/v1/sync', jsonBody({ cursor: -1, changes: [] }))).status).toBe(400);
    const tooMany = Array.from({ length: 501 }, () => ({ table: 'routine_folders', row: {} }));
    const r = await call('/v1/sync', jsonBody({ cursor: 0, changes: tooMany }));
    expect(r.status).toBe(400);
    expect((await r.json<{ error: { code: string } }>()).error.code).toBe('bad_request');
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/sync-route.test.ts`
Expected: FAIL. Every request gets 404 `not_found` because the route does not exist yet. For example, "requires auth" expects 401 but receives 404.

- [ ] **Step 3: Implement**

`backend/src/sync/routes.ts`:

```ts
import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { readJson } from '../lib/http';
import { SyncRequest, type SyncResponse } from './protocol';
import { applyChanges, pullChanges } from './service';

export const syncRoutes = new Hono<AppEnv>();
syncRoutes.use('*', requireUser);

syncRoutes.post('/', async (c) => {
  const req = await readJson(c, SyncRequest);
  const userId = c.var.userId;
  const { rejected } = await applyChanges(c.env.DB, userId, req.changes);
  const pull = await pullChanges(c.env.DB, userId, req.cursor);
  const body: SyncResponse = { ...pull, rejected };
  return c.json(body);
});
```

Replace `backend/src/app.ts` with:

```ts
import { Hono } from 'hono';
import { authRoutes } from './auth/routes';
import type { AppEnv } from './env';
import { errorHandler, notFound } from './lib/errors';
import { syncRoutes } from './sync/routes';

export function buildApp(): Hono<AppEnv> {
  const app = new Hono<AppEnv>();
  app.onError(errorHandler);
  app.notFound(notFound);
  app.get('/v1/health', (c) => c.json({ ok: true }));
  app.route('/v1/auth', authRoutes);
  app.route('/v1/sync', syncRoutes);
  return app;
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/sync-route.test.ts`
Expected: `Tests  4 passed (4)`.

- [ ] **Step 5: Commit**

```bash
git add backend/src/sync/routes.ts backend/src/app.ts backend/test/sync-route.test.ts
git commit -m "feat(backend): POST /v1/sync"
```

---

### Task 10: Seed package scaffold, canonical muscles, free-exercise-db muscle map

**Files:**
- Modify: `pnpm-workspace.yaml` (add `data`)
- Create: `data/package.json`, `data/tsconfig.json`, `data/.gitignore`
- Create: `data/src/types.ts`, `data/src/vocab.ts`, `data/src/muscles.ts`
- Create: `data/curated/muscles.json`, `data/curated/fedb-muscle-map.json`
- Test: `data/test/muscles.test.ts`

**Interfaces:**
- Produces: types `FedbExercise`, `MuscleDef`, `FedbMuscleMap`, `Role`, `ExerciseMuscle`, `Category` + `CATEGORIES`, `TrackingType` + `TRACKING_TYPES`, `Media`, `ExerciseDef`, `ExerciseOverride`, `MuscleRow`, `ExerciseRow`, `Reference`; constants `EQUIPMENT`, `MUSCLEMAP_IDS`, `CANONICAL_MUSCLES`; `validateMuscles(muscles): string[]`; `validateMuscleMap(map, fedbNames): string[]`.
- Muscle parameters follow `docs/research/training-science.md`: τ 24 h for small upper-body and trunk muscles (delts, serratus, neck, arms, abs, obliques), 36 h for quads, hamstrings and glutes, 30 h otherwise; `C = 8`; weekly target 10–20. MuscleMap IDs are the raw values of `enum Muscle` in melihcolpan/MuscleMap **1.6.4**. MuscleMap has no separate lats or side-delt/abductor regions, so `lats → upper-back`, `upper_back → rhomboids`, `side_delts → deltoids`, `abductors → gluteal`.

- [ ] **Step 1: Add the data package**

`pnpm-workspace.yaml`:

```yaml
packages:
  - backend
  - data
allowBuilds:
  esbuild: true
  workerd: true
  sharp: false
```

(Keep any `minimumReleaseAgeExclude` block pnpm added in Task 1.)

`data/package.json`:

```json
{
  "name": "@eddy/data",
  "private": true,
  "type": "module",
  "scripts": {
    "test": "vitest run",
    "typecheck": "tsc --noEmit",
    "fetch-sources": "tsx scripts/fetch-sources.ts",
    "build": "tsx scripts/build.ts"
  },
  "devDependencies": {
    "@types/node": "^26.0.0",
    "tsx": "^4.20.0",
    "typescript": "~5.9.3",
    "vitest": "~3.2.4"
  }
}
```

`data/tsconfig.json`:

```json
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "ESNext",
    "moduleResolution": "Bundler",
    "lib": ["ES2022"],
    "strict": true,
    "noUncheckedIndexedAccess": true,
    "noEmit": true,
    "skipLibCheck": true,
    "resolveJsonModule": true,
    "types": ["node"]
  },
  "include": ["src/**/*.ts", "scripts/**/*.ts", "test/**/*.ts"]
}
```

`data/.gitignore`:

```text
sources/
```

Run: `pnpm install`
Expected: `Done in …`.

- [ ] **Step 2: Write the curated data**

`data/curated/muscles.json`:

```json
[
  {"id":"chest","name":"Chest","region":"upper","musclemap_ids":["chest","upper-chest","lower-chest"],"tau_h":30,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"front_delts","name":"Front delts","region":"upper","musclemap_ids":["front-deltoid"],"tau_h":24,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"side_delts","name":"Side delts","region":"upper","musclemap_ids":["deltoids"],"tau_h":24,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"rear_delts","name":"Rear delts","region":"upper","musclemap_ids":["rear-deltoid"],"tau_h":24,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"serratus","name":"Serratus","region":"upper","musclemap_ids":["serratus"],"tau_h":24,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"lats","name":"Lats","region":"upper","musclemap_ids":["upper-back"],"tau_h":30,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"upper_back","name":"Upper back","region":"upper","musclemap_ids":["rhomboids"],"tau_h":30,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"traps","name":"Traps","region":"upper","musclemap_ids":["trapezius","upper-trapezius","lower-trapezius"],"tau_h":30,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"lower_back","name":"Lower back","region":"upper","musclemap_ids":["lower-back"],"tau_h":30,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"neck","name":"Neck","region":"upper","musclemap_ids":["neck"],"tau_h":24,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"biceps","name":"Biceps","region":"arms","musclemap_ids":["biceps"],"tau_h":24,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"triceps","name":"Triceps","region":"arms","musclemap_ids":["triceps"],"tau_h":24,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"forearms","name":"Forearms","region":"arms","musclemap_ids":["forearm"],"tau_h":24,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"abs","name":"Abs","region":"core","musclemap_ids":["abs","upper-abs","lower-abs"],"tau_h":24,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"obliques","name":"Obliques","region":"core","musclemap_ids":["obliques"],"tau_h":24,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"hip_flexors","name":"Hip flexors","region":"core","musclemap_ids":["hip-flexors"],"tau_h":30,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"glutes","name":"Glutes","region":"lower","musclemap_ids":["gluteal"],"tau_h":36,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"quads","name":"Quads","region":"lower","musclemap_ids":["quadriceps","inner-quad","outer-quad"],"tau_h":36,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"hamstrings","name":"Hamstrings","region":"lower","musclemap_ids":["hamstring"],"tau_h":36,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"adductors","name":"Adductors","region":"lower","musclemap_ids":["adductors"],"tau_h":30,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"abductors","name":"Abductors","region":"lower","musclemap_ids":["gluteal"],"tau_h":30,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20},
  {"id":"calves","name":"Calves","region":"lower","musclemap_ids":["calves"],"tau_h":30,"capacity_c":8,"weekly_target_min":10,"weekly_target_max":20}
]
```

`data/curated/fedb-muscle-map.json`:

```json
{
  "abdominals": [{ "muscle_id": "abs", "weight": 1 }],
  "abductors": [{ "muscle_id": "abductors", "weight": 1 }],
  "adductors": [{ "muscle_id": "adductors", "weight": 1 }],
  "biceps": [{ "muscle_id": "biceps", "weight": 1 }],
  "calves": [{ "muscle_id": "calves", "weight": 1 }],
  "chest": [{ "muscle_id": "chest", "weight": 1 }],
  "forearms": [{ "muscle_id": "forearms", "weight": 1 }],
  "glutes": [{ "muscle_id": "glutes", "weight": 1 }],
  "hamstrings": [{ "muscle_id": "hamstrings", "weight": 1 }],
  "lats": [{ "muscle_id": "lats", "weight": 1 }],
  "lower back": [{ "muscle_id": "lower_back", "weight": 1 }],
  "middle back": [{ "muscle_id": "upper_back", "weight": 1 }, { "muscle_id": "rear_delts", "weight": 0.5 }],
  "neck": [{ "muscle_id": "neck", "weight": 1 }],
  "quadriceps": [{ "muscle_id": "quads", "weight": 1 }],
  "shoulders": [{ "muscle_id": "front_delts", "weight": 1 }, { "muscle_id": "side_delts", "weight": 0.5 }],
  "traps": [{ "muscle_id": "traps", "weight": 1 }],
  "triceps": [{ "muscle_id": "triceps", "weight": 1 }]
}
```

- [ ] **Step 3: Write the failing test**

`data/test/muscles.test.ts`:

```ts
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { validateMuscleMap, validateMuscles } from '../src/muscles';
import type { FedbMuscleMap, MuscleDef } from '../src/types';

const muscles = JSON.parse(readFileSync(new URL('../curated/muscles.json', import.meta.url), 'utf8')) as MuscleDef[];
const map = JSON.parse(readFileSync(new URL('../curated/fedb-muscle-map.json', import.meta.url), 'utf8')) as FedbMuscleMap;

/** The 17 muscle names used by free-exercise-db. */
const FEDB_MUSCLES = [
  'abdominals', 'abductors', 'adductors', 'biceps', 'calves', 'chest', 'forearms', 'glutes', 'hamstrings', 'lats',
  'lower back', 'middle back', 'neck', 'quadriceps', 'shoulders', 'traps', 'triceps',
];

describe('curated/muscles.json', () => {
  it('is valid', () => {
    expect(validateMuscles(muscles)).toEqual([]);
  });
  it('uses the spec defaults: C = 8, weekly 10–20, tau 36h only for quads, hamstrings and glutes', () => {
    for (const m of muscles) {
      expect(m.capacity_c).toBe(8);
      expect([m.weekly_target_min, m.weekly_target_max]).toEqual([10, 20]);
    }
    expect(muscles.filter((m) => m.tau_h === 36).map((m) => m.id).sort()).toEqual(['glutes', 'hamstrings', 'quads']);
  });
  it('catches mistakes', () => {
    const broken = muscles.map((m) => (m.id === 'chest' ? { ...m, musclemap_ids: ['pecs'], tau_h: 12 } : m));
    expect(validateMuscles(broken)).toEqual(['chest: unknown MuscleMap id pecs', 'chest: tau_h must be 24, 30 or 36']);
    expect(validateMuscles(muscles.slice(1))[0]).toMatch(/canonical list/);
  });
});

describe('curated/fedb-muscle-map.json', () => {
  it('maps every free-exercise-db muscle', () => {
    expect(validateMuscleMap(map, FEDB_MUSCLES)).toEqual([]);
    expect(Object.keys(map).sort()).toEqual([...FEDB_MUSCLES].sort());
  });
  it('splits shoulders into front (primary) and side (demoted) delts', () => {
    expect(map.shoulders).toEqual([
      { muscle_id: 'front_delts', weight: 1 },
      { muscle_id: 'side_delts', weight: 0.5 },
    ]);
  });
  it('reports unmapped names', () => {
    expect(validateMuscleMap({}, ['chest'])).toEqual(['fedb muscle "chest" is not mapped']);
  });
});
```

- [ ] **Step 4: Run the test to verify it fails**

Run: `pnpm -C data exec vitest run test/muscles.test.ts`
Expected: FAIL. `../src/muscles` cannot be resolved.

- [ ] **Step 5: Implement**

`data/src/types.ts`:

```ts
/** One entry of free-exercise-db dist/exercises.json. */
export interface FedbExercise {
  id: string;
  name: string;
  force: string | null;
  level: string;
  mechanic: string | null;
  equipment: string | null;
  primaryMuscles: string[];
  secondaryMuscles: string[];
  instructions: string[];
  category: string;
  images: string[];
}

export type Region = 'upper' | 'arms' | 'core' | 'lower';

export interface MuscleDef {
  id: string;
  name: string;
  region: Region;
  musclemap_ids: string[];
  tau_h: number;
  capacity_c: number;
  weekly_target_min: number;
  weekly_target_max: number;
}

/** free-exercise-db muscle name → canonical muscles. weight 1 keeps the role; weight < 1 demotes primary to secondary. */
export type FedbMuscleMap = Record<string, { muscle_id: string; weight: number }[]>;

export type Role = 'primary' | 'secondary';
export interface ExerciseMuscle {
  muscle_id: string;
  role: Role;
}

export const CATEGORIES = ['strength', 'calisthenics', 'stretch', 'mobility', 'cardio'] as const;
export type Category = (typeof CATEGORIES)[number];

export const TRACKING_TYPES = [
  'weight_reps', 'bodyweight_reps', 'hold', 'reps_per_side', 'hold_per_side', 'duration', 'distance_duration',
] as const;
export type TrackingType = (typeof TRACKING_TYPES)[number];

export interface Media {
  kind: 'image' | 'gif' | 'video';
  url: string;
  credit?: string;
  license?: string;
}

/** An exercise before versioning: exactly the reference columns of `exercises` minus sync bookkeeping. */
export interface ExerciseDef {
  id: string;
  name: string;
  source: 'free-exercise-db' | 'curated';
  category: Category;
  equipment: string[];
  mechanic: string | null;
  force: string | null;
  level: string | null;
  instructions: string[];
  tracking_type: TrackingType;
  bw_factor: number | null;
  eccentric_heavy: boolean;
  straight_arm: boolean;
  muscles: ExerciseMuscle[];
  media: Media[];
  aliases: string[];
}

/** Per-exercise corrections. Fields present replace the generated value, except `aliases`, which are appended. */
export interface ExerciseOverride {
  id: string;
  name?: string;
  category?: Category;
  equipment?: string[];
  tracking_type?: TrackingType;
  bw_factor?: number | null;
  eccentric_heavy?: boolean;
  straight_arm?: boolean;
  muscles?: ExerciseMuscle[];
  aliases?: string[];
}

export interface MuscleRow extends MuscleDef {
  ref_version: number;
}

export interface ExerciseRow extends ExerciseDef {
  user_id: null;
  ref_version: number;
  created_at: string;
  updated_at: string;
  deleted_at: null;
  server_seq: 0;
}

/** The shape of ios/Eddy/Resources/reference.json and of GET /v1/reference (contracts §6, §9). */
export interface Reference {
  version: number;
  muscles: MuscleRow[];
  exercises: ExerciseRow[];
  skills: unknown[];
  skill_steps: unknown[];
  skill_step_prereqs: unknown[];
  foods: unknown[];
}
```

`data/src/vocab.ts`:

```ts
/** Equipment vocabulary shared by exercises.equipment and equipment_profiles.equipment. [] means bodyweight. */
export const EQUIPMENT = [
  'barbell', 'ez_bar', 'dumbbell', 'kettlebell', 'cable', 'machine', 'bands', 'medicine_ball', 'exercise_ball',
  'foam_roller', 'bench', 'pull_up_bar', 'dip_bars', 'rings', 'other',
] as const;

/**
 * Region IDs of the MuscleMap SwiftUI package (melihcolpan/MuscleMap 1.6.4, Sources/MuscleMap/Data/Muscle.swift,
 * the raw values of `enum Muscle`). Every canonical muscle must map to at least one of these.
 */
export const MUSCLEMAP_IDS = [
  'abs', 'biceps', 'calves', 'chest', 'deltoids', 'feet', 'forearm', 'gluteal', 'hamstring', 'hands', 'head', 'knees',
  'lower-back', 'obliques', 'quadriceps', 'tibialis', 'trapezius', 'triceps', 'upper-back', 'rotator-cuff', 'serratus',
  'rhomboids', 'ankles', 'adductors', 'neck', 'hip-flexors', 'upper-chest', 'lower-chest', 'inner-quad', 'outer-quad',
  'upper-abs', 'lower-abs', 'front-deltoid', 'rear-deltoid', 'upper-trapezius', 'lower-trapezius',
] as const;

/** The 22 canonical muscles, in spec §4 order. */
export const CANONICAL_MUSCLES = [
  'chest', 'front_delts', 'side_delts', 'rear_delts', 'serratus', 'lats', 'upper_back', 'traps', 'lower_back', 'neck',
  'biceps', 'triceps', 'forearms', 'abs', 'obliques', 'hip_flexors', 'glutes', 'quads', 'hamstrings', 'adductors',
  'abductors', 'calves',
] as const;
```

`data/src/muscles.ts`:

```ts
import type { FedbMuscleMap, MuscleDef } from './types';
import { CANONICAL_MUSCLES, MUSCLEMAP_IDS } from './vocab';

const REGIONS = new Set(['upper', 'arms', 'core', 'lower']);

/** Returns a list of problems; empty means valid. */
export function validateMuscles(muscles: MuscleDef[]): string[] {
  const errors: string[] = [];
  const ids = muscles.map((m) => m.id);
  if (JSON.stringify(ids) !== JSON.stringify(CANONICAL_MUSCLES)) {
    errors.push(`muscles must be exactly the canonical list in order: ${CANONICAL_MUSCLES.join(', ')}`);
  }
  const known = new Set<string>(MUSCLEMAP_IDS);
  for (const m of muscles) {
    if (!REGIONS.has(m.region)) errors.push(`${m.id}: bad region ${m.region}`);
    if (m.musclemap_ids.length === 0) errors.push(`${m.id}: no musclemap_ids`);
    for (const r of m.musclemap_ids) if (!known.has(r)) errors.push(`${m.id}: unknown MuscleMap id ${r}`);
    if (![24, 30, 36].includes(m.tau_h)) errors.push(`${m.id}: tau_h must be 24, 30 or 36`);
    if (m.capacity_c <= 0) errors.push(`${m.id}: capacity_c must be > 0`);
    if (m.weekly_target_min > m.weekly_target_max) errors.push(`${m.id}: weekly min > max`);
  }
  return errors;
}

/** Every free-exercise-db muscle name must map to known canonical muscles. */
export function validateMuscleMap(map: FedbMuscleMap, fedbMuscleNames: Iterable<string>): string[] {
  const errors: string[] = [];
  const canonical = new Set<string>(CANONICAL_MUSCLES);
  for (const name of fedbMuscleNames) if (!map[name]) errors.push(`fedb muscle "${name}" is not mapped`);
  for (const [name, targets] of Object.entries(map)) {
    if (targets.length === 0) errors.push(`"${name}" maps to nothing`);
    for (const t of targets) {
      if (!canonical.has(t.muscle_id)) errors.push(`"${name}" → unknown muscle ${t.muscle_id}`);
      if (!(t.weight > 0 && t.weight <= 1)) errors.push(`"${name}" → ${t.muscle_id}: weight must be in (0, 1]`);
    }
  }
  return errors;
}
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `pnpm -C data exec vitest run test/muscles.test.ts && pnpm -C data typecheck`
Expected: `Tests  6 passed (6)`. tsc is clean.

- [ ] **Step 7: Commit**

```bash
git add pnpm-workspace.yaml pnpm-lock.yaml data
git commit -m "feat(data): seed package, 22 canonical muscles with MuscleMap ids, fedb muscle map"
```

---

### Task 11: free-exercise-db transform (slug, equipment, category, tracking type, muscles, name rules)

**Files:**
- Create: `data/src/transform.ts`
- Test: `data/test/transform.test.ts`

**Interfaces:**
- Consumes: Task 10 types and vocab.
- Produces: `FEDB_IMAGE_BASE`; `slugify(fedbId)`; `mapEquipment(equipment | null): string[]`; `mapCategory(fedbCategory, equipment): Category`; `inferTrackingType(e, category, equipment): TrackingType`; `sortMuscles(muscles)`; `mapMuscles(e, map): ExerciseMuscle[]`; `applyNameRules(ex): ExerciseDef`; `transformFedb(e, map): ExerciseDef`.
- Rules:
  - **Slug:** lowercase; runs of non-alphanumerics become `-`, trimmed (`Barbell_Bench_Press_-_Medium_Grip` → `barbell-bench-press-medium-grip`, matching the contract example).
  - **Category:** stretching → `stretch`; cardio → `cardio`; everything else → `calisthenics` when bodyweight, else `strength`.
  - **Tracking type:** stretch → `hold`; cardio → `distance_duration` (or `duration` for stair, elliptical, jump rope); `force: static` → `hold`; bodyweight → `reps_per_side` for one-arm or one-leg names, else `bodyweight_reps`; else `weight_reps`.
  - **Muscle roles:** a mapped primary with weight < 1 is demoted to secondary; a primary is never demoted by a later secondary.
  - **Name rules:**
    - rear-delt work → `rear_delts` primary;
    - lateral raise and upright row → `side_delts` primary;
    - oblique movements → `obliques` primary;
    - leg and knee raises → `hip_flexors` secondary;
    - RDL, stiff-leg, good morning, glute-ham, nordic, negative, eccentric → `eccentric_heavy`;
    - bodyweight `bw_factor`: pull-up, chin-up, dip, muscle-up → 1.0; feet-elevated push-up → 0.70; push-up → 0.64 (research doc table).

- [ ] **Step 1: Write the failing test**

`data/test/transform.test.ts`:

```ts
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { applyNameRules, inferTrackingType, mapCategory, mapEquipment, mapMuscles, slugify, transformFedb } from '../src/transform';
import type { FedbExercise, FedbMuscleMap } from '../src/types';

const map = JSON.parse(readFileSync(new URL('../curated/fedb-muscle-map.json', import.meta.url), 'utf8')) as FedbMuscleMap;

function fedb(partial: Partial<FedbExercise>): FedbExercise {
  return {
    id: 'Test_Exercise',
    name: 'Test Exercise',
    force: 'push',
    level: 'beginner',
    mechanic: 'compound',
    equipment: 'barbell',
    primaryMuscles: ['chest'],
    secondaryMuscles: [],
    instructions: ['Do it.'],
    category: 'strength',
    images: ['Test_Exercise/0.jpg'],
    ...partial,
  };
}

describe('slugify', () => {
  it('follows the contract example', () => {
    expect(slugify('Barbell_Bench_Press_-_Medium_Grip')).toBe('barbell-bench-press-medium-grip');
    expect(slugify('3_4_Sit-Up')).toBe('3-4-sit-up');
    expect(slugify('Push-Ups_-_Close_Triceps_Position')).toBe('push-ups-close-triceps-position');
  });
});

describe('equipment and category', () => {
  it('maps equipment to the vocabulary', () => {
    expect(mapEquipment('body only')).toEqual([]);
    expect(mapEquipment(null)).toEqual([]);
    expect(mapEquipment('e-z curl bar')).toEqual(['ez_bar']);
    expect(() => mapEquipment('trampoline')).toThrow(/unknown/);
  });
  it('maps categories', () => {
    expect(mapCategory('stretching', [])).toBe('stretch');
    expect(mapCategory('cardio', ['machine'])).toBe('cardio');
    expect(mapCategory('powerlifting', ['barbell'])).toBe('strength');
    expect(mapCategory('strength', [])).toBe('calisthenics');
    expect(mapCategory('plyometrics', [])).toBe('calisthenics');
  });
});

describe('inferTrackingType', () => {
  it.each([
    [fedb({ category: 'stretching', equipment: null }), 'stretch', [], 'hold'],
    [fedb({ name: 'Running, Treadmill', category: 'cardio' }), 'cardio', ['machine'], 'distance_duration'],
    [fedb({ name: 'Stairmaster', category: 'cardio' }), 'cardio', ['machine'], 'duration'],
    [fedb({ name: 'Plank', force: 'static' }), 'calisthenics', [], 'hold'],
    [fedb({ name: 'Pullups' }), 'calisthenics', [], 'bodyweight_reps'],
    [fedb({ name: 'Single Leg Glute Bridge' }), 'calisthenics', [], 'reps_per_side'],
    [fedb({ name: 'Barbell Squat' }), 'strength', ['barbell'], 'weight_reps'],
  ] as const)('%#', (e, category, equipment, expected) => {
    expect(inferTrackingType(e, category, [...equipment])).toBe(expected);
  });
});

describe('mapMuscles', () => {
  it('maps primaries and secondaries, never demoting a primary', () => {
    const m = mapMuscles(fedb({ primaryMuscles: ['chest'], secondaryMuscles: ['shoulders', 'triceps', 'chest'] }), map);
    expect(m).toEqual([
      { muscle_id: 'chest', role: 'primary' },
      { muscle_id: 'front_delts', role: 'secondary' },
      { muscle_id: 'side_delts', role: 'secondary' },
      { muscle_id: 'triceps', role: 'secondary' },
    ]);
  });
  it('splits a primary "shoulders" into front primary and side secondary', () => {
    expect(mapMuscles(fedb({ primaryMuscles: ['shoulders'] }), map)).toEqual([
      { muscle_id: 'front_delts', role: 'primary' },
      { muscle_id: 'side_delts', role: 'secondary' },
    ]);
  });
  it('fails loudly on an unknown muscle', () => {
    expect(() => mapMuscles(fedb({ primaryMuscles: ['wings'] }), map)).toThrow(/wings/);
  });
});

describe('applyNameRules', () => {
  it('moves rear-delt work to rear_delts', () => {
    const e = transformFedb(fedb({ id: 'Face_Pull', name: 'Face Pull', equipment: 'cable', primaryMuscles: ['shoulders'], secondaryMuscles: ['middle back'] }), map);
    expect(e.muscles.filter((m) => m.role === 'primary').map((m) => m.muscle_id)).toEqual(['rear_delts']);
    expect(e.muscles.some((m) => m.muscle_id === 'front_delts')).toBe(false);
  });
  it('moves lateral raises to side_delts', () => {
    const e = transformFedb(fedb({ name: 'Side Lateral Raise', equipment: 'dumbbell', primaryMuscles: ['shoulders'] }), map);
    expect(e.muscles).toEqual([
      { muscle_id: 'side_delts', role: 'primary' },
      { muscle_id: 'front_delts', role: 'secondary' },
    ]);
  });
  it('flags eccentric-heavy lifts and sets bodyweight factors', () => {
    expect(transformFedb(fedb({ name: 'Romanian Deadlift', primaryMuscles: ['hamstrings'] }), map).eccentric_heavy).toBe(true);
    const pu = transformFedb(fedb({ name: 'Pullups', equipment: 'body only', primaryMuscles: ['lats'] }), map);
    expect(pu.bw_factor).toBe(1);
    const push = transformFedb(fedb({ name: 'Pushups', equipment: 'body only' }), map);
    expect(push.bw_factor).toBe(0.64);
    const elevated = transformFedb(fedb({ name: 'Push-Ups With Feet Elevated', equipment: 'body only' }), map);
    expect(elevated.bw_factor).toBe(0.7);
    const barbell = transformFedb(fedb({ name: 'Barbell Bench Press' }), map);
    expect(barbell.bw_factor).toBeNull();
  });
  it('is idempotent', () => {
    const e = transformFedb(fedb({ name: 'Face Pull', primaryMuscles: ['shoulders'] }), map);
    expect(applyNameRules(e)).toEqual(e);
  });
});

describe('transformFedb', () => {
  it('builds a complete ExerciseDef', () => {
    expect(transformFedb(fedb({ id: 'Barbell_Bench_Press_-_Medium_Grip', name: 'Barbell Bench Press - Medium Grip', images: ['Barbell_Bench_Press_-_Medium_Grip/0.jpg'] }), map)).toEqual({
      id: 'barbell-bench-press-medium-grip',
      name: 'Barbell Bench Press - Medium Grip',
      source: 'free-exercise-db',
      category: 'strength',
      equipment: ['barbell'],
      mechanic: 'compound',
      force: 'push',
      level: 'beginner',
      instructions: ['Do it.'],
      tracking_type: 'weight_reps',
      bw_factor: null,
      eccentric_heavy: false,
      straight_arm: false,
      muscles: [{ muscle_id: 'chest', role: 'primary' }],
      media: [
        {
          kind: 'image',
          url: 'https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/Barbell_Bench_Press_-_Medium_Grip/0.jpg',
          credit: 'free-exercise-db',
          license: 'Unlicense',
        },
      ],
      aliases: [],
    });
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C data exec vitest run test/transform.test.ts`
Expected: FAIL. `../src/transform` cannot be resolved.

- [ ] **Step 3: Implement**

`data/src/transform.ts`:

```ts
import type { Category, ExerciseDef, ExerciseMuscle, FedbExercise, FedbMuscleMap, Role, TrackingType } from './types';
import { CANONICAL_MUSCLES } from './vocab';

export const FEDB_IMAGE_BASE = 'https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/';

/** free-exercise-db id → our slug: lowercase, runs of non-alphanumerics become one '-'. */
export function slugify(fedbId: string): string {
  return fedbId.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '');
}

const FEDB_EQUIPMENT: Record<string, string[]> = {
  'body only': [],
  barbell: ['barbell'],
  'e-z curl bar': ['ez_bar'],
  dumbbell: ['dumbbell'],
  kettlebells: ['kettlebell'],
  cable: ['cable'],
  machine: ['machine'],
  bands: ['bands'],
  'medicine ball': ['medicine_ball'],
  'exercise ball': ['exercise_ball'],
  'foam roll': ['foam_roller'],
  other: ['other'],
};

export function mapEquipment(equipment: string | null): string[] {
  if (equipment === null) return [];
  const mapped = FEDB_EQUIPMENT[equipment];
  if (!mapped) throw new Error(`unknown free-exercise-db equipment "${equipment}"`);
  return [...mapped];
}

export function mapCategory(fedbCategory: string, equipment: string[]): Category {
  if (fedbCategory === 'stretching') return 'stretch';
  if (fedbCategory === 'cardio') return 'cardio';
  return equipment.length === 0 ? 'calisthenics' : 'strength';
}

const ONE_SIDED = /\b(one|single)[- ](arm|leg|legged)\b|\balternat/i;

export function inferTrackingType(e: FedbExercise, category: Category, equipment: string[]): TrackingType {
  if (category === 'stretch') return 'hold';
  if (category === 'cardio') return /stair|elliptical|jump rope|rope jumping/i.test(e.name) ? 'duration' : 'distance_duration';
  if (e.force === 'static') return 'hold';
  if (equipment.length === 0) return ONE_SIDED.test(e.name) ? 'reps_per_side' : 'bodyweight_reps';
  return 'weight_reps';
}

const MUSCLE_ORDER = new Map<string, number>(CANONICAL_MUSCLES.map((m, i) => [m, i]));

/** Primaries first, then canonical muscle order. */
export function sortMuscles(muscles: ExerciseMuscle[]): ExerciseMuscle[] {
  return [...muscles].sort(
    (a, b) =>
      (a.role === b.role ? 0 : a.role === 'primary' ? -1 : 1) ||
      (MUSCLE_ORDER.get(a.muscle_id) ?? 99) - (MUSCLE_ORDER.get(b.muscle_id) ?? 99),
  );
}

export function mapMuscles(e: FedbExercise, map: FedbMuscleMap): ExerciseMuscle[] {
  const roles = new Map<string, Role>();
  const add = (id: string, role: Role) => {
    if (roles.get(id) !== 'primary') roles.set(id, role);
  };
  const targets = (name: string) => {
    const t = map[name];
    if (!t) throw new Error(`${e.id}: free-exercise-db muscle "${name}" is not in fedb-muscle-map.json`);
    return t;
  };
  for (const name of e.primaryMuscles) for (const t of targets(name)) add(t.muscle_id, t.weight >= 1 ? 'primary' : 'secondary');
  for (const name of e.secondaryMuscles) for (const t of targets(name)) add(t.muscle_id, 'secondary');
  return sortMuscles([...roles].map(([muscle_id, role]) => ({ muscle_id, role })));
}

function setRole(muscles: ExerciseMuscle[], id: string, role: Role | null): ExerciseMuscle[] {
  const rest = muscles.filter((m) => m.muscle_id !== id);
  return sortMuscles(role === null ? rest : [...rest, { muscle_id: id, role }]);
}

/**
 * Name-based refinements for patterns the coarse free-exercise-db muscles get wrong
 * (e.g. "shoulders" on a rear-delt fly). Curated overrides run after these and win.
 */
export function applyNameRules(ex: ExerciseDef): ExerciseDef {
  const name = ex.name;
  let muscles = ex.muscles;
  const has = (id: string) => muscles.some((m) => m.muscle_id === id);

  if (/rear delt|reverse fl(y|ies|yes)|face pull|rear lateral/i.test(name)) {
    muscles = setRole(muscles, 'rear_delts', 'primary');
    if (has('front_delts')) muscles = setRole(muscles, 'front_delts', null);
    if (has('side_delts')) muscles = setRole(muscles, 'side_delts', 'secondary');
  } else if (/lateral raise|side lateral|upright row/i.test(name)) {
    muscles = setRole(muscles, 'side_delts', 'primary');
    if (has('front_delts')) muscles = setRole(muscles, 'front_delts', 'secondary');
  }
  if (/oblique|russian twist|side bridge|side plank|woodchop|windmill/i.test(name)) {
    muscles = setRole(muscles, 'obliques', 'primary');
  }
  if (/leg raise|knee raise|knee hip raise|hanging pike/i.test(name) && !has('hip_flexors')) {
    muscles = setRole(muscles, 'hip_flexors', 'secondary');
  }

  const eccentric_heavy = ex.eccentric_heavy || /romanian|stiff[- ]leg|good morning|glute ham|nordic|negative|eccentric/i.test(name);

  let bw_factor = ex.bw_factor;
  if (bw_factor === null && (ex.tracking_type === 'bodyweight_reps' || ex.tracking_type === 'reps_per_side')) {
    if (/pull-?ups?|chin-?ups?|\bdips?\b|muscle.?up/i.test(name)) bw_factor = 1.0;
    else if (/push-?ups?.*feet elevated/i.test(name)) bw_factor = 0.7;
    else if (/push-?ups?/i.test(name)) bw_factor = 0.64;
  }
  return { ...ex, muscles, eccentric_heavy, bw_factor };
}

/** Converts one free-exercise-db record into an ExerciseDef (before curated overrides). */
export function transformFedb(e: FedbExercise, map: FedbMuscleMap): ExerciseDef {
  const equipment = mapEquipment(e.equipment);
  const category = mapCategory(e.category, equipment);
  const base: ExerciseDef = {
    id: slugify(e.id),
    name: e.name,
    source: 'free-exercise-db',
    category,
    equipment,
    mechanic: e.mechanic,
    force: e.force,
    level: e.level,
    instructions: e.instructions,
    tracking_type: inferTrackingType(e, category, equipment),
    bw_factor: null,
    eccentric_heavy: false,
    straight_arm: false,
    muscles: mapMuscles(e, map),
    media: e.images.map((path) => ({
      kind: 'image' as const,
      url: FEDB_IMAGE_BASE + path,
      credit: 'free-exercise-db',
      license: 'Unlicense',
    })),
    aliases: [],
  };
  return applyNameRules(base);
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C data exec vitest run test/transform.test.ts`
Expected: `Tests  18 passed (18)`.

- [ ] **Step 5: Commit**

```bash
git add data/src/transform.ts data/test/transform.test.ts
git commit -m "feat(data): transform free-exercise-db records into canonical exercises"
```

---

### Task 12: Overrides, curated extras, versioning, validation, emitters, pipeline

**Files:**
- Create: `data/curated/exercise-overrides.json`, `data/curated/exercises-extra.json`
- Create: `data/src/overrides.ts`, `data/src/versioning.ts`, `data/src/emit.ts`, `data/src/validate.ts`, `data/src/pipeline.ts`
- Test: `data/test/pipeline.test.ts`

**Interfaces:**
- Consumes: Tasks 10–11.
- Produces:
  - `applyOverrides(exercises, overrides): ExerciseDef[]` (throws on an unknown id; fields replace; aliases append, deduplicated);
  - `assignRefVersions(prev: Reference | null, muscles, exercises): { version; muscles: MuscleRow[]; exerciseVersions: Map<string, number> }`;
  - `REF_TIMESTAMP = '2026-01-01T00:00:00.000Z'`, `toExerciseRow(def, refVersion)`, `sqlLiteral(v)`, `toSql(ref)` (one statement per line), `toJson(ref)` (one row per line);
  - `validateReference(ref): string[]`;
  - `interface BuildInputs { fedb; muscles; muscleMap; overrides; extras; previous }`, `buildReference(input): Reference`.
- The overrides cover 79 common exercises:
  - muscle fixes (e.g. face pull → rear_delts + traps; overhead press → front_delts primary, side_delts secondary);
  - `bw_factor` for push-ups, pull-ups, chin-ups, dips, muscle-ups;
  - equipment corrections (bench, pull_up_bar, dip_bars);
  - `eccentric_heavy` for RDL and nordic;
  - `hold` and `hold_per_side` for plank and side plank;
  - **Hevy exercise names as aliases**, so a typical Hevy export matches exactly.
- The extras add 4 calisthenics basics that free-exercise-db lacks: dead hang, hollow body hold, L-sit, pike push-up.
- Versioning: the version bumps by one only when content changes, and each row keeps the version in which it last changed.

- [ ] **Step 1: Write the curated files**

`data/curated/exercise-overrides.json`:

```json
[
  {"id":"barbell-bench-press-medium-grip","equipment":["barbell","bench"],"muscles":[{"muscle_id":"chest","role":"primary"},{"muscle_id":"front_delts","role":"secondary"},{"muscle_id":"triceps","role":"secondary"}],"aliases":["Bench Press (Barbell)","Barbell Bench Press","Flat Bench Press"]},
  {"id":"dumbbell-bench-press","equipment":["dumbbell","bench"],"muscles":[{"muscle_id":"chest","role":"primary"},{"muscle_id":"front_delts","role":"secondary"},{"muscle_id":"triceps","role":"secondary"}],"aliases":["Bench Press (Dumbbell)","Dumbbell Bench Press"]},
  {"id":"barbell-incline-bench-press-medium-grip","equipment":["barbell","bench"],"muscles":[{"muscle_id":"chest","role":"primary"},{"muscle_id":"front_delts","role":"primary"},{"muscle_id":"triceps","role":"secondary"}],"aliases":["Incline Bench Press (Barbell)"]},
  {"id":"incline-dumbbell-press","equipment":["dumbbell","bench"],"muscles":[{"muscle_id":"chest","role":"primary"},{"muscle_id":"front_delts","role":"primary"},{"muscle_id":"triceps","role":"secondary"}],"aliases":["Incline Bench Press (Dumbbell)","Incline Dumbbell Press"]},
  {"id":"close-grip-barbell-bench-press","equipment":["barbell","bench"],"aliases":["Close Grip Bench Press"]},
  {"id":"machine-bench-press","aliases":["Chest Press (Machine)"]},
  {"id":"dumbbell-flyes","equipment":["dumbbell","bench"],"aliases":["Chest Fly (Dumbbell)"]},
  {"id":"butterfly","aliases":["Chest Fly (Machine)","Pec Deck (Machine)"]},
  {"id":"pushups","bw_factor":0.64,"muscles":[{"muscle_id":"chest","role":"primary"},{"muscle_id":"front_delts","role":"secondary"},{"muscle_id":"triceps","role":"secondary"},{"muscle_id":"serratus","role":"secondary"},{"muscle_id":"abs","role":"secondary"}],"aliases":["Push Up","Push-Up","Push Ups"]},
  {"id":"push-ups-with-feet-elevated","bw_factor":0.7,"aliases":["Decline Push Up"]},
  {"id":"dips-triceps-version","equipment":["dip_bars"],"tracking_type":"bodyweight_reps","bw_factor":1,"muscles":[{"muscle_id":"triceps","role":"primary"},{"muscle_id":"chest","role":"primary"},{"muscle_id":"front_delts","role":"secondary"}],"aliases":["Triceps Dip","Dip","Dips","Triceps Dip (Weighted)"]},
  {"id":"dips-chest-version","equipment":["dip_bars"],"category":"calisthenics","tracking_type":"bodyweight_reps","bw_factor":1,"muscles":[{"muscle_id":"chest","role":"primary"},{"muscle_id":"triceps","role":"primary"},{"muscle_id":"front_delts","role":"secondary"}],"aliases":["Chest Dip","Chest Dip (Weighted)"]},
  {"id":"barbell-squat","muscles":[{"muscle_id":"quads","role":"primary"},{"muscle_id":"glutes","role":"primary"},{"muscle_id":"adductors","role":"secondary"},{"muscle_id":"hamstrings","role":"secondary"},{"muscle_id":"lower_back","role":"secondary"}],"aliases":["Squat (Barbell)","Back Squat","Barbell Back Squat"]},
  {"id":"front-barbell-squat","muscles":[{"muscle_id":"quads","role":"primary"},{"muscle_id":"glutes","role":"secondary"},{"muscle_id":"adductors","role":"secondary"},{"muscle_id":"abs","role":"secondary"}],"aliases":["Front Squat (Barbell)","Front Squat"]},
  {"id":"goblet-squat","aliases":["Goblet Squat"]},
  {"id":"hack-squat","aliases":["Hack Squat (Machine)","Hack Squat"]},
  {"id":"leg-press","muscles":[{"muscle_id":"quads","role":"primary"},{"muscle_id":"glutes","role":"secondary"},{"muscle_id":"adductors","role":"secondary"}],"aliases":["Leg Press (Machine)","Leg Press"]},
  {"id":"split-squat-with-dumbbells","muscles":[{"muscle_id":"quads","role":"primary"},{"muscle_id":"glutes","role":"primary"},{"muscle_id":"adductors","role":"secondary"},{"muscle_id":"hamstrings","role":"secondary"}],"aliases":["Bulgarian Split Squat","Split Squat (Dumbbell)"]},
  {"id":"dumbbell-lunges","aliases":["Lunge (Dumbbell)"]},
  {"id":"barbell-lunge","aliases":["Lunge (Barbell)"]},
  {"id":"leg-extensions","aliases":["Leg Extension (Machine)","Leg Extension"]},
  {"id":"lying-leg-curls","aliases":["Lying Leg Curl (Machine)"]},
  {"id":"seated-leg-curl","aliases":["Seated Leg Curl (Machine)"]},
  {"id":"barbell-deadlift","muscles":[{"muscle_id":"glutes","role":"primary"},{"muscle_id":"hamstrings","role":"primary"},{"muscle_id":"lower_back","role":"primary"},{"muscle_id":"quads","role":"secondary"},{"muscle_id":"traps","role":"secondary"},{"muscle_id":"upper_back","role":"secondary"},{"muscle_id":"lats","role":"secondary"},{"muscle_id":"forearms","role":"secondary"}],"aliases":["Deadlift (Barbell)","Conventional Deadlift"]},
  {"id":"sumo-deadlift","aliases":["Sumo Deadlift"]},
  {"id":"trap-bar-deadlift","equipment":["other"],"aliases":["Trap Bar Deadlift"]},
  {"id":"romanian-deadlift","eccentric_heavy":true,"muscles":[{"muscle_id":"hamstrings","role":"primary"},{"muscle_id":"glutes","role":"primary"},{"muscle_id":"lower_back","role":"secondary"},{"muscle_id":"forearms","role":"secondary"}],"aliases":["Romanian Deadlift (Barbell)","RDL"]},
  {"id":"stiff-legged-dumbbell-deadlift","eccentric_heavy":true,"aliases":["Romanian Deadlift (Dumbbell)"]},
  {"id":"good-morning","aliases":["Good Morning (Barbell)"]},
  {"id":"barbell-hip-thrust","category":"strength","muscles":[{"muscle_id":"glutes","role":"primary"},{"muscle_id":"hamstrings","role":"secondary"}],"aliases":["Hip Thrust (Barbell)","Hip Thrust"]},
  {"id":"barbell-glute-bridge","category":"strength","aliases":["Glute Bridge (Barbell)"]},
  {"id":"natural-glute-ham-raise","eccentric_heavy":true,"tracking_type":"bodyweight_reps","aliases":["Nordic Hamstring Curl","Nordic Curl"]},
  {"id":"hyperextensions-back-extensions","aliases":["Back Extension","Hyperextension"]},
  {"id":"thigh-abductor","aliases":["Hip Abduction (Machine)"]},
  {"id":"thigh-adductor","aliases":["Hip Adduction (Machine)"]},
  {"id":"standing-calf-raises","aliases":["Standing Calf Raise (Machine)","Calf Raise"]},
  {"id":"seated-calf-raise","aliases":["Seated Calf Raise"]},
  {"id":"standing-military-press","muscles":[{"muscle_id":"front_delts","role":"primary"},{"muscle_id":"side_delts","role":"secondary"},{"muscle_id":"triceps","role":"secondary"},{"muscle_id":"traps","role":"secondary"}],"aliases":["Overhead Press (Barbell)","OHP","Military Press"]},
  {"id":"dumbbell-shoulder-press","muscles":[{"muscle_id":"front_delts","role":"primary"},{"muscle_id":"side_delts","role":"secondary"},{"muscle_id":"triceps","role":"secondary"}],"aliases":["Shoulder Press (Dumbbell)"]},
  {"id":"machine-shoulder-military-press","aliases":["Shoulder Press (Machine)"]},
  {"id":"arnold-dumbbell-press","aliases":["Arnold Press (Dumbbell)"]},
  {"id":"side-lateral-raise","muscles":[{"muscle_id":"side_delts","role":"primary"},{"muscle_id":"traps","role":"secondary"}],"aliases":["Lateral Raise (Dumbbell)","Lateral Raise"]},
  {"id":"cable-seated-lateral-raise","muscles":[{"muscle_id":"side_delts","role":"primary"}],"aliases":["Lateral Raise (Cable)"]},
  {"id":"reverse-flyes","muscles":[{"muscle_id":"rear_delts","role":"primary"},{"muscle_id":"upper_back","role":"secondary"}],"aliases":["Rear Delt Reverse Fly (Dumbbell)","Reverse Fly (Dumbbell)"]},
  {"id":"reverse-machine-flyes","muscles":[{"muscle_id":"rear_delts","role":"primary"},{"muscle_id":"upper_back","role":"secondary"}],"aliases":["Rear Delt Reverse Fly (Machine)"]},
  {"id":"face-pull","muscles":[{"muscle_id":"rear_delts","role":"primary"},{"muscle_id":"traps","role":"primary"},{"muscle_id":"upper_back","role":"secondary"}],"aliases":["Face Pull","Face Pull (Cable)"]},
  {"id":"barbell-shrug","aliases":["Shrug (Barbell)"]},
  {"id":"dumbbell-shrug","aliases":["Shrug (Dumbbell)"]},
  {"id":"pullups","equipment":["pull_up_bar"],"bw_factor":1,"muscles":[{"muscle_id":"lats","role":"primary"},{"muscle_id":"biceps","role":"secondary"},{"muscle_id":"upper_back","role":"secondary"},{"muscle_id":"rear_delts","role":"secondary"},{"muscle_id":"forearms","role":"secondary"}],"aliases":["Pull Up","Pull-Up","Pull Up (Weighted)","Weighted Pull Up"]},
  {"id":"chin-up","equipment":["pull_up_bar"],"bw_factor":1,"muscles":[{"muscle_id":"lats","role":"primary"},{"muscle_id":"biceps","role":"primary"},{"muscle_id":"upper_back","role":"secondary"},{"muscle_id":"forearms","role":"secondary"}],"aliases":["Chin Up","Chin Up (Weighted)"]},
  {"id":"muscle-up","equipment":["pull_up_bar"],"category":"calisthenics","tracking_type":"bodyweight_reps","bw_factor":1,"aliases":["Muscle Up"]},
  {"id":"band-assisted-pull-up","equipment":["pull_up_bar","bands"],"category":"calisthenics","tracking_type":"bodyweight_reps","bw_factor":1,"aliases":["Assisted Pull Up (Band)"]},
  {"id":"inverted-row","equipment":["other"],"category":"calisthenics","tracking_type":"bodyweight_reps","aliases":["Inverted Row","Australian Pull Up"]},
  {"id":"wide-grip-lat-pulldown","muscles":[{"muscle_id":"lats","role":"primary"},{"muscle_id":"biceps","role":"secondary"},{"muscle_id":"upper_back","role":"secondary"},{"muscle_id":"rear_delts","role":"secondary"}],"aliases":["Lat Pulldown (Cable)","Lat Pulldown"]},
  {"id":"close-grip-front-lat-pulldown","aliases":["Lat Pulldown - Close Grip (Cable)"]},
  {"id":"seated-cable-rows","muscles":[{"muscle_id":"upper_back","role":"primary"},{"muscle_id":"lats","role":"primary"},{"muscle_id":"biceps","role":"secondary"},{"muscle_id":"rear_delts","role":"secondary"}],"aliases":["Seated Cable Row - V Grip (Cable)","Seated Row (Cable)","Seated Cable Row"]},
  {"id":"bent-over-barbell-row","muscles":[{"muscle_id":"upper_back","role":"primary"},{"muscle_id":"lats","role":"primary"},{"muscle_id":"rear_delts","role":"secondary"},{"muscle_id":"biceps","role":"secondary"},{"muscle_id":"lower_back","role":"secondary"}],"aliases":["Bent Over Row (Barbell)","Barbell Row"]},
  {"id":"one-arm-dumbbell-row","muscles":[{"muscle_id":"lats","role":"primary"},{"muscle_id":"upper_back","role":"primary"},{"muscle_id":"biceps","role":"secondary"},{"muscle_id":"rear_delts","role":"secondary"}],"aliases":["Dumbbell Row","Single Arm Dumbbell Row"]},
  {"id":"barbell-curl","aliases":["Bicep Curl (Barbell)","Barbell Curl"]},
  {"id":"dumbbell-bicep-curl","aliases":["Bicep Curl (Dumbbell)","Dumbbell Curl"]},
  {"id":"ez-bar-curl","aliases":["EZ Bar Biceps Curl"]},
  {"id":"hammer-curls","muscles":[{"muscle_id":"biceps","role":"primary"},{"muscle_id":"forearms","role":"secondary"}],"aliases":["Hammer Curl (Dumbbell)"]},
  {"id":"preacher-curl","aliases":["Preacher Curl (Barbell)"]},
  {"id":"triceps-pushdown","aliases":["Triceps Pushdown","Triceps Pushdown (Cable)"]},
  {"id":"triceps-pushdown-rope-attachment","aliases":["Triceps Rope Pushdown"]},
  {"id":"ez-bar-skullcrusher","aliases":["Skullcrusher (Barbell)","Skullcrusher (EZ Bar)","Skull Crusher"]},
  {"id":"cable-rope-overhead-triceps-extension","aliases":["Overhead Triceps Extension (Cable)"]},
  {"id":"tricep-dumbbell-kickback","aliases":["Triceps Kickback (Dumbbell)"]},
  {"id":"plank","tracking_type":"hold","muscles":[{"muscle_id":"abs","role":"primary"},{"muscle_id":"obliques","role":"secondary"}],"aliases":["Plank"]},
  {"id":"side-bridge","tracking_type":"hold_per_side","muscles":[{"muscle_id":"obliques","role":"primary"},{"muscle_id":"abs","role":"secondary"}],"aliases":["Side Plank"]},
  {"id":"hanging-leg-raise","equipment":["pull_up_bar"],"muscles":[{"muscle_id":"abs","role":"primary"},{"muscle_id":"hip_flexors","role":"secondary"},{"muscle_id":"forearms","role":"secondary"}],"aliases":["Hanging Leg Raise"]},
  {"id":"crunches","aliases":["Crunch"]},
  {"id":"cable-crunch","aliases":["Cable Crunch"]},
  {"id":"ab-roller","equipment":["other"],"category":"calisthenics","tracking_type":"bodyweight_reps","aliases":["Ab Wheel"]},
  {"id":"russian-twist","muscles":[{"muscle_id":"obliques","role":"primary"},{"muscle_id":"abs","role":"secondary"}],"aliases":["Russian Twist"]},
  {"id":"running-treadmill","aliases":["Running","Treadmill","Running (Treadmill)"]},
  {"id":"bicycling-stationary","aliases":["Cycling (Stationary)","Stationary Bike"]},
  {"id":"bicycling","aliases":["Cycling"]},
  {"id":"rowing-stationary","aliases":["Rowing Machine"]}
]
```

`data/curated/exercises-extra.json`:

```json
[
  {"id":"dead-hang","name":"Dead Hang","source":"curated","category":"calisthenics","equipment":["pull_up_bar"],"mechanic":"isolation","force":"static","level":"beginner","instructions":["Hang from the bar with straight arms and a shoulder-width grip.","Keep your shoulders active, not shrugged into your ears.","Breathe steadily and hold for time."],"tracking_type":"hold","bw_factor":1,"eccentric_heavy":false,"straight_arm":false,"muscles":[{"muscle_id":"forearms","role":"primary"},{"muscle_id":"lats","role":"secondary"}],"media":[],"aliases":["Dead Hang"]},
  {"id":"hollow-body-hold","name":"Hollow Body Hold","source":"curated","category":"calisthenics","equipment":[],"mechanic":"isolation","force":"static","level":"beginner","instructions":["Lie on your back with arms overhead.","Press your lower back into the floor and lift your shoulders and legs a few centimetres.","Hold the banana shape without letting your lower back lift."],"tracking_type":"hold","bw_factor":null,"eccentric_heavy":false,"straight_arm":false,"muscles":[{"muscle_id":"abs","role":"primary"},{"muscle_id":"hip_flexors","role":"secondary"}],"media":[],"aliases":["Hollow Hold","Hollow Body Hold"]},
  {"id":"l-sit","name":"L-Sit","source":"curated","category":"calisthenics","equipment":[],"mechanic":"compound","force":"static","level":"intermediate","instructions":["Support yourself on the floor, parallettes or dip bars with straight arms.","Lift your straight legs to horizontal, pointing your toes.","Push your shoulders down and hold."],"tracking_type":"hold","bw_factor":null,"eccentric_heavy":false,"straight_arm":false,"muscles":[{"muscle_id":"hip_flexors","role":"primary"},{"muscle_id":"abs","role":"primary"},{"muscle_id":"triceps","role":"secondary"},{"muscle_id":"quads","role":"secondary"}],"media":[],"aliases":["L-Sit Hold","L Sit"]},
  {"id":"pike-push-up","name":"Pike Push-Up","source":"curated","category":"calisthenics","equipment":[],"mechanic":"compound","force":"push","level":"beginner","instructions":["Start in a push-up position and walk your feet in until your hips are high.","Bend your elbows to lower the top of your head towards the floor between your hands.","Press back up to straight arms."],"tracking_type":"bodyweight_reps","bw_factor":null,"eccentric_heavy":false,"straight_arm":false,"muscles":[{"muscle_id":"front_delts","role":"primary"},{"muscle_id":"triceps","role":"secondary"},{"muscle_id":"side_delts","role":"secondary"}],"media":[],"aliases":["Pike Pushup","Pike Push Up"]}
]
```

- [ ] **Step 2: Write the failing test**

`data/test/pipeline.test.ts`:

```ts
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { REF_TIMESTAMP, sqlLiteral, toJson, toSql } from '../src/emit';
import { applyOverrides } from '../src/overrides';
import { buildReference, type BuildInputs } from '../src/pipeline';
import type { ExerciseDef, FedbExercise, FedbMuscleMap, MuscleDef, Reference } from '../src/types';
import { validateReference } from '../src/validate';
import { assignRefVersions } from '../src/versioning';

const read = <T>(p: string): T => JSON.parse(readFileSync(new URL(p, import.meta.url), 'utf8')) as T;
const muscles = read<MuscleDef[]>('../curated/muscles.json');
const muscleMap = read<FedbMuscleMap>('../curated/fedb-muscle-map.json');

const FEDB: FedbExercise[] = [
  {
    id: 'Pullups', name: 'Pullups', force: 'pull', level: 'beginner', mechanic: 'compound', equipment: 'body only',
    primaryMuscles: ['lats'], secondaryMuscles: ['biceps', 'middle back'], instructions: ['Pull.'], category: 'strength',
    images: ['Pullups/0.jpg'],
  },
  {
    id: 'Barbell_Squat', name: 'Barbell Squat', force: 'push', level: 'beginner', mechanic: 'compound', equipment: 'barbell',
    primaryMuscles: ['quadriceps'], secondaryMuscles: ['glutes'], instructions: ["Squat, don't bounce."], category: 'strength',
    images: [],
  },
];

function inputs(over: Partial<BuildInputs> = {}): BuildInputs {
  return {
    fedb: FEDB,
    muscles,
    muscleMap,
    overrides: [{ id: 'pullups', equipment: ['pull_up_bar'], aliases: ['Pull Up'] }],
    extras: [],
    previous: null,
    ...over,
  };
}

describe('applyOverrides', () => {
  const base = buildReference(inputs({ overrides: [] })).exercises as unknown as ExerciseDef[];
  it('replaces fields and appends aliases', () => {
    const out = applyOverrides(base, [{ id: 'pullups', bw_factor: 0.9, aliases: ['Pull Up', 'Pull Up'] }]);
    const pu = out.find((e) => e.id === 'pullups')!;
    expect(pu.bw_factor).toBe(0.9);
    expect(pu.aliases).toEqual(['Pull Up']);
  });
  it('rejects unknown ids', () => {
    expect(() => applyOverrides(base, [{ id: 'nope' }])).toThrow(/unknown exercise "nope"/);
  });
});

describe('buildReference', () => {
  it('builds version 1 with every row at ref_version 1', () => {
    const ref = buildReference(inputs());
    expect(ref.version).toBe(1);
    expect(ref.muscles).toHaveLength(22);
    expect(ref.exercises.map((e) => e.id)).toEqual(['barbell-squat', 'pullups']);
    expect(ref.exercises.every((e) => e.ref_version === 1 && e.user_id === null && e.created_at === REF_TIMESTAMP)).toBe(true);
    expect(ref.exercises[1]).toMatchObject({ equipment: ['pull_up_bar'], aliases: ['Pull Up'], bw_factor: 1 });
    expect(ref).toMatchObject({ skills: [], skill_steps: [], skill_step_prereqs: [], foods: [] });
  });

  it('keeps the version when nothing changed, and bumps only changed rows', () => {
    const v1 = buildReference(inputs());
    expect(buildReference(inputs({ previous: v1 })).version).toBe(1);
    const v2 = buildReference(inputs({ previous: v1, overrides: [{ id: 'pullups', equipment: ['pull_up_bar'], aliases: ['Pull Up', 'Pullup'] }] }));
    expect(v2.version).toBe(2);
    expect(v2.exercises.find((e) => e.id === 'pullups')!.ref_version).toBe(2);
    expect(v2.exercises.find((e) => e.id === 'barbell-squat')!.ref_version).toBe(1);
    expect(v2.muscles.every((m) => m.ref_version === 1)).toBe(true);
  });

  it('bumps when an exercise disappears', () => {
    const v1 = buildReference(inputs());
    expect(buildReference(inputs({ previous: v1, fedb: FEDB.slice(0, 1) })).version).toBe(2);
  });

  it('fails with a readable list of problems', () => {
    const bad = [{ ...FEDB[0]!, id: 'Mystery', name: 'Mystery', primaryMuscles: ['wings'] }];
    expect(() => buildReference(inputs({ fedb: bad, overrides: [] }))).toThrow(/fedb muscle "wings" is not mapped/);
  });
});

describe('validateReference', () => {
  it('flags missing primaries, unknown equipment, alias clashes and bw_factor on loaded lifts', () => {
    const ref = buildReference(inputs());
    const broken: Reference = {
      ...ref,
      exercises: ref.exercises.map((e) =>
        e.id === 'barbell-squat'
          ? { ...e, muscles: [{ muscle_id: 'quads', role: 'secondary' }], equipment: ['hoverboard'], aliases: ['pull up'], bw_factor: 0.5 }
          : e,
      ),
    };
    expect(validateReference(broken)).toEqual([
      'barbell-squat: unknown equipment hoverboard',
      'barbell-squat: no primary muscle',
      'barbell-squat: bw_factor on a loaded exercise',
      'pullups: name/alias "Pull Up" already used by barbell-squat',
    ]);
  });
});

describe('assignRefVersions', () => {
  it('starts at 1 with no previous build', () => {
    expect(assignRefVersions(null, muscles, []).version).toBe(1);
  });
});

describe('emit', () => {
  it('escapes SQL literals', () => {
    expect(sqlLiteral("it's")).toBe("'it''s'");
    expect(sqlLiteral(null)).toBe('NULL');
    expect(sqlLiteral(true)).toBe('1');
    expect(sqlLiteral(['a'])).toBe(`'["a"]'`);
    expect(() => sqlLiteral('a\nb')).toThrow(/newline/);
  });
  it('writes one statement per line, ending with the version', () => {
    const ref = buildReference(inputs());
    const lines = toSql(ref).trimEnd().split('\n');
    expect(lines).toHaveLength(22 + 2 + 1);
    expect(lines.every((l) => l.startsWith('INSERT OR REPLACE INTO ') && l.endsWith(');'))).toBe(true);
    expect(lines.at(-1)).toBe("INSERT OR REPLACE INTO reference_meta (key, value) VALUES ('version', '1');");
    expect(lines.find((l) => l.includes("'barbell-squat'"))).toContain(`'["Squat, don''t bounce."]'`);
  });
  it('writes JSON that parses back to the reference', () => {
    const ref = buildReference(inputs());
    expect(JSON.parse(toJson(ref))).toEqual(ref);
  });
});
```

- [ ] **Step 3: Run the test to verify it fails**

Run: `pnpm -C data exec vitest run test/pipeline.test.ts`
Expected: FAIL. `../src/emit` (and the other new modules) cannot be resolved.

- [ ] **Step 4: Implement**

`data/src/overrides.ts`:

```ts
import { sortMuscles } from './transform';
import type { ExerciseDef, ExerciseOverride } from './types';

/** Applies curated overrides by id. Throws when an override names an unknown exercise. */
export function applyOverrides(exercises: ExerciseDef[], overrides: ExerciseOverride[]): ExerciseDef[] {
  const byId = new Map(exercises.map((e) => [e.id, e]));
  for (const o of overrides) {
    const e = byId.get(o.id);
    if (!e) throw new Error(`override for unknown exercise "${o.id}"`);
    const { id: _id, aliases, muscles, ...fields } = o;
    byId.set(o.id, {
      ...e,
      ...fields,
      muscles: muscles ? sortMuscles(muscles) : e.muscles,
      aliases: [...new Set([...e.aliases, ...(aliases ?? [])])],
    });
  }
  return exercises.map((e) => byId.get(e.id)!);
}
```

`data/src/versioning.ts`:

```ts
import type { ExerciseDef, MuscleDef, MuscleRow, Reference } from './types';

/** Stable content key: the def fields only, in a fixed order, ignoring ref_version and sync bookkeeping. */
function exerciseKey(e: ExerciseDef): string {
  return JSON.stringify([
    e.id, e.name, e.source, e.category, e.equipment, e.mechanic, e.force, e.level, e.instructions, e.tracking_type,
    e.bw_factor, e.eccentric_heavy, e.straight_arm, e.muscles, e.media, e.aliases,
  ]);
}

function muscleKey(m: MuscleDef): string {
  return JSON.stringify([
    m.id, m.name, m.region, m.musclemap_ids, m.tau_h, m.capacity_c, m.weekly_target_min, m.weekly_target_max,
  ]);
}

export interface Versioned {
  version: number;
  muscles: MuscleRow[];
  exerciseVersions: Map<string, number>;
}

/**
 * Decides the new reference version and each row's ref_version.
 * Unchanged rows keep their previous ref_version, so GET /v1/reference?since=N returns only real changes.
 * The version bumps by one only when something was added, changed or removed.
 */
export function assignRefVersions(prev: Reference | null, muscles: MuscleDef[], exercises: ExerciseDef[]): Versioned {
  const prevVersion = prev?.version ?? 0;
  const prevMuscles = new Map((prev?.muscles ?? []).map((m) => [m.id, m]));
  const prevExercises = new Map((prev?.exercises ?? []).map((e) => [e.id, e]));
  const next = prevVersion + 1;

  let changed = prev === null;
  const muscleRows = muscles.map((m) => {
    const old = prevMuscles.get(m.id);
    const same = old !== undefined && muscleKey(old) === muscleKey(m);
    if (!same) changed = true;
    return { m, same, oldVersion: old?.ref_version };
  });
  const exerciseRows = exercises.map((e) => {
    const old = prevExercises.get(e.id);
    const same = old !== undefined && exerciseKey(old) === exerciseKey(e);
    if (!same) changed = true;
    return { id: e.id, same, oldVersion: old?.ref_version };
  });
  const ids = new Set(exercises.map((e) => e.id));
  if ([...prevExercises.keys()].some((id) => !ids.has(id))) changed = true;
  const muscleIds = new Set(muscles.map((m) => m.id));
  if ([...prevMuscles.keys()].some((id) => !muscleIds.has(id))) changed = true;

  const version = changed ? next : prevVersion;
  return {
    version,
    muscles: muscleRows.map(({ m, same, oldVersion }) => ({ ...m, ref_version: same ? oldVersion! : version })),
    exerciseVersions: new Map(exerciseRows.map(({ id, same, oldVersion }) => [id, same ? oldVersion! : version])),
  };
}
```

`data/src/emit.ts`:

```ts
import type { ExerciseDef, ExerciseRow, Reference } from './types';

/** created_at/updated_at for global reference rows. Fixed so rebuilding does not churn the outputs. */
export const REF_TIMESTAMP = '2026-01-01T00:00:00.000Z';

export function toExerciseRow(def: ExerciseDef, refVersion: number): ExerciseRow {
  return {
    ...def,
    user_id: null,
    ref_version: refVersion,
    created_at: REF_TIMESTAMP,
    updated_at: REF_TIMESTAMP,
    deleted_at: null,
    server_seq: 0,
  };
}

/** One SQL literal. Objects and arrays become JSON text; booleans become 0/1. */
export function sqlLiteral(v: unknown): string {
  if (v === null || v === undefined) return 'NULL';
  if (typeof v === 'boolean') return v ? '1' : '0';
  if (typeof v === 'number') {
    if (!Number.isFinite(v)) throw new Error(`non-finite number ${v}`);
    return String(v);
  }
  const s = typeof v === 'string' ? v : JSON.stringify(v);
  if (/[\r\n]/.test(s)) throw new Error(`raw newline in SQL literal: ${s.slice(0, 60)}`);
  return `'${s.replace(/'/g, "''")}'`;
}

function insert(table: string, row: Record<string, unknown>): string {
  const cols = Object.keys(row);
  return `INSERT OR REPLACE INTO ${table} (${cols.join(', ')}) VALUES (${cols.map((c) => sqlLiteral(row[c])).join(', ')});`;
}

const EXERCISE_COLUMNS = [
  'id', 'user_id', 'name', 'source', 'category', 'equipment', 'mechanic', 'force', 'level', 'instructions',
  'tracking_type', 'bw_factor', 'eccentric_heavy', 'straight_arm', 'muscles', 'media', 'aliases', 'ref_version',
  'created_at', 'updated_at', 'deleted_at', 'server_seq',
] as const;

const MUSCLE_COLUMNS = [
  'id', 'name', 'region', 'musclemap_ids', 'tau_h', 'capacity_c', 'weekly_target_min', 'weekly_target_max', 'ref_version',
] as const;

function pick<K extends string>(row: Record<string, unknown>, cols: readonly K[]): Record<K, unknown> {
  return Object.fromEntries(cols.map((c) => [c, row[c]])) as Record<K, unknown>;
}

/** backend/seed/reference.sql. Exactly one statement per line (backend/vitest.config.ts relies on it). */
export function toSql(ref: Reference): string {
  const lines = [
    ...ref.muscles.map((m) => insert('muscles', pick(m as unknown as Record<string, unknown>, MUSCLE_COLUMNS))),
    ...ref.exercises.map((e) => insert('exercises', pick(e as unknown as Record<string, unknown>, EXERCISE_COLUMNS))),
    insert('reference_meta', { key: 'version', value: String(ref.version) }),
  ];
  return lines.join('\n') + '\n';
}

/** ios/Eddy/Resources/reference.json. One row per line for readable diffs. */
export function toJson(ref: Reference): string {
  const arr = (rows: unknown[]) => (rows.length === 0 ? '[]' : `[\n${rows.map((r) => JSON.stringify(r)).join(',\n')}\n]`);
  return (
    `{"version":${ref.version},\n` +
    `"muscles":${arr(ref.muscles)},\n` +
    `"exercises":${arr(ref.exercises)},\n` +
    `"skills":${arr(ref.skills)},\n` +
    `"skill_steps":${arr(ref.skill_steps)},\n` +
    `"skill_step_prereqs":${arr(ref.skill_step_prereqs)},\n` +
    `"foods":${arr(ref.foods)}}\n`
  );
}
```

`data/src/validate.ts`:

```ts
import { validateMuscles } from './muscles';
import { CATEGORIES, TRACKING_TYPES, type Reference } from './types';
import { EQUIPMENT } from './vocab';

const SLUG = /^[a-z0-9]+(-[a-z0-9]+)*$/;
const BODYWEIGHT_TYPES = new Set(['bodyweight_reps', 'reps_per_side', 'hold', 'hold_per_side']);

/** Schema checks for the whole reference set (spec §12). Returns problems; empty means valid. */
export function validateReference(ref: Reference): string[] {
  const errors = validateMuscles(ref.muscles);
  const muscleIds = new Set(ref.muscles.map((m) => m.id));
  const equipment = new Set<string>(EQUIPMENT);
  const categories = new Set<string>(CATEGORIES);
  const tracking = new Set<string>(TRACKING_TYPES);
  const seen = new Set<string>();
  const names = new Map<string, string>();

  for (const e of ref.exercises) {
    if (seen.has(e.id)) errors.push(`${e.id}: duplicate id`);
    seen.add(e.id);
    if (!SLUG.test(e.id)) errors.push(`${e.id}: id is not a slug`);
    if (!categories.has(e.category)) errors.push(`${e.id}: bad category ${e.category}`);
    if (!tracking.has(e.tracking_type)) errors.push(`${e.id}: bad tracking_type ${e.tracking_type}`);
    for (const q of e.equipment) if (!equipment.has(q)) errors.push(`${e.id}: unknown equipment ${q}`);
    if (!e.muscles.some((m) => m.role === 'primary')) errors.push(`${e.id}: no primary muscle`);
    const mids = e.muscles.map((m) => m.muscle_id);
    if (new Set(mids).size !== mids.length) errors.push(`${e.id}: muscle listed twice`);
    for (const m of mids) if (!muscleIds.has(m)) errors.push(`${e.id}: unknown muscle ${m}`);
    if (e.bw_factor !== null && !BODYWEIGHT_TYPES.has(e.tracking_type)) errors.push(`${e.id}: bw_factor on a loaded exercise`);
    for (const label of [e.name, ...e.aliases]) {
      const key = label.trim().toLowerCase();
      const owner = names.get(key);
      if (owner && owner !== e.id) errors.push(`${e.id}: name/alias "${label}" already used by ${owner}`);
      names.set(key, e.id);
    }
  }
  return errors;
}
```

`data/src/pipeline.ts`:

```ts
import { toExerciseRow } from './emit';
import { validateMuscleMap } from './muscles';
import { applyOverrides } from './overrides';
import { transformFedb } from './transform';
import type { ExerciseDef, ExerciseOverride, FedbExercise, FedbMuscleMap, MuscleDef, Reference } from './types';
import { validateReference } from './validate';
import { assignRefVersions } from './versioning';

export interface BuildInputs {
  fedb: FedbExercise[];
  muscles: MuscleDef[];
  muscleMap: FedbMuscleMap;
  overrides: ExerciseOverride[];
  extras: ExerciseDef[];
  previous: Reference | null;
}

/** Pure: sources in, validated Reference out. Throws with every problem listed when validation fails. */
export function buildReference(input: BuildInputs): Reference {
  const fedbMuscles = new Set(input.fedb.flatMap((e) => [...e.primaryMuscles, ...e.secondaryMuscles]));
  const mapErrors = validateMuscleMap(input.muscleMap, fedbMuscles);
  if (mapErrors.length > 0) throw new Error(`fedb-muscle-map.json:\n${mapErrors.join('\n')}`);

  const generated = input.fedb.map((e) => transformFedb(e, input.muscleMap));
  const defs = applyOverrides([...generated, ...input.extras], input.overrides).sort((a, b) => a.id.localeCompare(b.id));
  const versioned = assignRefVersions(input.previous, input.muscles, defs);
  const ref: Reference = {
    version: versioned.version,
    muscles: versioned.muscles,
    exercises: defs.map((d) => toExerciseRow(d, versioned.exerciseVersions.get(d.id)!)),
    skills: [],
    skill_steps: [],
    skill_step_prereqs: [],
    foods: [],
  };
  const errors = validateReference(ref);
  if (errors.length > 0) throw new Error(`reference data is invalid:\n${errors.join('\n')}`);
  return ref;
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `pnpm -C data exec vitest run && pnpm -C data typecheck`
Expected: `Test Files  3 passed (3)`, `Tests  35 passed (35)`. tsc is clean.

- [ ] **Step 6: Commit**

```bash
git add data/curated data/src data/test/pipeline.test.ts
git commit -m "feat(data): overrides with Hevy aliases, ref versioning, validation, SQL/JSON emitters"
```

---

### Task 13: Fetch + build scripts; generate and commit the reference outputs

**Files:**
- Create: `data/scripts/fetch-sources.ts`, `data/scripts/build.ts`
- Modify: `package.json` (root; add `seed:fetch`, `seed:build`)
- Generate (commit): `backend/seed/reference.sql`, `ios/Eddy/Resources/reference.json`, `data/version.json`
- Test: `data/test/outputs.test.ts`

**Interfaces:**
- Consumes: `buildReference`, `toSql`, `toJson` (Task 12).
- Produces: the committed seed. `backend/vitest.config.ts` (Task 1) loads `backend/seed/reference.sql` into every backend test file from now on (22 muscles and 880 exercises; `reference_meta.version = 1`).
- free-exercise-db is pinned to commit `f00c92c7dcf1216a928a52c3706c7ce8e2f71ed5` (876 exercises).

- [ ] **Step 1: Write the failing test**

`data/test/outputs.test.ts`:

```ts
import { existsSync, readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { toJson, toSql } from '../src/emit';
import { buildReference } from '../src/pipeline';
import type { Reference } from '../src/types';
import { validateReference } from '../src/validate';

const root = new URL('../../', import.meta.url);
const jsonPath = new URL('ios/Eddy/Resources/reference.json', root);
const sqlPath = new URL('backend/seed/reference.sql', root);
const sourcesPath = new URL('data/sources/free-exercise-db.json', root);
const read = <T>(u: URL): T => JSON.parse(readFileSync(u, 'utf8')) as T;

describe('committed reference outputs', () => {
  const ref = read<Reference>(jsonPath);
  const byId = new Map(ref.exercises.map((e) => [e.id, e]));

  it('pass schema validation', () => {
    expect(validateReference(ref)).toEqual([]);
    expect(ref.exercises.length).toBeGreaterThan(870);
  });

  it('have the SQL seed at the same version', () => {
    expect(readFileSync(sqlPath, 'utf8')).toContain(`VALUES ('version', '${ref.version}');`);
    expect(read<{ version: number }>(new URL('data/version.json', root)).version).toBe(ref.version);
  });

  it('carry the curated bodyweight factors and muscle fixes', () => {
    expect(byId.get('pullups')).toMatchObject({ bw_factor: 1, equipment: ['pull_up_bar'], tracking_type: 'bodyweight_reps' });
    expect(byId.get('pushups')!.bw_factor).toBe(0.64);
    expect(byId.get('dips-triceps-version')).toMatchObject({ bw_factor: 1, equipment: ['dip_bars'] });
    expect(byId.get('face-pull')!.muscles.filter((m) => m.role === 'primary').map((m) => m.muscle_id)).toEqual(['rear_delts', 'traps']);
    expect(byId.get('standing-military-press')!.muscles.slice(0, 2)).toEqual([
      { muscle_id: 'front_delts', role: 'primary' },
      { muscle_id: 'side_delts', role: 'secondary' },
    ]);
    expect(byId.get('plank')!.tracking_type).toBe('hold');
    expect(byId.get('romanian-deadlift')!.eccentric_heavy).toBe(true);
  });

  it.skipIf(!existsSync(sourcesPath))('are up to date with the sources (rebuild with `pnpm seed:build`)', () => {
    const rebuilt = buildReference({
      fedb: read(sourcesPath),
      muscles: read(new URL('data/curated/muscles.json', root)),
      muscleMap: read(new URL('data/curated/fedb-muscle-map.json', root)),
      overrides: read(new URL('data/curated/exercise-overrides.json', root)),
      extras: read(new URL('data/curated/exercises-extra.json', root)),
      previous: ref,
    });
    expect(toJson(rebuilt)).toBe(readFileSync(jsonPath, 'utf8'));
    expect(toSql(rebuilt)).toBe(readFileSync(sqlPath, 'utf8'));
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C data exec vitest run test/outputs.test.ts`
Expected: FAIL with `ENOENT: no such file or directory, open '…/ios/Eddy/Resources/reference.json'`.

- [ ] **Step 3: Write the scripts and root scripts**

`data/scripts/fetch-sources.ts`:

```ts
import { mkdir, writeFile } from 'node:fs/promises';

/** Pinned free-exercise-db commit (2026-09-27). Bump deliberately, then rebuild and review the diff. */
const FEDB_COMMIT = 'f00c92c7dcf1216a928a52c3706c7ce8e2f71ed5';
const FEDB_URL = `https://raw.githubusercontent.com/yuhonas/free-exercise-db/${FEDB_COMMIT}/dist/exercises.json`;

const outDir = new URL('../sources/', import.meta.url);
await mkdir(outDir, { recursive: true });
const res = await fetch(FEDB_URL);
if (!res.ok) throw new Error(`GET ${FEDB_URL} → ${res.status}`);
const data = (await res.json()) as unknown[];
if (!Array.isArray(data) || data.length < 800) throw new Error(`unexpected free-exercise-db payload (${Array.isArray(data) ? data.length : typeof data})`);
await writeFile(new URL('free-exercise-db.json', outDir), JSON.stringify(data));
console.log(`free-exercise-db@${FEDB_COMMIT.slice(0, 7)}: ${data.length} exercises → data/sources/free-exercise-db.json`);
```

`data/scripts/build.ts`:

```ts
import { existsSync } from 'node:fs';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { toJson, toSql } from '../src/emit';
import { buildReference } from '../src/pipeline';
import type { Reference } from '../src/types';

const root = new URL('../../', import.meta.url);
const at = (p: string) => new URL(p, root);
const readJson = async <T>(p: string): Promise<T> => JSON.parse(await readFile(at(p), 'utf8')) as T;

const fedbPath = 'data/sources/free-exercise-db.json';
if (!existsSync(at(fedbPath))) {
  console.error('Missing data/sources/free-exercise-db.json. Run `pnpm seed:fetch` first.');
  process.exit(1);
}
const jsonOut = 'ios/Eddy/Resources/reference.json';
const previous = existsSync(at(jsonOut)) ? await readJson<Reference>(jsonOut) : null;

const ref = buildReference({
  fedb: await readJson(fedbPath),
  muscles: await readJson('data/curated/muscles.json'),
  muscleMap: await readJson('data/curated/fedb-muscle-map.json'),
  overrides: await readJson('data/curated/exercise-overrides.json'),
  extras: await readJson('data/curated/exercises-extra.json'),
  previous,
});

await mkdir(at('backend/seed/'), { recursive: true });
await mkdir(at('ios/Eddy/Resources/'), { recursive: true });
await writeFile(at('backend/seed/reference.sql'), toSql(ref));
await writeFile(at(jsonOut), toJson(ref));
await writeFile(at('data/version.json'), JSON.stringify({ version: ref.version }, null, 2) + '\n');
console.log(
  `reference v${ref.version}${previous && previous.version === ref.version ? ' (unchanged)' : ''}: ` +
    `${ref.muscles.length} muscles, ${ref.exercises.length} exercises`,
);
```

Replace the root `package.json` with:

`package.json`:

```json
{
  "name": "eddy",
  "private": true,
  "packageManager": "pnpm@11.11.0",
  "engines": { "node": ">=26" },
  "scripts": {
    "test": "pnpm -r test",
    "typecheck": "pnpm -r typecheck",
    "seed:fetch": "pnpm --filter @eddy/data fetch-sources",
    "seed:build": "pnpm --filter @eddy/data build"
  }
}
```

- [ ] **Step 4: Fetch the source and build**

Run: `pnpm seed:fetch && pnpm seed:build && pnpm seed:build`
Expected:

```
free-exercise-db@f00c92c: 876 exercises → data/sources/free-exercise-db.json
reference v1: 22 muscles, 880 exercises
reference v1 (unchanged): 22 muscles, 880 exercises
```

The second build proves the build is stable: rebuilding must not bump the version. The run writes `backend/seed/reference.sql` (about 1.5 MB, 903 lines), `ios/Eddy/Resources/reference.json` (about 1.5 MB) and `data/version.json` (`{ "version": 1 }`).

- [ ] **Step 5: Run the data and backend suites**

Run: `pnpm -C data exec vitest run && pnpm -C backend exec vitest run`
Expected: data `Tests  39 passed (39)`, including the freshness check, which runs because `data/sources/` now exists. Backend: every test still passes, now with the seed loaded (about 1 s of extra setup).

- [ ] **Step 6: Commit**

```bash
git add package.json data/scripts data/test/outputs.test.ts data/version.json backend/seed/reference.sql ios/Eddy/Resources/reference.json
git commit -m "feat(data): fetch/build scripts; generate reference seed v1 (22 muscles, 880 exercises)"
```

---

### Task 14: GET /v1/reference

**Files:**
- Create: `backend/src/reference/routes.ts`
- Modify: `backend/src/app.ts` (mount `/v1/reference`)
- Test: `backend/test/reference.test.ts`

**Interfaces:**
- Consumes: `decodeRow`, `SYNC_TABLES.exercises` (Task 4); `requireUser`.
- Produces: `referenceRoutes`. `GET /v1/reference?since=<int>` → `{ version }` when `since >= version`. Otherwise it returns `{ version, muscles, exercises }`, with rows whose `ref_version > since`: global exercises only, wire format. `since` must match `^\d+$` (400 otherwise). The default is 0.

- [ ] **Step 1: Write the failing test**

`backend/test/reference.test.ts`:

```ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { api, authed, createTestUser } from './helpers';

interface RefBody {
  version: number;
  muscles?: { id: string; musclemap_ids: string[]; ref_version: number }[];
  exercises?: { id: string; user_id: null; muscles: unknown[]; eccentric_heavy: boolean; ref_version: number }[];
}

describe('seed', () => {
  it('is applied by test/setup.ts', async () => {
    const m = await env.DB.prepare(`SELECT count(*) AS n FROM muscles`).first<{ n: number }>();
    expect(m!.n).toBe(22);
    const e = await env.DB.prepare(`SELECT count(*) AS n FROM exercises WHERE user_id IS NULL`).first<{ n: number }>();
    expect(e!.n).toBeGreaterThan(870);
  });
});

describe('GET /v1/reference', () => {
  it('requires auth', async () => {
    expect((await api('/v1/reference')).status).toBe(401);
  });

  it('returns everything for since=0 with wire-format rows', async () => {
    const u = await createTestUser();
    const res = await authed(api, u.accessToken)('/v1/reference?since=0');
    expect(res.status).toBe(200);
    const body = await res.json<RefBody>();
    expect(body.version).toBeGreaterThanOrEqual(1);
    expect(body.muscles).toHaveLength(22);
    expect(body.muscles!.find((m) => m.id === 'chest')!.musclemap_ids).toContain('chest');
    const pull = body.exercises!.find((e) => e.id === 'pullups')!;
    expect(pull.user_id).toBeNull();
    expect(Array.isArray(pull.muscles)).toBe(true);
    expect(typeof pull.eccentric_heavy).toBe('boolean');
  });

  it('returns only { version } when the client is current', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const { version } = await (await call('/v1/reference')).json<RefBody>();
    expect(await (await call(`/v1/reference?since=${version}`)).json()).toEqual({ version });
  });

  it('returns only rows changed after `since`', async () => {
    const u = await createTestUser();
    await env.DB.batch([
      env.DB.prepare(`UPDATE reference_meta SET value = '99' WHERE key = 'version'`),
      env.DB.prepare(`UPDATE exercises SET ref_version = 99, name = 'Pull-up' WHERE id = 'pullups'`),
    ]);
    const body = await (await authed(api, u.accessToken)('/v1/reference?since=98')).json<RefBody>();
    expect(body.version).toBe(99);
    expect(body.muscles).toEqual([]);
    expect(body.exercises!.map((e) => e.id)).toEqual(['pullups']);
  });

  it('never includes custom exercises', async () => {
    const u = await createTestUser();
    await env.DB.prepare(
      `INSERT INTO exercises (id, user_id, name, source, category, equipment, instructions, tracking_type, muscles, media, aliases, ref_version, created_at, updated_at)
       VALUES ('custom-1', ?, 'Mine', 'custom', 'strength', '[]', '[]', 'weight_reps', '[]', '[]', '[]', 1000, 'x', 'x')`,
    ).bind(u.userId).run();
    const body = await (await authed(api, u.accessToken)('/v1/reference?since=0')).json<RefBody>();
    expect(body.exercises!.some((e) => e.id === 'custom-1')).toBe(false);
  });

  it('rejects a bad since', async () => {
    const u = await createTestUser();
    expect((await authed(api, u.accessToken)('/v1/reference?since=-1')).status).toBe(400);
    expect((await authed(api, u.accessToken)('/v1/reference?since=abc')).status).toBe(400);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/reference.test.ts`
Expected: the `seed` test passes. The endpoint tests FAIL with 404 `not_found` (for example, "requires auth" expects 401 but receives 404).

- [ ] **Step 3: Implement**

`backend/src/reference/routes.ts`:

```ts
import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import { decodeRow, SYNC_TABLES } from '../db/sync-tables';
import type { AppEnv } from '../env';
import { badRequest } from '../lib/errors';

export const referenceRoutes = new Hono<AppEnv>();
referenceRoutes.use('*', requireUser);

/** GET /v1/reference?since=<int>: reference rows with ref_version > since, or just { version } when current. */
referenceRoutes.get('/', async (c) => {
  const raw = c.req.query('since') ?? '0';
  if (!/^\d+$/.test(raw)) throw badRequest('since must be a non-negative integer');
  const since = Number(raw);
  const db = c.env.DB;
  const meta = await db.prepare(`SELECT value FROM reference_meta WHERE key = 'version'`).first<{ value: string }>();
  const version = meta ? Number(meta.value) : 0;
  if (since >= version) return c.json({ version });

  const muscles = await db
    .prepare(`SELECT * FROM muscles WHERE ref_version > ? ORDER BY id`)
    .bind(since)
    .all<Record<string, unknown>>();
  const exercises = await db
    .prepare(`SELECT * FROM exercises WHERE user_id IS NULL AND ref_version > ? ORDER BY id`)
    .bind(since)
    .all<Record<string, unknown>>();
  return c.json({
    version,
    muscles: muscles.results.map((m) => ({ ...m, musclemap_ids: JSON.parse(m.musclemap_ids as string) as string[] })),
    exercises: exercises.results.map((e) => decodeRow(SYNC_TABLES.exercises!, e)),
  });
});
```

Replace `backend/src/app.ts` with:

```ts
import { Hono } from 'hono';
import { authRoutes } from './auth/routes';
import type { AppEnv } from './env';
import { errorHandler, notFound } from './lib/errors';
import { referenceRoutes } from './reference/routes';
import { syncRoutes } from './sync/routes';

export function buildApp(): Hono<AppEnv> {
  const app = new Hono<AppEnv>();
  app.onError(errorHandler);
  app.notFound(notFound);
  app.get('/v1/health', (c) => c.json({ ok: true }));
  app.route('/v1/auth', authRoutes);
  app.route('/v1/sync', syncRoutes);
  app.route('/v1/reference', referenceRoutes);
  return app;
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/reference.test.ts`
Expected: `Tests  7 passed (7)`.

- [ ] **Step 5: Commit**

```bash
git add backend/src/reference backend/src/app.ts backend/test/reference.test.ts
git commit -m "feat(backend): GET /v1/reference with ref_version deltas"
```

---

### Task 15: Name matching (fuzzy) and the exercise repository

**Files:**
- Create: `backend/src/lib/fuzzy.ts`, `backend/src/exercises/repo.ts`
- Test: `backend/test/fuzzy.test.ts`

**Interfaces:**
- Produces:
  - `normalizeName(s)`: lowercase; accents stripped; Hevy's `(Qualifier)` moved to the front; punctuation becomes spaces; `pull ups`/`pullups` → `pull up` (likewise push, chin, sit); `db` → `dumbbell`, `bb` → `barbell`; trailing `s` dropped on words longer than 3 letters that do not end in `ss`.
  - `trigrams(normalized): Set<string>` (pg_trgm padding);
  - `similarity(a, b): number` (Jaccard, 0..1);
  - `interface Ranked<T> { item: T; score: number }`, and `rankByName(query, items, names, limit): Ranked<T>[]`, with scores rounded to 3 decimals.
  - `interface ExerciseMuscle { muscle_id; role }`; `interface ExerciseRow { id; user_id; name; source; category; equipment: string[]; mechanic; force; level; tracking_type; bw_factor; eccentric_heavy: boolean; straight_arm: boolean; muscles: ExerciseMuscle[]; aliases: string[] }`;
  - `loadExercises(db, userId): Promise<ExerciseRow[]>` (global plus the caller's custom rows, excluding tombstones);
  - `primaryMuscles(e)`, `secondaryMuscles(e)`.

- [ ] **Step 1: Write the failing test**

`backend/test/fuzzy.test.ts`:

```ts
import { describe, expect, it } from 'vitest';
import { normalizeName, rankByName, similarity } from '../src/lib/fuzzy';

describe('normalizeName', () => {
  it.each([
    ['Bench Press (Barbell)', 'barbell bench press'],
    ['Barbell Bench Press', 'barbell bench press'],
    ['Pull-Ups', 'pull up'],
    ['Pullups', 'pull up'],
    ['Bicep Curls (DB)', 'dumbbell bicep curl'],
    ['Triceps Pushdown', 'tricep pushdown'],
  ])('%s -> %s', (input, expected) => {
    expect(normalizeName(input)).toBe(expected);
  });
  it('strips accents and extra spaces', () => {
    expect(normalizeName('  Caf\u00e9   Cr\u00e8me  ')).toBe('cafe creme');
  });
});

describe('similarity', () => {
  it('is 1 for names that normalise equal and lower for different ones', () => {
    expect(similarity('Bench Press (Barbell)', 'Barbell Bench Press')).toBe(1);
    expect(similarity('Incline Bench Press (Dumbbell)', 'Incline Dumbbell Press')).toBeGreaterThan(0.6);
    expect(similarity('Squat', 'Bicep Curl')).toBeLessThan(0.1);
  });
});

describe('rankByName', () => {
  it('ranks by the best of each item names', () => {
    const items = [
      { id: 'a', names: ['Barbell Curl'] },
      { id: 'b', names: ['Barbell Bench Press - Medium Grip', 'Bench Press (Barbell)'] },
      { id: 'c', names: ['Leg Press'] },
    ];
    const r = rankByName('bench press barbell', items, (i) => i.names, 2);
    expect(r).toHaveLength(2);
    expect(r[0]).toEqual({ item: items[1], score: 1 });
    expect(r[1]!.score).toBeLessThan(1);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/fuzzy.test.ts`
Expected: FAIL. `../src/lib/fuzzy` cannot be resolved.

- [ ] **Step 3: Implement**

`backend/src/lib/fuzzy.ts`:

```ts
/**
 * Name normalisation + pg_trgm-style trigram similarity, used for Hevy name matching and
 * "did you mean" suggestions.
 */
export function normalizeName(input: string): string {
  let s = input.toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '');
  // Hevy puts equipment in parentheses: "Bench Press (Barbell)" → "barbell bench press".
  const qualifiers: string[] = [];
  s = s.replace(/\(([^)]*)\)/g, (_m, q: string) => {
    qualifiers.push(q);
    return ' ';
  });
  s = [...qualifiers, s].join(' ');
  s = s.replace(/[^a-z0-9]+/g, ' ').trim();
  s = s
    .replace(/\b(pull|push|chin|sit) ?ups?\b/g, '$1 up')
    .replace(/\bdb\b/g, 'dumbbell')
    .replace(/\bbb\b/g, 'barbell')
    .replace(/\bez\b/g, 'ez');
  // Crude singular: drop a trailing "s" on longer words ("curls" → "curl", "triceps" → "tricep").
  return s
    .split(/\s+/)
    .map((w) => (w.length > 3 && w.endsWith('s') && !w.endsWith('ss') ? w.slice(0, -1) : w))
    .join(' ');
}

export function trigrams(normalized: string): Set<string> {
  const out = new Set<string>();
  for (const word of normalized.split(' ').filter(Boolean)) {
    const padded = `  ${word} `;
    for (let i = 0; i + 3 <= padded.length; i++) out.add(padded.slice(i, i + 3));
  }
  return out;
}

/** Jaccard similarity of the two names' trigram sets, 0..1. Inputs are raw names. */
export function similarity(a: string, b: string): number {
  const ta = trigrams(normalizeName(a));
  const tb = trigrams(normalizeName(b));
  if (ta.size === 0 && tb.size === 0) return 1;
  let inter = 0;
  for (const t of ta) if (tb.has(t)) inter++;
  return inter / (ta.size + tb.size - inter);
}

export interface Ranked<T> {
  item: T;
  score: number;
}

/** Best `limit` items by the highest similarity of any of their names, score desc then first name asc. */
export function rankByName<T>(query: string, items: readonly T[], names: (t: T) => string[], limit: number): Ranked<T>[] {
  const q = trigrams(normalizeName(query));
  const scored = items.map((item) => {
    let best = 0;
    for (const n of names(item)) {
      const t = trigrams(normalizeName(n));
      let inter = 0;
      for (const g of q) if (t.has(g)) inter++;
      const s = q.size + t.size - inter === 0 ? 0 : inter / (q.size + t.size - inter);
      if (s > best) best = s;
    }
    return { item, score: best, first: names(item)[0] ?? '' };
  });
  scored.sort((a, b) => b.score - a.score || a.first.localeCompare(b.first));
  return scored.slice(0, limit).map(({ item, score }) => ({ item, score: Math.round(score * 1000) / 1000 }));
}
```

`backend/src/exercises/repo.ts`:

```ts
import { parseJsonColumn } from '../lib/json';

export interface ExerciseMuscle {
  muscle_id: string;
  role: 'primary' | 'secondary';
}

export interface ExerciseRow {
  id: string;
  user_id: string | null;
  name: string;
  source: string;
  category: string;
  equipment: string[];
  mechanic: string | null;
  force: string | null;
  level: string | null;
  tracking_type: string;
  bw_factor: number | null;
  eccentric_heavy: boolean;
  straight_arm: boolean;
  muscles: ExerciseMuscle[];
  aliases: string[];
}

type Raw = Record<string, unknown>;

function toRow(r: Raw): ExerciseRow {
  return {
    id: r.id as string,
    user_id: (r.user_id as string | null) ?? null,
    name: r.name as string,
    source: r.source as string,
    category: r.category as string,
    equipment: parseJsonColumn<string[]>(r.equipment) ?? [],
    mechanic: (r.mechanic as string | null) ?? null,
    force: (r.force as string | null) ?? null,
    level: (r.level as string | null) ?? null,
    tracking_type: r.tracking_type as string,
    bw_factor: (r.bw_factor as number | null) ?? null,
    eccentric_heavy: r.eccentric_heavy === 1,
    straight_arm: r.straight_arm === 1,
    muscles: parseJsonColumn<ExerciseMuscle[]>(r.muscles) ?? [],
    aliases: parseJsonColumn<string[]>(r.aliases) ?? [],
  };
}

/** Global reference exercises plus the user's own custom ones, excluding tombstones. About 1k rows. */
export async function loadExercises(db: D1Database, userId: string): Promise<ExerciseRow[]> {
  const { results } = await db
    .prepare(
      `SELECT id, user_id, name, source, category, equipment, mechanic, force, level, tracking_type, bw_factor,
              eccentric_heavy, straight_arm, muscles, aliases
       FROM exercises WHERE deleted_at IS NULL AND (user_id IS NULL OR user_id = ?)`,
    )
    .bind(userId)
    .all<Raw>();
  return results.map(toRow);
}

export function primaryMuscles(e: ExerciseRow): string[] {
  return e.muscles.filter((m) => m.role === 'primary').map((m) => m.muscle_id);
}

export function secondaryMuscles(e: ExerciseRow): string[] {
  return e.muscles.filter((m) => m.role === 'secondary').map((m) => m.muscle_id);
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/fuzzy.test.ts && pnpm -C backend typecheck`
Expected: `Tests  9 passed (9)`. tsc is clean.

- [ ] **Step 5: Commit**

```bash
git add backend/src/lib/fuzzy.ts backend/src/exercises/repo.ts backend/test/fuzzy.test.ts
git commit -m "feat(backend): name normalisation, trigram similarity, exercise repository"
```

---

### Task 16: Exercise substitutes

**Files:**
- Create: `backend/src/exercises/substitutes.ts`, `backend/src/exercises/routes.ts`
- Modify: `backend/src/app.ts` (mount `/v1/exercises`)
- Test: `backend/test/substitutes.test.ts`

**Interfaces:**
- Consumes: `loadExercises`, `primaryMuscles`, `secondaryMuscles` (Task 15); `rankByName` (Task 15); `applyChanges` (Task 8, in tests).
- Produces: `interface Substitute { exercise_id; name; score }`; `findSubstitutes(target, all, available: string[] | null, limit = 10): Substitute[]`; `exerciseRoutes` with `GET /:id/substitutes?profile=<id>` → `{ substitutes }`.
- Filter rules:
  - every target primary muscle must also be a candidate primary;
  - same category family (strength and calisthenics are interchangeable; stretch, mobility and cardio each stand alone);
  - candidate equipment ⊆ the profile's equipment (`[]` always passes).
- Score = `0.6·J(primary) + 0.25·J(secondary) + 0.1·same mechanic + 0.05·same tracking type`, sorted by score desc, then name.
- Errors:
  - unknown exercise → 404 with `details.suggestions` (the 3 closest names; spec §8);
  - unknown or other-user profile → 404.

- [ ] **Step 1: Write the failing test**

`backend/test/substitutes.test.ts`:

```ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { ExerciseRow } from '../src/exercises/repo';
import { loadExercises } from '../src/exercises/repo';
import { findSubstitutes } from '../src/exercises/substitutes';
import { uuidv7 } from '../src/lib/ids';
import { applyChanges } from '../src/sync/service';
import { api, authed, createTestUser } from './helpers';

function ex(id: string, over: Partial<ExerciseRow>): ExerciseRow {
  return {
    id, user_id: null, name: id, source: 'curated', category: 'strength', equipment: [], mechanic: 'compound',
    force: 'push', level: 'beginner', tracking_type: 'weight_reps', bw_factor: null, eccentric_heavy: false,
    straight_arm: false, muscles: [], aliases: [], ...over,
  };
}
const P = (m: string) => ({ muscle_id: m, role: 'primary' as const });
const S = (m: string) => ({ muscle_id: m, role: 'secondary' as const });

describe('findSubstitutes', () => {
  const bench = ex('bench', { equipment: ['barbell', 'bench'], muscles: [P('chest'), S('triceps'), S('front_delts')] });
  const db = ex('db-bench', { equipment: ['dumbbell', 'bench'], muscles: [P('chest'), S('triceps'), S('front_delts')] });
  const pushup = ex('pushup', { category: 'calisthenics', tracking_type: 'bodyweight_reps', muscles: [P('chest'), S('triceps')] });
  const fly = ex('fly', { mechanic: 'isolation', equipment: ['dumbbell'], muscles: [P('chest')] });
  const dips = ex('dips', { equipment: ['dip_bars'], muscles: [P('chest'), P('triceps')] });
  const curl = ex('curl', { equipment: ['dumbbell'], muscles: [P('biceps')] });
  const stretch = ex('chest-stretch', { category: 'stretch', muscles: [P('chest')] });
  const all = [bench, db, pushup, fly, dips, curl, stretch];

  it('keeps same-primary, same-family exercises and scores closer matches higher', () => {
    const r = findSubstitutes(bench, all, null);
    expect(r.map((s) => s.exercise_id)).toEqual(['db-bench', 'pushup', 'fly', 'dips']);
    expect(r[0]!.score).toBe(1);
    expect(r.every((s, i) => i === 0 || r[i - 1]!.score >= s.score)).toBe(true);
  });

  it('filters by available equipment (bodyweight always passes)', () => {
    expect(findSubstitutes(bench, all, ['dumbbell']).map((s) => s.exercise_id)).toEqual(['pushup', 'fly']);
    expect(findSubstitutes(bench, all, []).map((s) => s.exercise_id)).toEqual(['pushup']);
  });

  it('returns nothing for an exercise without primary muscles and caps at the limit', () => {
    expect(findSubstitutes(ex('x', {}), all, null)).toEqual([]);
    expect(findSubstitutes(bench, all, null, 2)).toHaveLength(2);
  });
});

describe('GET /v1/exercises/:id/substitutes', () => {
  it('uses the seeded library and the profile equipment', async () => {
    const u = await createTestUser();
    const profile = uuidv7();
    await applyChanges(env.DB, u.userId, [
      { table: 'equipment_profiles', row: { id: profile, name: 'Home', equipment: ['dumbbell', 'bench'], default_weekdays: [], updated_at: new Date().toISOString() } },
    ]);
    const res = await authed(api, u.accessToken)(`/v1/exercises/barbell-bench-press-medium-grip/substitutes?profile=${profile}`);
    expect(res.status).toBe(200);
    const { substitutes } = await res.json<{ substitutes: { exercise_id: string; name: string; score: number }[] }>();
    expect(substitutes.length).toBeGreaterThan(0);
    expect(substitutes.length).toBeLessThanOrEqual(10);
    expect(substitutes.map((s) => s.exercise_id)).toContain('dumbbell-bench-press');
    const all = new Map((await loadExercises(env.DB, u.userId)).map((e) => [e.id, e]));
    for (const s of substitutes) {
      const e = all.get(s.exercise_id)!;
      expect(e.equipment.every((q) => ['dumbbell', 'bench'].includes(q))).toBe(true);
      expect(e.muscles.some((m) => m.muscle_id === 'chest' && m.role === 'primary')).toBe(true);
    }
  });

  it('includes custom exercises of the caller only', async () => {
    const a = await createTestUser();
    const b = await createTestUser();
    const mk = (name: string) => ({
      table: 'exercises',
      row: {
        id: uuidv7(), name, source: 'custom', category: 'calisthenics', equipment: [], instructions: [], mechanic: 'compound',
        tracking_type: 'bodyweight_reps', media: [], aliases: [],
        // Same muscles as the seeded push-up, so it scores 1.0 and sorts first by name.
        muscles: [
          { muscle_id: 'chest', role: 'primary' },
          { muscle_id: 'front_delts', role: 'secondary' },
          { muscle_id: 'triceps', role: 'secondary' },
          { muscle_id: 'serratus', role: 'secondary' },
          { muscle_id: 'abs', role: 'secondary' },
        ],
        updated_at: new Date().toISOString(),
      },
    });
    const mine = mk('AAA My Push-Up');
    const theirs = mk('AAA Their Push-Up');
    await applyChanges(env.DB, a.userId, [mine]);
    await applyChanges(env.DB, b.userId, [theirs]);
    const res = await authed(api, a.accessToken)('/v1/exercises/pushups/substitutes');
    const ids = (await res.json<{ substitutes: { exercise_id: string }[] }>()).substitutes.map((s) => s.exercise_id);
    expect(ids).toContain(mine.row.id);
    expect(ids).not.toContain(theirs.row.id);
  });

  it('404s with suggestions for an unknown exercise and for an unknown profile', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const res = await call('/v1/exercises/barbell-bench-pres/substitutes');
    expect(res.status).toBe(404);
    const body = await res.json<{ error: { code: string; details: { suggestions: { exercise_id: string }[] } } }>();
    expect(body.error.code).toBe('not_found');
    expect(body.error.details.suggestions).toHaveLength(3);
    expect(body.error.details.suggestions.map((s) => s.exercise_id)).toContain('barbell-bench-press-medium-grip');
    expect((await call(`/v1/exercises/pullups/substitutes?profile=${uuidv7()}`)).status).toBe(404);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/substitutes.test.ts`
Expected: FAIL. `../src/exercises/substitutes` cannot be resolved.

- [ ] **Step 3: Implement**

`backend/src/exercises/substitutes.ts`:

```ts
import { primaryMuscles, secondaryMuscles, type ExerciseRow } from './repo';

export interface Substitute {
  exercise_id: string;
  name: string;
  score: number;
}

const RESISTANCE = new Set(['strength', 'calisthenics']);

function family(category: string): string {
  return RESISTANCE.has(category) ? 'resistance' : category;
}

function jaccard(a: string[], b: string[]): number {
  if (a.length === 0 && b.length === 0) return 1;
  const sb = new Set(b);
  const inter = a.filter((x) => sb.has(x)).length;
  return inter / (new Set([...a, ...b]).size);
}

/**
 * Substitutes for `target`: every target primary muscle must be a candidate primary muscle, the category family must
 * match (strength and calisthenics are interchangeable) and, when `available` is given, every piece of the candidate's
 * equipment must be in it. Score = 0.6·J(primary) + 0.25·J(secondary) + 0.1·same mechanic + 0.05·same tracking type.
 */
export function findSubstitutes(
  target: ExerciseRow,
  all: readonly ExerciseRow[],
  available: readonly string[] | null,
  limit = 10,
): Substitute[] {
  const tp = primaryMuscles(target);
  if (tp.length === 0) return [];
  const ts = secondaryMuscles(target);
  const have = available ? new Set(available) : null;
  const out: Substitute[] = [];
  for (const c of all) {
    if (c.id === target.id || family(c.category) !== family(target.category)) continue;
    const cp = primaryMuscles(c);
    if (!tp.every((m) => cp.includes(m))) continue;
    if (have && !c.equipment.every((q) => have.has(q))) continue;
    const score =
      0.6 * jaccard(tp, cp) +
      0.25 * jaccard(ts, secondaryMuscles(c)) +
      (c.mechanic !== null && c.mechanic === target.mechanic ? 0.1 : 0) +
      (c.tracking_type === target.tracking_type ? 0.05 : 0);
    out.push({ exercise_id: c.id, name: c.name, score: Math.round(score * 1000) / 1000 });
  }
  out.sort((a, b) => b.score - a.score || a.name.localeCompare(b.name));
  return out.slice(0, limit);
}
```

`backend/src/exercises/routes.ts`:

```ts
import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { rankByName } from '../lib/fuzzy';
import { parseJsonColumn } from '../lib/json';
import { notFoundError } from '../lib/errors';
import { loadExercises } from './repo';
import { findSubstitutes } from './substitutes';

export const exerciseRoutes = new Hono<AppEnv>();
exerciseRoutes.use('*', requireUser);

/** GET /v1/exercises/:id/substitutes?profile=<equipment profile id> */
exerciseRoutes.get('/:id/substitutes', async (c) => {
  const userId = c.var.userId;
  const id = c.req.param('id');
  const all = await loadExercises(c.env.DB, userId);
  const target = all.find((e) => e.id === id);
  if (!target) {
    const suggestions = rankByName(id.replace(/[-_]+/g, ' '), all, (e) => [e.name, ...e.aliases], 3).map((r) => ({
      exercise_id: r.item.id,
      name: r.item.name,
      score: r.score,
    }));
    throw notFoundError(`Exercise '${id}' not found`, { suggestions });
  }
  let available: string[] | null = null;
  const profileId = c.req.query('profile');
  if (profileId) {
    const p = await c.env.DB.prepare(
      `SELECT equipment FROM equipment_profiles WHERE id = ? AND user_id = ? AND deleted_at IS NULL`,
    )
      .bind(profileId, userId)
      .first<{ equipment: string }>();
    if (!p) throw notFoundError(`Equipment profile '${profileId}' not found`);
    available = parseJsonColumn<string[]>(p.equipment) ?? [];
  }
  return c.json({ substitutes: findSubstitutes(target, all, available) });
});
```

Replace `backend/src/app.ts` with:

```ts
import { Hono } from 'hono';
import { authRoutes } from './auth/routes';
import type { AppEnv } from './env';
import { exerciseRoutes } from './exercises/routes';
import { errorHandler, notFound } from './lib/errors';
import { referenceRoutes } from './reference/routes';
import { syncRoutes } from './sync/routes';

export function buildApp(): Hono<AppEnv> {
  const app = new Hono<AppEnv>();
  app.onError(errorHandler);
  app.notFound(notFound);
  app.get('/v1/health', (c) => c.json({ ok: true }));
  app.route('/v1/auth', authRoutes);
  app.route('/v1/sync', syncRoutes);
  app.route('/v1/reference', referenceRoutes);
  app.route('/v1/exercises', exerciseRoutes);
  return app;
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/substitutes.test.ts`
Expected: `Tests  6 passed (6)`.

- [ ] **Step 5: Commit**

```bash
git add backend/src/exercises backend/src/app.ts backend/test/substitutes.test.ts
git commit -m "feat(backend): GET /v1/exercises/:id/substitutes"
```

---

### Task 17: Hevy CSV parser

**Files:**
- Create: `backend/src/import/hevy/parse.ts`
- Create: `backend/test/raw.d.ts`, `backend/test/fixtures/hevy-kg.csv`, `backend/test/fixtures/hevy-lbs.csv`
- Test: `backend/test/hevy-parse.test.ts`

**Interfaces:**
- Consumes: `localToUtcIso`, `toIso` (Task 2); `badRequest` (Task 1).
- Produces: `type HevySetType = 'warmup'|'normal'|'drop'|'failure'`; `interface HevySet { index; type; weight_kg; reps; distance_m; duration_s; rpe }`; `interface HevyExercise { hevy_name; superset_id; notes; sets }`; `interface HevyWorkout { title; start_time /* UTC ISO */; end_time; description; exercises }`; `parseCsv(text): string[][]`; `parseHevyDate(raw, timeZone): string | null`; `mapSetType(raw): HevySetType`; `parseHevyCsv(text, timeZone): HevyWorkout[]`.
- **Hevy export format** (researched; the export is `workout_data.csv`, one row per set):
  - **Columns:** `title, start_time, end_time, description, exercise_title, superset_id, exercise_notes, set_index, set_type, weight_kg | weight_lbs, reps, distance_km | distance_miles, duration_seconds, rpe`. The export uses the kg or lbs and km or miles variant depending on the account; the parser accepts either.
  - **Times:** local wall-clock, e.g. `"28 Mar 2025, 17:29"`. Some exports use ISO. The comma sits inside quotes.
  - **Set types:** `set_type` is `normal`, `warmup`, `dropset` or `failure` (some exports write the digits 1–4).
  - **Supersets:** `superset_id` is a per-workout number, and blank when the exercise is not in a superset.
  - **Values:** `rpe` is blank or a number such as `8.5`. `duration_seconds` is 0 on non-timed sets and is treated as missing.
- The spec asks to verify the columns against the user's real export. The parser fails with a clear 400 that lists any missing column. Task 20's README tells the user to run a preview against their own export.

- [ ] **Step 1: Add the fixtures and the ?raw typing**

`backend/test/raw.d.ts`:

```ts
// Vite's ?raw imports (used for CSV fixtures). Kept in a script file so the wildcard declaration is global.
declare module '*?raw' {
  const content: string;
  export default content;
}
```

`backend/test/fixtures/hevy-kg.csv` (four workouts, 29 sets. It includes warm-up, drop and failure sets; RPE with and without decimals, and missing RPE; two supersets; a weighted dip; a plank hold; a run; notes with commas and escaped quotes; a multi-line description; and one exercise name no library entry matches):

`backend/test/fixtures/hevy-kg.csv`:

```csv
"title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_kg","reps","distance_km","duration_seconds","rpe"
"Push Day","10 Mar 2025, 07:02","10 Mar 2025, 08:10","Felt strong, slept 8h","Bench Press (Barbell)",,"Paused first rep, elbows ""tucked""",0,"warmup",60,10,,,
"Push Day","10 Mar 2025, 07:02","10 Mar 2025, 08:10","Felt strong, slept 8h","Bench Press (Barbell)",,"Paused first rep, elbows ""tucked""",1,"normal",100,6,,,8
"Push Day","10 Mar 2025, 07:02","10 Mar 2025, 08:10","Felt strong, slept 8h","Bench Press (Barbell)",,"Paused first rep, elbows ""tucked""",2,"normal",100,6,,,8.5
"Push Day","10 Mar 2025, 07:02","10 Mar 2025, 08:10","Felt strong, slept 8h","Bench Press (Barbell)",,"Paused first rep, elbows ""tucked""",3,"failure",100,5,,,10
"Push Day","10 Mar 2025, 07:02","10 Mar 2025, 08:10","Felt strong, slept 8h","Incline Bench Press (Dumbbell)",0,"",0,"normal",32.5,10,,,8
"Push Day","10 Mar 2025, 07:02","10 Mar 2025, 08:10","Felt strong, slept 8h","Incline Bench Press (Dumbbell)",0,"",1,"normal",32.5,9,,,9
"Push Day","10 Mar 2025, 07:02","10 Mar 2025, 08:10","Felt strong, slept 8h","Lateral Raise (Dumbbell)",0,"",0,"normal",12,15,,,9
"Push Day","10 Mar 2025, 07:02","10 Mar 2025, 08:10","Felt strong, slept 8h","Lateral Raise (Dumbbell)",0,"",1,"dropset",8,10,,,10
"Push Day","10 Mar 2025, 07:02","10 Mar 2025, 08:10","Felt strong, slept 8h","Triceps Dip (Weighted)",,"",0,"normal",10,8,,,8
"Push Day","10 Mar 2025, 07:02","10 Mar 2025, 08:10","Felt strong, slept 8h","Plank",,"",0,"normal",,,,60,
"Pull Day","12 Mar 2025, 18:30","12 Mar 2025, 19:35","","Pull Up",,"",0,"normal",,10,,,8
"Pull Day","12 Mar 2025, 18:30","12 Mar 2025, 19:35","","Pull Up",,"",1,"normal",,8,,,9
"Pull Day","12 Mar 2025, 18:30","12 Mar 2025, 19:35","","Pull Up (Weighted)",,"",0,"normal",10,5,,,8
"Pull Day","12 Mar 2025, 18:30","12 Mar 2025, 19:35","","Lat Pulldown (Cable)",1,"",0,"normal",60,10,,,7
"Pull Day","12 Mar 2025, 18:30","12 Mar 2025, 19:35","","Lat Pulldown (Cable)",1,"",1,"normal",60,10,,,8
"Pull Day","12 Mar 2025, 18:30","12 Mar 2025, 19:35","","Face Pull",1,"",0,"normal",20,15,,,
"Pull Day","12 Mar 2025, 18:30","12 Mar 2025, 19:35","","Face Pull",1,"",1,"normal",20,15,,,
"Pull Day","12 Mar 2025, 18:30","12 Mar 2025, 19:35","","Seated Cable Row - V Grip (Cable)",,"",0,"normal",55,12,,,8
"Pull Day","12 Mar 2025, 18:30","12 Mar 2025, 19:35","","Bicep Curl (Dumbbell)",,"",0,"normal",14,10,,,9
"Leg Day","15 Mar 2025, 06:45","15 Mar 2025, 07:50","Knee felt ok.
Next time +2.5kg","Squat (Barbell)",,"",0,"warmup",60,8,,,
"Leg Day","15 Mar 2025, 06:45","15 Mar 2025, 07:50","Knee felt ok.
Next time +2.5kg","Squat (Barbell)",,"",1,"normal",120,5,,,7
"Leg Day","15 Mar 2025, 06:45","15 Mar 2025, 07:50","Knee felt ok.
Next time +2.5kg","Squat (Barbell)",,"",2,"normal",120,5,,,8
"Leg Day","15 Mar 2025, 06:45","15 Mar 2025, 07:50","Knee felt ok.
Next time +2.5kg","Squat (Barbell)",,"",3,"normal",120,5,,,
"Leg Day","15 Mar 2025, 06:45","15 Mar 2025, 07:50","Knee felt ok.
Next time +2.5kg","Romanian Deadlift (Barbell)",,"",0,"normal",100,8,,,8
"Leg Day","15 Mar 2025, 06:45","15 Mar 2025, 07:50","Knee felt ok.
Next time +2.5kg","Romanian Deadlift (Barbell)",,"",1,"normal",100,8,,,8
"Leg Day","15 Mar 2025, 06:45","15 Mar 2025, 07:50","Knee felt ok.
Next time +2.5kg","Leg Press (Machine)",,"",0,"normal",200,12,,,9
"Leg Day","15 Mar 2025, 06:45","15 Mar 2025, 07:50","Knee felt ok.
Next time +2.5kg","Standing Calf Raise (Machine)",,"",0,"normal",80,15,,,
"Leg Day","15 Mar 2025, 06:45","15 Mar 2025, 07:50","Knee felt ok.
Next time +2.5kg","Cable Woodchopper Deluxe",,"",0,"normal",25,12,,,
"Morning Run","16 Mar 2025, 06:00","16 Mar 2025, 06:31","","Running",,"",0,"normal",,,5.2,1860,
```

`backend/test/fixtures/hevy-lbs.csv` (an imperial-unit export):

`backend/test/fixtures/hevy-lbs.csv`:

```csv
"title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_lbs","reps","distance_miles","duration_seconds","rpe"
"Upper (lbs)","2 Apr 2025, 17:29","2 Apr 2025, 18:40","","Bench Press (Barbell)",,"",0,"normal",225,5,,0,8
"Upper (lbs)","2 Apr 2025, 17:29","2 Apr 2025, 18:40","","Running",,"",0,"normal",,,3.1,1800,
```

- [ ] **Step 2: Write the failing test**

`backend/test/hevy-parse.test.ts`:

```ts
import { describe, expect, it } from 'vitest';
import { mapSetType, parseCsv, parseHevyCsv, parseHevyDate } from '../src/import/hevy/parse';
import kgCsv from './fixtures/hevy-kg.csv?raw';
import lbsCsv from './fixtures/hevy-lbs.csv?raw';

const TZ = 'Australia/Sydney';

describe('parseCsv', () => {
  it('handles quotes, escaped quotes, embedded commas and newlines, CRLF and a BOM', () => {
    const text = '﻿"a","b"\r\n"x, y","say ""hi"""\r\n"multi\nline",\r\n\r\n';
    expect(parseCsv(text)).toEqual([
      ['a', 'b'],
      ['x, y', 'say "hi"'],
      ['multi\nline', ''],
    ]);
  });
  it('rejects an unterminated quote', () => {
    expect(() => parseCsv('"a,b\n')).toThrow(/unterminated/);
  });
});

describe('parseHevyDate', () => {
  it('reads Hevy local times in the user zone, across daylight saving', () => {
    expect(parseHevyDate('10 Mar 2025, 07:02', TZ)).toBe('2025-03-09T20:02:00.000Z'); // AEDT, UTC+11
    expect(parseHevyDate('15 Jul 2025, 09:52', TZ)).toBe('2025-07-14T23:52:00.000Z'); // AEST, UTC+10
    expect(parseHevyDate('2025-07-15 09:52', TZ)).toBe('2025-07-14T23:52:00.000Z');
    expect(parseHevyDate('2025-07-15T09:52:00Z', TZ)).toBe('2025-07-15T09:52:00.000Z');
    expect(parseHevyDate('yesterday', TZ)).toBeNull();
    expect(parseHevyDate('', TZ)).toBeNull();
  });
});

describe('mapSetType', () => {
  it.each([
    ['warmup', 'warmup'], ['normal', 'normal'], ['dropset', 'drop'], ['failure', 'failure'], ['3', 'drop'], ['cooldown', 'normal'],
  ])('%s -> %s', (raw, expected) => expect(mapSetType(raw)).toBe(expected));
});

describe('parseHevyCsv (kg export)', () => {
  const workouts = parseHevyCsv(kgCsv, TZ);

  it('groups rows into workouts and exercises', () => {
    expect(workouts.map((w) => w.title)).toEqual(['Push Day', 'Pull Day', 'Leg Day', 'Morning Run']);
    expect(workouts[0]!.exercises.map((e) => [e.hevy_name, e.sets.length])).toEqual([
      ['Bench Press (Barbell)', 4],
      ['Incline Bench Press (Dumbbell)', 2],
      ['Lateral Raise (Dumbbell)', 2],
      ['Triceps Dip (Weighted)', 1],
      ['Plank', 1],
    ]);
    expect(workouts.reduce((n, w) => n + w.exercises.reduce((m, e) => m + e.sets.length, 0), 0)).toBe(29);
  });

  it('keeps times, notes, descriptions and supersets', () => {
    const push = workouts[0]!;
    expect(push.start_time).toBe('2025-03-09T20:02:00.000Z');
    expect(push.end_time).toBe('2025-03-09T21:10:00.000Z');
    expect(push.description).toBe('Felt strong, slept 8h');
    expect(push.exercises[0]!.notes).toBe('Paused first rep, elbows "tucked"');
    expect(push.exercises[1]!.superset_id).toBe('0');
    expect(push.exercises[2]!.superset_id).toBe('0');
    expect(push.exercises[0]!.superset_id).toBeNull();
    expect(workouts[2]!.description).toBe('Knee felt ok.\nNext time +2.5kg');
  });

  it('parses set values', () => {
    const bench = workouts[0]!.exercises[0]!.sets;
    expect(bench.map((s) => s.type)).toEqual(['warmup', 'normal', 'normal', 'failure']);
    expect(bench[2]).toEqual({ index: 2, type: 'normal', weight_kg: 100, reps: 6, distance_m: null, duration_s: null, rpe: 8.5 });
    expect(bench[0]!.rpe).toBeNull();
    expect(workouts[0]!.exercises[2]!.sets[1]!.type).toBe('drop');
    expect(workouts[0]!.exercises[4]!.sets[0]).toMatchObject({ weight_kg: null, reps: null, duration_s: 60 });
    expect(workouts[3]!.exercises[0]!.sets[0]).toMatchObject({ distance_m: 5200, duration_s: 1860 });
  });
});

describe('parseHevyCsv (repeated exercise)', () => {
  it('starts a new exercise block when the same exercise comes back later in the workout', () => {
    const head = kgCsv.split('\n')[0]!;
    const row = (name: string, i: number) => `"W","1 Jun 2025, 07:00","1 Jun 2025, 08:00","","${name}",,"",${i},"normal",20,10,,,8`;
    const text = [head, row('Face Pull', 0), row('Face Pull', 1), row('Plank', 0), row('Face Pull', 0)].join('\n');
    const [w] = parseHevyCsv(text, TZ);
    expect(w!.exercises.map((e) => [e.hevy_name, e.sets.length])).toEqual([
      ['Face Pull', 2],
      ['Plank', 1],
      ['Face Pull', 1],
    ]);
  });
});

describe('parseHevyCsv (lbs export)', () => {
  it('converts pounds and miles to metric', () => {
    const [w] = parseHevyCsv(lbsCsv, TZ);
    expect(w!.start_time).toBe('2025-04-02T06:29:00.000Z');
    expect(w!.exercises[0]!.sets[0]).toMatchObject({ weight_kg: 102.06, reps: 5, duration_s: null, rpe: 8 });
    expect(w!.exercises[1]!.sets[0]).toMatchObject({ distance_m: 4989, duration_s: 1800 });
  });
});

describe('parseHevyCsv errors', () => {
  it('reports missing columns', () => {
    expect(() => parseHevyCsv('"title","reps"\n"A",5\n', TZ)).toThrowError(expect.objectContaining({ status: 400, details: { missing_columns: ['start_time', 'end_time', 'exercise_title', 'set_index', 'set_type'] } }));
  });
  it('reports the line of a bad value', () => {
    const bad = kgCsv.replace('"warmup",60,10', '"warmup",sixty,10');
    expect(() => parseHevyCsv(bad, TZ)).toThrow(/Row 2: weight_kg "sixty"/);
  });
  it('treats an empty file as a bad request', () => {
    expect(() => parseHevyCsv('', TZ)).toThrow(/empty/);
  });
});
```

- [ ] **Step 3: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/hevy-parse.test.ts`
Expected: FAIL. `../src/import/hevy/parse` cannot be resolved.

- [ ] **Step 4: Implement**

`backend/src/import/hevy/parse.ts`:

```ts
import { badRequest } from '../../lib/errors';
import { localToUtcIso, toIso } from '../../lib/time';

export type HevySetType = 'warmup' | 'normal' | 'drop' | 'failure';

export interface HevySet {
  index: number;
  type: HevySetType;
  weight_kg: number | null;
  reps: number | null;
  distance_m: number | null;
  duration_s: number | null;
  rpe: number | null;
}

export interface HevyExercise {
  hevy_name: string;
  superset_id: string | null;
  notes: string | null;
  sets: HevySet[];
}

export interface HevyWorkout {
  title: string;
  /** UTC ISO. Hevy writes local wall-clock time; it is converted with the user's time zone. */
  start_time: string;
  end_time: string | null;
  description: string | null;
  exercises: HevyExercise[];
}

const LB_TO_KG = 0.45359237;
const MILE_TO_M = 1609.344;
const MONTHS: Record<string, number> = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 };
const REQUIRED = ['title', 'start_time', 'end_time', 'exercise_title', 'set_index', 'set_type', 'reps'] as const;

/** RFC 4180 CSV: quoted fields may hold commas, newlines and "" escapes. Strips a UTF-8 BOM. */
export function parseCsv(text: string): string[][] {
  const s = text.charCodeAt(0) === 0xfeff ? text.slice(1) : text;
  const rows: string[][] = [];
  let row: string[] = [];
  let field = '';
  let quoted = false;
  for (let i = 0; i < s.length; i++) {
    const ch = s[i]!;
    if (quoted) {
      if (ch === '"') {
        if (s[i + 1] === '"') {
          field += '"';
          i++;
        } else quoted = false;
      } else field += ch;
    } else if (ch === '"') quoted = true;
    else if (ch === ',') {
      row.push(field);
      field = '';
    } else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && s[i + 1] === '\n') i++;
      row.push(field);
      rows.push(row);
      row = [];
      field = '';
    } else field += ch;
  }
  if (quoted) throw badRequest('CSV has an unterminated quoted field');
  if (field !== '' || row.length > 0) {
    row.push(field);
    rows.push(row);
  }
  return rows.filter((r) => r.some((f) => f.trim() !== ''));
}

/** "28 Mar 2025, 17:29" (local) or ISO-8601 (with or without offset). Returns UTC ISO or null. */
export function parseHevyDate(raw: string, timeZone: string): string | null {
  const v = raw.trim();
  if (v === '') return null;
  const m = /^(\d{1,2}) ([A-Za-z]{3})[a-z]* (\d{4}),? (\d{1,2}):(\d{2})(?::(\d{2}))?$/.exec(v);
  if (m) {
    const month = MONTHS[m[2]!.toLowerCase()];
    if (!month) return null;
    const pad = (x: string | number) => String(x).padStart(2, '0');
    return localToUtcIso(`${m[3]}-${pad(month)}-${pad(m[1]!)}T${pad(m[4]!)}:${m[5]}${m[6] ? `:${m[6]}` : ''}`, timeZone);
  }
  if (/(Z|[+-]\d{2}:?\d{2})$/.test(v)) return toIso(v);
  const local = /^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}(?::\d{2})?)$/.exec(v);
  return local ? localToUtcIso(`${local[1]}T${local[2]}`, timeZone) : null;
}

export function mapSetType(raw: string): HevySetType {
  switch (raw.trim().toLowerCase()) {
    case 'warmup':
    case '2':
      return 'warmup';
    case 'dropset':
    case 'drop':
    case '3':
      return 'drop';
    case 'failure':
    case '4':
      return 'failure';
    default:
      return 'normal';
  }
}

/**
 * Parses Hevy's workout_data.csv into workouts. Weight comes from weight_kg or weight_lbs, distance from
 * distance_km or distance_miles, whichever the export has. Throws 400 with the line number on bad data.
 */
export function parseHevyCsv(text: string, timeZone: string): HevyWorkout[] {
  const rows = parseCsv(text);
  if (rows.length === 0) throw badRequest('CSV is empty');
  const header = rows[0]!.map((h) => h.trim().toLowerCase());
  const missing = REQUIRED.filter((c) => !header.includes(c));
  if (missing.length > 0) throw badRequest('CSV is missing Hevy columns', { missing_columns: missing });
  const col = (name: string) => header.indexOf(name);
  const idx = {
    title: col('title'), start: col('start_time'), end: col('end_time'), description: col('description'),
    exercise: col('exercise_title'), superset: col('superset_id'), notes: col('exercise_notes'), setIndex: col('set_index'),
    setType: col('set_type'), kg: col('weight_kg'), lbs: col('weight_lbs'), reps: col('reps'), km: col('distance_km'),
    miles: col('distance_miles'), duration: col('duration_seconds'), rpe: col('rpe'),
  };

  const workouts = new Map<string, HevyWorkout>();
  for (let r = 1; r < rows.length; r++) {
    const row = rows[r]!;
    const line = r + 1;
    const get = (i: number) => (i >= 0 ? (row[i] ?? '').trim() : '');
    const num = (i: number, what: string): number | null => {
      const v = get(i);
      if (v === '') return null;
      const n = Number(v);
      if (!Number.isFinite(n)) throw badRequest(`Row ${line}: ${what} "${v}" is not a number`);
      return n;
    };

    const title = get(idx.title);
    const startRaw = get(idx.start);
    const start = parseHevyDate(startRaw, timeZone);
    if (!start) throw badRequest(`Row ${line}: start_time "${startRaw}" is not a date`);
    const name = get(idx.exercise);
    if (!name) throw badRequest(`Row ${line}: exercise_title is empty`);

    const key = `${title}\u0000${startRaw}`;
    let w = workouts.get(key);
    if (!w) {
      w = {
        title: title || 'Workout',
        start_time: start,
        end_time: parseHevyDate(get(idx.end), timeZone),
        description: get(idx.description) || null,
        exercises: [],
      };
      workouts.set(key, w);
    }

    const kg = num(idx.kg, 'weight_kg');
    const lbs = num(idx.lbs, 'weight_lbs');
    const km = num(idx.km, 'distance_km');
    const miles = num(idx.miles, 'distance_miles');
    const duration = num(idx.duration, 'duration_seconds');
    const reps = num(idx.reps, 'reps');
    const weight = kg ?? (lbs === null ? null : Math.round(lbs * LB_TO_KG * 100) / 100);
    const set: HevySet = {
      index: num(idx.setIndex, 'set_index') ?? 0,
      type: mapSetType(get(idx.setType)),
      weight_kg: weight !== null && weight > 0 ? weight : null,
      reps: reps !== null && reps > 0 ? Math.round(reps) : null,
      distance_m: km !== null && km > 0 ? Math.round(km * 1000 * 10) / 10 : miles !== null && miles > 0 ? Math.round(miles * MILE_TO_M * 10) / 10 : null,
      duration_s: duration !== null && duration > 0 ? duration : null,
      rpe: num(idx.rpe, 'rpe'),
    };

    const superset = get(idx.superset) || null;
    const last = w.exercises.at(-1);
    const lastSet = last?.sets.at(-1);
    if (last && last.hevy_name === name && last.superset_id === superset && lastSet && set.index > lastSet.index) {
      last.sets.push(set);
    } else {
      w.exercises.push({ hevy_name: name, superset_id: superset, notes: get(idx.notes) || null, sets: [set] });
    }
  }
  return [...workouts.values()];
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/hevy-parse.test.ts && pnpm -C backend typecheck`
Expected: `Tests  17 passed (17)`. tsc is clean.

- [ ] **Step 6: Commit**

```bash
git add backend/src/import/hevy/parse.ts backend/test/raw.d.ts backend/test/fixtures backend/test/hevy-parse.test.ts
git commit -m "feat(backend): parse Hevy workout CSV exports (kg/lbs, DST-aware local times)"
```

---

### Task 18: Hevy exercise matching and payload compression

**Files:**
- Create: `backend/src/import/hevy/match.ts`, `backend/src/lib/compress.ts`
- Test: `backend/test/hevy-match.test.ts`

**Interfaces:**
- Consumes: `normalizeName`, `rankByName` (Task 15); `ExerciseRow` (Task 15).
- Produces: `AUTO_ACCEPT = 0.9`; `QUALIFIED_BASE_SCORE = 0.95`; `type MatchMethod = 'exact'|'alias'|'map'|'fuzzy'`; `interface Suggestion { exercise_id; name; score }`; `interface MatchResult { hevy_name; exercise_id: string | null; method: MatchMethod | null; score; suggestions }`; `matchHevyNames(names, exercises, userMap: ReadonlyMap<hevyName, exerciseId>): MatchResult[]`; `gzipBase64(text)`, `gunzipBase64(b64)`.
- Order (spec §10 step 3):
  1. exact normalised name, or alias;
  2. `hevy_exercise_map` (ignored when the mapped exercise is gone);
  3. fuzzy: first the base name without `(Equipment)` when the exercise has that equipment (score 0.95), then trigram similarity.
- A fuzzy result below 0.9 stays unmatched and carries the top 3 suggestions.

- [ ] **Step 1: Write the failing test**

`backend/test/hevy-match.test.ts`:

```ts
import { describe, expect, it } from 'vitest';
import type { ExerciseRow } from '../src/exercises/repo';
import { AUTO_ACCEPT, matchHevyNames } from '../src/import/hevy/match';
import { gunzipBase64, gzipBase64 } from '../src/lib/compress';

function ex(id: string, name: string, aliases: string[] = [], equipment: string[] = []): ExerciseRow {
  return {
    id, user_id: null, name, source: 'curated', category: 'strength', equipment, mechanic: null, force: null,
    level: null, tracking_type: 'weight_reps', bw_factor: null, eccentric_heavy: false, straight_arm: false,
    muscles: [{ muscle_id: 'chest', role: 'primary' }], aliases,
  };
}

const LIB = [
  ex('barbell-bench-press-medium-grip', 'Barbell Bench Press - Medium Grip', ['Bench Press (Barbell)']),
  ex('pullups', 'Pullups', ['Pull Up']),
  ex('leg-extensions', 'Leg Extensions', [], ['machine']),
  ex('face-pull', 'Face Pull', [], ['cable']),
  ex('dumbbell-shrug', 'Dumbbell Shrug', [], ['dumbbell']),
  ex('custom-1', 'My Landmine Twist'),
];

describe('matchHevyNames', () => {
  it('matches exact names and aliases after normalisation', () => {
    const [a, b, c, d] = matchHevyNames(['Face Pull', 'Bench Press (Barbell)', 'Pull-Ups', 'Leg Extension (Machine)'], LIB, new Map());
    expect(a).toMatchObject({ exercise_id: 'face-pull', method: 'exact' });
    expect(b).toMatchObject({ exercise_id: 'barbell-bench-press-medium-grip', method: 'alias' });
    expect(c).toMatchObject({ exercise_id: 'pullups', method: 'exact' });
    expect(d).toMatchObject({ exercise_id: 'leg-extensions', method: 'fuzzy', score: 0.95 });
    expect(d!.score).toBeGreaterThanOrEqual(AUTO_ACCEPT);
  });

  it('does not use the base name when the equipment qualifier disagrees', () => {
    const [r] = matchHevyNames(['Face Pull (Barbell)'], LIB, new Map());
    expect(r!.exercise_id).toBeNull();
    expect(r!.suggestions[0]!.exercise_id).toBe('face-pull');
  });

  it('does not auto-accept a typo below the threshold', () => {
    const [r] = matchHevyNames(['Dumbell Shrug'], LIB, new Map());
    expect(r!.exercise_id).toBeNull();
    expect(r!.suggestions[0]).toMatchObject({ exercise_id: 'dumbbell-shrug' });
  });

  it('uses the saved map after exact/alias, and ignores entries pointing at missing exercises', () => {
    const map = new Map([
      ['Landmine Twist', 'custom-1'],
      ['Old Thing', 'deleted-exercise'],
      ['Face Pull', 'custom-1'],
    ]);
    const [a, b, c] = matchHevyNames(['Landmine Twist', 'Old Thing', 'Face Pull'], LIB, map);
    expect(a).toMatchObject({ exercise_id: 'custom-1', method: 'map' });
    expect(b!.exercise_id).toBeNull();
    expect(c).toMatchObject({ exercise_id: 'face-pull', method: 'exact' });
  });

  it('leaves low-confidence names unmatched with up to 3 suggestions', () => {
    const [r] = matchHevyNames(['Incline Bench Press (Smith Machine)'], LIB, new Map());
    expect(r!.exercise_id).toBeNull();
    expect(r!.method).toBeNull();
    expect(r!.suggestions).toHaveLength(3);
    expect(r!.suggestions[0]!.exercise_id).toBe('barbell-bench-press-medium-grip');
    expect(r!.score).toBeLessThan(AUTO_ACCEPT);
  });
});

describe('gzipBase64', () => {
  it('round-trips and shrinks repetitive JSON', async () => {
    const text = JSON.stringify(Array.from({ length: 5000 }, (_, i) => ({ i, name: 'Bench Press (Barbell)', reps: 8 })));
    const packed = await gzipBase64(text);
    expect(packed.length).toBeLessThan(text.length / 5);
    expect(await gunzipBase64(packed)).toBe(text);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/hevy-match.test.ts`
Expected: FAIL. `../src/import/hevy/match` cannot be resolved.

- [ ] **Step 3: Implement**

`backend/src/import/hevy/match.ts`:

```ts
import type { ExerciseRow } from '../../exercises/repo';
import { normalizeName, rankByName } from '../../lib/fuzzy';

/** Fuzzy matches at or above this trigram similarity are accepted without asking the user. */
export const AUTO_ACCEPT = 0.9;

/** Score given to a match on the base name when the Hevy equipment qualifier agrees with the exercise. */
export const QUALIFIED_BASE_SCORE = 0.95;

export type MatchMethod = 'exact' | 'alias' | 'map' | 'fuzzy';

/** Hevy's "(Equipment)" suffixes → our equipment vocabulary. */
const QUALIFIER_EQUIPMENT: Record<string, string> = {
  barbell: 'barbell',
  dumbbell: 'dumbbell',
  machine: 'machine',
  'smith machine': 'machine',
  cable: 'cable',
  kettlebell: 'kettlebell',
  band: 'bands',
  'ez bar': 'ez_bar',
};

function splitQualifier(name: string): { base: string; equipment: string | undefined } | null {
  const m = /^(.*\S)\s*\(([^)]+)\)\s*$/.exec(name);
  return m ? { base: m[1]!, equipment: QUALIFIER_EQUIPMENT[m[2]!.trim().toLowerCase()] } : null;
}

export interface Suggestion {
  exercise_id: string;
  name: string;
  score: number;
}

export interface MatchResult {
  hevy_name: string;
  exercise_id: string | null;
  method: MatchMethod | null;
  score: number;
  suggestions: Suggestion[];
}

/**
 * Matches Hevy exercise names in spec order: exact name or alias (after normalisation), then the user's saved
 * hevy_exercise_map, then fuzzy: first the base name without Hevy's "(Equipment)" suffix when the equipment agrees,
 * then trigram similarity. Fuzzy results below AUTO_ACCEPT stay unmatched, with the top 3 suggestions.
 */
export function matchHevyNames(
  names: readonly string[],
  exercises: readonly ExerciseRow[],
  userMap: ReadonlyMap<string, string>,
): MatchResult[] {
  const sorted = [...exercises].sort((a, b) => a.id.localeCompare(b.id));
  const byName = new Map<string, string>();
  const byAlias = new Map<string, string>();
  for (const e of sorted) {
    const n = normalizeName(e.name);
    if (!byName.has(n)) byName.set(n, e.id);
    for (const a of e.aliases) {
      const k = normalizeName(a);
      if (!byAlias.has(k)) byAlias.set(k, e.id);
    }
  }
  const byId = new Map(sorted.map((e) => [e.id, e]));

  return names.map((hevyName) => {
    const key = normalizeName(hevyName);
    const exact = byName.get(key);
    if (exact) return { hevy_name: hevyName, exercise_id: exact, method: 'exact', score: 1, suggestions: [] };
    const alias = byAlias.get(key);
    if (alias) return { hevy_name: hevyName, exercise_id: alias, method: 'alias', score: 1, suggestions: [] };
    const mapped = userMap.get(hevyName);
    if (mapped && byId.has(mapped)) return { hevy_name: hevyName, exercise_id: mapped, method: 'map', score: 1, suggestions: [] };

    // "Leg Extension (Machine)" → "Leg Extensions", but only when the exercise really uses that equipment.
    const q = splitQualifier(hevyName);
    if (q?.equipment) {
      const baseKey = normalizeName(q.base);
      const id = byName.get(baseKey) ?? byAlias.get(baseKey);
      if (id && byId.get(id)!.equipment.includes(q.equipment)) {
        return { hevy_name: hevyName, exercise_id: id, method: 'fuzzy', score: QUALIFIED_BASE_SCORE, suggestions: [] };
      }
    }

    const ranked = rankByName(hevyName, sorted, (e) => [e.name, ...e.aliases], 3);
    const suggestions = ranked.map((r) => ({ exercise_id: r.item.id, name: r.item.name, score: r.score }));
    const best = ranked[0];
    if (best && best.score >= AUTO_ACCEPT) {
      return { hevy_name: hevyName, exercise_id: best.item.id, method: 'fuzzy', score: best.score, suggestions };
    }
    return { hevy_name: hevyName, exercise_id: null, method: null, score: best?.score ?? 0, suggestions };
  });
}
```

`backend/src/lib/compress.ts`:

```ts
/** gzip + base64, for large TEXT payloads (D1 caps a single value at 2 MB). */
export async function gzipBase64(text: string): Promise<string> {
  const stream = new Blob([text]).stream().pipeThrough(new CompressionStream('gzip'));
  const bytes = new Uint8Array(await new Response(stream).arrayBuffer());
  let bin = '';
  for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(bin);
}

export async function gunzipBase64(b64: string): Promise<string> {
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
  return new Response(stream).text();
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pnpm -C backend exec vitest run test/hevy-match.test.ts`
Expected: `Tests  6 passed (6)`.

- [ ] **Step 5: Commit**

```bash
git add backend/src/import/hevy/match.ts backend/src/lib/compress.ts backend/test/hevy-match.test.ts
git commit -m "feat(backend): match Hevy exercise names (exact, alias, saved map, fuzzy)"
```

---

### Task 19: Hevy import preview/commit service and routes

**Files:**
- Create: `backend/src/import/hevy/service.ts`, `backend/src/import/hevy/routes.ts`
- Modify: `backend/src/app.ts` (mount `/v1/import/hevy`)
- Test: `backend/test/hevy-import.test.ts`

**Interfaces:**
- Consumes: `parseHevyCsv` (Task 17); `matchHevyNames`, `gzipBase64`, `gunzipBase64` (Task 18); `loadExercises` (Task 15); `allocateSeq` (Task 4); `pullChanges` (Task 8, in tests).
- Produces:
  - `externalRef(w) = "hevy:<start_time UTC ISO>|<title>"`;
  - `rirFromRpe(rpe)`: RIR = clamp(round(10 − RPE), 0, 5); missing RPE → RIR 2 with `rir_estimated = 1`;
  - `convertSet(set, exercise, hevyName)`: routes weight by tracking type (see below);
  - `previewHevyImport(db, userId, csv): Promise<PreviewResult>`, `commitHevyImport(db, userId, importId, mappings): Promise<CommitResult>`, `JOB_TTL_MS`;
  - routes `POST /v1/import/hevy/preview` (raw `text/csv` body, ≤ 20 MB) → `{ import_id, workouts, sets, unmatched: [{ hevy_name, suggestions }] }`, and `POST /v1/import/hevy/commit { import_id, mappings? }` → `{ imported_workouts, skipped_duplicates }`.
- Weight routing in `convertSet`:
  - `weight_reps` → `weight_kg`;
  - bodyweight types → `added_kg`, or `assist_kg` when the Hevy name contains "assist";
  - holds → `hold_s` from `duration_seconds`;
  - cardio → `rir` null.
- Behaviour:
  - Preview deletes jobs older than 24 h, reads `user_settings.timezone` (default `Australia/Sydney`), and stores the parsed workouts plus auto-matches, gzipped, in `import_jobs`.
  - Commit fails with 400 when:
    - a mapping names an unknown exercise (`details.unknown_exercise_ids`);
    - a name stays unresolved (`details.missing`).
  - Commit saves the user's mappings to `hevy_exercise_map`, and skips workouts whose `external_ref` already exists or repeats in the file.
  - It writes workouts, workout_exercises and sets with fresh `server_seq`, in D1 batches of at most 200 statements that never split a workout. Then it deletes the job.
  - A job belongs to one user: another user, or an expired job, gets 404.

- [ ] **Step 1: Write the failing test**

`backend/test/hevy-import.test.ts`:

```ts
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { convertSet, rirFromRpe } from '../src/import/hevy/service';
import type { CommitResult, PreviewResult } from '../src/import/hevy/service';
import { uuidv7 } from '../src/lib/ids';
import { pullChanges } from '../src/sync/service';
import kgCsv from './fixtures/hevy-kg.csv?raw';
import lbsCsv from './fixtures/hevy-lbs.csv?raw';
import { api, authed, createTestUser, jsonBody, type FetchLike } from './helpers';

const csvBody = (text: string): RequestInit => ({ method: 'POST', headers: { 'Content-Type': 'text/csv' }, body: text });

async function preview(call: FetchLike, text: string): Promise<PreviewResult> {
  const res = await call('/v1/import/hevy/preview', csvBody(text));
  expect(res.status).toBe(200);
  return res.json<PreviewResult>();
}

async function commit(call: FetchLike, import_id: string, mappings: Record<string, string>) {
  return call('/v1/import/hevy/commit', jsonBody({ import_id, mappings }));
}

describe('rirFromRpe and convertSet', () => {
  it('converts RPE to RIR', () => {
    expect(rirFromRpe(8)).toEqual({ rir: 2, rir_estimated: 0 });
    expect(rirFromRpe(8.5)).toEqual({ rir: 2, rir_estimated: 0 }); // 1.5 rounds half up
    expect(rirFromRpe(10)).toEqual({ rir: 0, rir_estimated: 0 });
    expect(rirFromRpe(4)).toEqual({ rir: 5, rir_estimated: 0 });
    expect(rirFromRpe(null)).toEqual({ rir: 2, rir_estimated: 1 });
  });
  it('routes weight by tracking type', () => {
    const s = { index: 0, type: 'normal' as const, weight_kg: 10, reps: 5, distance_m: null, duration_s: null, rpe: 8 };
    expect(convertSet(s, { tracking_type: 'weight_reps' }, 'Bench')).toMatchObject({ weight_kg: 10, added_kg: null });
    expect(convertSet(s, { tracking_type: 'bodyweight_reps' }, 'Pull Up (Weighted)')).toMatchObject({ weight_kg: null, added_kg: 10 });
    expect(convertSet(s, { tracking_type: 'bodyweight_reps' }, 'Assisted Pull Up')).toMatchObject({ assist_kg: 10, added_kg: null });
    const hold = { ...s, weight_kg: null, reps: null, duration_s: 45, rpe: null };
    expect(convertSet(hold, { tracking_type: 'hold' }, 'Plank')).toMatchObject({ hold_s: 45, duration_s: null, rir: 2, rir_estimated: 1 });
    const run = { ...s, weight_kg: null, reps: null, distance_m: 5000, duration_s: 1500, rpe: null };
    expect(convertSet(run, { tracking_type: 'distance_duration' }, 'Running')).toMatchObject({ distance_m: 5000, duration_s: 1500, rir: null, rir_estimated: 0 });
  });
});

describe('Hevy import', () => {
  it('previews: counts, auto-matches known names, lists the unknown one with suggestions', async () => {
    const u = await createTestUser();
    const p = await preview(authed(api, u.accessToken), kgCsv);
    expect(p.workouts).toBe(4);
    expect(p.sets).toBe(29);
    expect(p.unmatched.map((x) => x.hevy_name)).toEqual(['Cable Woodchopper Deluxe']);
    expect(p.unmatched[0]!.suggestions.length).toBeGreaterThan(0);
    expect(p.unmatched[0]!.suggestions.length).toBeLessThanOrEqual(3);
  });

  it('refuses to commit while a name is unmapped', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const p = await preview(call, kgCsv);
    const res = await commit(call, p.import_id, {});
    expect(res.status).toBe(400);
    expect((await res.json<{ error: { details: unknown } }>()).error.details).toEqual({ missing: ['Cable Woodchopper Deluxe'] });
    const bad = await commit(call, p.import_id, { 'Cable Woodchopper Deluxe': 'no-such-exercise' });
    expect(bad.status).toBe(400);
  });

  it('commits workouts, exercises and sets with converted values, then syncs them down', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const p = await preview(call, kgCsv);
    const res = await commit(call, p.import_id, { 'Cable Woodchopper Deluxe': 'cable-crunch' });
    expect(res.status).toBe(200);
    expect(await res.json<CommitResult>()).toEqual({ imported_workouts: 4, skipped_duplicates: 0 });

    const w = await env.DB.prepare(`SELECT * FROM workouts WHERE user_id = ? AND name = 'Push Day'`).bind(u.userId).first<Record<string, unknown>>();
    expect(w).toMatchObject({
      started_at: '2025-03-09T20:02:00.000Z',
      ended_at: '2025-03-09T21:10:00.000Z',
      source: 'hevy_import',
      notes: 'Felt strong, slept 8h',
      external_ref: 'hevy:2025-03-09T20:02:00.000Z|Push Day',
    });
    const wex = await env.DB.prepare(`SELECT * FROM workout_exercises WHERE workout_id = ? ORDER BY sort`).bind(w!.id).all<Record<string, unknown>>();
    expect(wex.results.map((r) => r.exercise_id)).toEqual([
      'barbell-bench-press-medium-grip', 'incline-dumbbell-press', 'side-lateral-raise', 'dips-triceps-version', 'plank',
    ]);
    expect(wex.results[1]!.superset).toBe('hevy-0');
    expect(wex.results[2]!.superset).toBe('hevy-0');
    expect(wex.results[0]!.superset).toBeNull();
    const bench = await env.DB.prepare(`SELECT * FROM sets WHERE workout_exercise_id = ? ORDER BY sort`).bind(wex.results[0]!.id).all<Record<string, unknown>>();
    expect(bench.results.map((s) => [s.type, s.weight_kg, s.reps, s.rir, s.rir_estimated])).toEqual([
      ['warmup', 60, 10, 2, 1],
      ['normal', 100, 6, 2, 0],
      ['normal', 100, 6, 2, 0],
      ['failure', 100, 5, 0, 0],
    ]);
    const dip = await env.DB.prepare(`SELECT added_kg, weight_kg FROM sets WHERE workout_exercise_id = ?`).bind(wex.results[3]!.id).first();
    expect(dip).toEqual({ added_kg: 10, weight_kg: null });
    const plank = await env.DB.prepare(`SELECT hold_s FROM sets WHERE workout_exercise_id = ?`).bind(wex.results[4]!.id).first();
    expect(plank).toEqual({ hold_s: 60 });

    const pulled = await pullChanges(env.DB, u.userId, 0, 1000);
    expect(pulled.changes.filter((c) => c.table === 'workouts')).toHaveLength(4);
    expect(pulled.changes.filter((c) => c.table === 'sets')).toHaveLength(29);

    const map = await env.DB.prepare(`SELECT exercise_id FROM hevy_exercise_map WHERE user_id = ? AND hevy_name = ?`)
      .bind(u.userId, 'Cable Woodchopper Deluxe')
      .first();
    expect(map).toEqual({ exercise_id: 'cable-crunch' });
    expect(await env.DB.prepare(`SELECT id FROM import_jobs WHERE id = ?`).bind(p.import_id).first()).toBeNull();
  });

  it('is safe to re-run: duplicates are skipped and saved mappings are reused', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const first = await preview(call, kgCsv);
    await commit(call, first.import_id, { 'Cable Woodchopper Deluxe': 'cable-crunch' });
    const second = await preview(call, kgCsv);
    expect(second.unmatched).toEqual([]);
    const res = await commit(call, second.import_id, {});
    expect(await res.json<CommitResult>()).toEqual({ imported_workouts: 0, skipped_duplicates: 4 });
    const n = await env.DB.prepare(`SELECT count(*) AS n FROM workouts WHERE user_id = ?`).bind(u.userId).first<{ n: number }>();
    expect(n!.n).toBe(4);
  });

  it('imports a pounds export in kilograms', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const p = await preview(call, lbsCsv);
    expect(p.unmatched).toEqual([]);
    await commit(call, p.import_id, {});
    const s = await env.DB.prepare(
      `SELECT s.weight_kg, s.distance_m FROM sets s JOIN workout_exercises we ON we.id = s.workout_exercise_id
       WHERE s.user_id = ? ORDER BY we.sort`,
    ).bind(u.userId).all();
    expect(s.results).toEqual([
      { weight_kg: 102.06, distance_m: null },
      { weight_kg: null, distance_m: 4989 },
    ]);
  });

  it('uses the user time zone for Hevy local times', async () => {
    const u = await createTestUser();
    await env.DB.prepare(`UPDATE user_settings SET timezone = 'UTC' WHERE id = ?`).bind(u.userId).run();
    const call = authed(api, u.accessToken);
    const p = await preview(call, lbsCsv);
    await commit(call, p.import_id, {});
    const w = await env.DB.prepare(`SELECT started_at FROM workouts WHERE user_id = ?`).bind(u.userId).first();
    expect(w).toEqual({ started_at: '2025-04-02T17:29:00.000Z' });
  });

  it('keeps imports private to their owner and expires them', async () => {
    const a = await createTestUser();
    const b = await createTestUser();
    const p = await preview(authed(api, a.accessToken), lbsCsv);
    expect((await commit(authed(api, b.accessToken), p.import_id, {})).status).toBe(404);
    await env.DB.prepare(`UPDATE import_jobs SET created_at = '2000-01-01T00:00:00.000Z' WHERE id = ?`).bind(p.import_id).run();
    expect((await commit(authed(api, a.accessToken), p.import_id, {})).status).toBe(404);
    expect((await commit(authed(api, a.accessToken), uuidv7(), {})).status).toBe(404);
  });

  it('rejects empty and non-Hevy CSVs', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    expect((await call('/v1/import/hevy/preview', csvBody(''))).status).toBe(400);
    const r = await call('/v1/import/hevy/preview', csvBody('"Date","Exercise Name"\n"2025-01-01","Bench"\n'));
    expect(r.status).toBe(400);
    expect((await r.json<{ error: { details: { missing_columns: string[] } } }>()).error.details.missing_columns).toContain('title');
    expect((await api('/v1/import/hevy/preview', csvBody(lbsCsv))).status).toBe(401);
  });

  it('handles a large export (compressed job payload)', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const header = kgCsv.split('\n')[0]!;
    const lines = [header];
    for (let d = 0; d < 300; d++) {
      const day = new Date(Date.UTC(2023, 0, 1 + d));
      const when = `${day.getUTCDate()} ${day.toLocaleString('en-US', { month: 'short', timeZone: 'UTC' })} ${day.getUTCFullYear()}, 07:00`;
      for (let s = 0; s < 20; s++) {
        lines.push(`"Session ${d}","${when}","${when}","","Bench Press (Barbell)",,"",${s},"normal",100,5,,,8`);
      }
    }
    const p = await preview(call, lines.join('\n'));
    expect(p.workouts).toBe(300);
    expect(p.sets).toBe(6000);
    const res = await commit(call, p.import_id, {});
    expect(await res.json<CommitResult>()).toEqual({ imported_workouts: 300, skipped_duplicates: 0 });
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pnpm -C backend exec vitest run test/hevy-import.test.ts`
Expected: FAIL. `../src/import/hevy/service` cannot be resolved.

- [ ] **Step 3: Implement**

`backend/src/import/hevy/service.ts`:

```ts
import { allocateSeq } from '../../db/seq';
import { loadExercises, type ExerciseRow } from '../../exercises/repo';
import { gunzipBase64, gzipBase64 } from '../../lib/compress';
import { badRequest, notFoundError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { nowIso } from '../../lib/time';
import { matchHevyNames, type Suggestion } from './match';
import { parseHevyCsv, type HevyExercise, type HevySet, type HevyWorkout } from './parse';

export const JOB_TTL_MS = 24 * 3600 * 1000;
const DEFAULT_TZ = 'Australia/Sydney';
/** Max statements per D1 batch. Whole workouts are never split across batches. */
const BATCH_STATEMENTS = 200;

interface ImportPayload {
  v: 1;
  workouts: HevyWorkout[];
  /** hevy_name → exercise_id for names the matcher resolved on its own. */
  matches: Record<string, string>;
}

export interface PreviewResult {
  import_id: string;
  workouts: number;
  sets: number;
  unmatched: { hevy_name: string; suggestions: Suggestion[] }[];
}

export interface CommitResult {
  imported_workouts: number;
  skipped_duplicates: number;
}

/** Dedupe key per spec §10: start time + title. */
export function externalRef(w: HevyWorkout): string {
  return `hevy:${w.start_time}|${w.title}`;
}

/** RIR = 10 − RPE, clamped to the 0–5 scale; a missing RPE means RIR 2, flagged as estimated. */
export function rirFromRpe(rpe: number | null): { rir: number; rir_estimated: 0 | 1 } {
  if (rpe === null) return { rir: 2, rir_estimated: 1 };
  return { rir: Math.min(5, Math.max(0, Math.round(10 - rpe))), rir_estimated: 0 };
}

/** Maps one Hevy set onto our set columns, using the matched exercise's tracking type. */
export function convertSet(s: HevySet, exercise: Pick<ExerciseRow, 'tracking_type'>, hevyName: string): Record<string, unknown> {
  const out: Record<string, unknown> = {
    type: s.type,
    weight_kg: null,
    added_kg: null,
    assist_kg: null,
    reps: s.reps,
    hold_s: null,
    duration_s: s.duration_s,
    distance_m: s.distance_m,
  };
  switch (exercise.tracking_type) {
    case 'bodyweight_reps':
    case 'reps_per_side':
      if (/assist/i.test(hevyName)) out.assist_kg = s.weight_kg;
      else out.added_kg = s.weight_kg;
      break;
    case 'hold':
    case 'hold_per_side':
      out.hold_s = s.duration_s;
      out.duration_s = null;
      out.added_kg = s.weight_kg;
      break;
    default:
      out.weight_kg = s.weight_kg;
  }
  if (exercise.tracking_type === 'duration' || exercise.tracking_type === 'distance_duration') {
    // Effort is not rated for cardio; RIR would be meaningless.
    out.rir = null;
    out.rir_estimated = 0;
  } else Object.assign(out, rirFromRpe(s.rpe));
  return out;
}

async function userTimezone(db: D1Database, userId: string): Promise<string> {
  const row = await db.prepare(`SELECT timezone FROM user_settings WHERE id = ?`).bind(userId).first<{ timezone: string }>();
  return row?.timezone ?? DEFAULT_TZ;
}

async function userMap(db: D1Database, userId: string): Promise<Map<string, string>> {
  const { results } = await db
    .prepare(`SELECT hevy_name, exercise_id FROM hevy_exercise_map WHERE user_id = ?`)
    .bind(userId)
    .all<{ hevy_name: string; exercise_id: string }>();
  return new Map(results.map((r) => [r.hevy_name, r.exercise_id]));
}

function distinctNames(workouts: HevyWorkout[]): string[] {
  return [...new Set(workouts.flatMap((w) => w.exercises.map((e) => e.hevy_name)))];
}

export async function previewHevyImport(db: D1Database, userId: string, csv: string): Promise<PreviewResult> {
  await db.prepare(`DELETE FROM import_jobs WHERE created_at < ?`).bind(new Date(Date.now() - JOB_TTL_MS).toISOString()).run();
  const workouts = parseHevyCsv(csv, await userTimezone(db, userId));
  if (workouts.length === 0) throw badRequest('CSV contains no workouts');

  const results = matchHevyNames(distinctNames(workouts), await loadExercises(db, userId), await userMap(db, userId));
  const matches: Record<string, string> = {};
  for (const r of results) if (r.exercise_id) matches[r.hevy_name] = r.exercise_id;

  const importId = uuidv7();
  const payload: ImportPayload = { v: 1, workouts, matches };
  await db
    .prepare(`INSERT INTO import_jobs (id, user_id, payload, created_at) VALUES (?, ?, ?, ?)`)
    .bind(importId, userId, await gzipBase64(JSON.stringify(payload)), nowIso())
    .run();

  return {
    import_id: importId,
    workouts: workouts.length,
    sets: workouts.reduce((n, w) => n + w.exercises.reduce((m, e) => m + e.sets.length, 0), 0),
    unmatched: results.filter((r) => r.exercise_id === null).map((r) => ({ hevy_name: r.hevy_name, suggestions: r.suggestions })),
  };
}

function workoutStatements(
  db: D1Database,
  userId: string,
  w: HevyWorkout,
  resolve: (e: HevyExercise) => ExerciseRow,
  now: string,
  nextSeq: () => number,
): D1PreparedStatement[] {
  const stmts: D1PreparedStatement[] = [];
  const workoutId = uuidv7(Date.parse(w.start_time));
  stmts.push(
    db
      .prepare(
        `INSERT INTO workouts (id, name, started_at, ended_at, source, notes, external_ref, user_id, created_at, updated_at, server_seq)
         VALUES (?, ?, ?, ?, 'hevy_import', ?, ?, ?, ?, ?, ?)`,
      )
      .bind(workoutId, w.title, w.start_time, w.end_time, w.description, externalRef(w), userId, now, now, nextSeq()),
  );
  w.exercises.forEach((hx, i) => {
    const exercise = resolve(hx);
    const wexId = uuidv7();
    stmts.push(
      db
        .prepare(
          `INSERT INTO workout_exercises (id, workout_id, exercise_id, sort, superset, notes, user_id, created_at, updated_at, server_seq)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        )
        .bind(wexId, workoutId, exercise.id, i, hx.superset_id === null ? null : `hevy-${hx.superset_id}`, hx.notes, userId, now, now, nextSeq()),
    );
    hx.sets.forEach((s, j) => {
      const v = convertSet(s, exercise, hx.hevy_name);
      stmts.push(
        db
          .prepare(
            `INSERT INTO sets (id, workout_exercise_id, sort, type, weight_kg, added_kg, assist_kg, reps, hold_s, duration_s,
                               distance_m, rir, rir_estimated, user_id, created_at, updated_at, server_seq)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
          )
          .bind(
            uuidv7(), wexId, j, v.type, v.weight_kg, v.added_kg, v.assist_kg, v.reps, v.hold_s, v.duration_s,
            v.distance_m, v.rir, v.rir_estimated, userId, now, now, nextSeq(),
          ),
      );
    });
  });
  return stmts;
}

export async function commitHevyImport(
  db: D1Database,
  userId: string,
  importId: string,
  mappings: Record<string, string>,
): Promise<CommitResult> {
  const job = await db
    .prepare(`SELECT payload FROM import_jobs WHERE id = ? AND user_id = ? AND created_at >= ?`)
    .bind(importId, userId, new Date(Date.now() - JOB_TTL_MS).toISOString())
    .first<{ payload: string }>();
  if (!job) throw notFoundError(`Import '${importId}' not found or expired`);
  const payload = JSON.parse(await gunzipBase64(job.payload)) as ImportPayload;

  const exercises = new Map((await loadExercises(db, userId)).map((e) => [e.id, e]));
  const unknown = Object.values(mappings).filter((id) => !exercises.has(id));
  if (unknown.length > 0) throw badRequest('Mappings reference unknown exercises', { unknown_exercise_ids: [...new Set(unknown)] });
  const resolved: Record<string, string> = { ...payload.matches, ...mappings };
  const missing = distinctNames(payload.workouts).filter((n) => !resolved[n] || !exercises.has(resolved[n]!));
  if (missing.length > 0) throw badRequest('Some Hevy exercises are not mapped', { missing });

  const mapEntries = Object.entries(mappings);
  if (mapEntries.length > 0) {
    await db.batch(
      mapEntries.map(([name, id]) =>
        db.prepare(`INSERT OR REPLACE INTO hevy_exercise_map (user_id, hevy_name, exercise_id) VALUES (?, ?, ?)`).bind(userId, name, id),
      ),
    );
  }

  const { results } = await db
    .prepare(`SELECT external_ref FROM workouts WHERE user_id = ? AND external_ref LIKE 'hevy:%'`)
    .bind(userId)
    .all<{ external_ref: string }>();
  const seen = new Set(results.map((r) => r.external_ref));
  const fresh: HevyWorkout[] = [];
  let skipped = 0;
  for (const w of payload.workouts) {
    const ref = externalRef(w);
    if (seen.has(ref)) skipped++;
    else {
      seen.add(ref);
      fresh.push(w);
    }
  }

  if (fresh.length > 0) {
    const rowCount = fresh.reduce((n, w) => n + 1 + w.exercises.reduce((m, e) => m + 1 + e.sets.length, 0), 0);
    let seq = await allocateSeq(db, userId, rowCount);
    const nextSeq = () => seq++;
    const now = nowIso();
    const resolve = (e: HevyExercise) => exercises.get(resolved[e.hevy_name]!)!;
    let batch: D1PreparedStatement[] = [];
    for (const w of fresh) {
      const stmts = workoutStatements(db, userId, w, resolve, now, nextSeq);
      if (batch.length > 0 && batch.length + stmts.length > BATCH_STATEMENTS) {
        await db.batch(batch);
        batch = [];
      }
      batch.push(...stmts);
    }
    if (batch.length > 0) await db.batch(batch);
  }

  await db.prepare(`DELETE FROM import_jobs WHERE id = ?`).bind(importId).run();
  return { imported_workouts: fresh.length, skipped_duplicates: skipped };
}
```

`backend/src/import/hevy/routes.ts`:

```ts
import { Hono } from 'hono';
import { z } from 'zod';
import { requireUser } from '../../auth/middleware';
import type { AppEnv } from '../../env';
import { badRequest } from '../../lib/errors';
import { readJson } from '../../lib/http';
import { commitHevyImport, previewHevyImport } from './service';

const MAX_CSV_BYTES = 20 * 1024 * 1024;
const CommitBody = z.object({
  import_id: z.string().min(1),
  mappings: z.record(z.string(), z.string().min(1)).default({}),
});

export const hevyImportRoutes = new Hono<AppEnv>();
hevyImportRoutes.use('*', requireUser);

/** Body: the raw workout_data.csv (Content-Type text/csv). */
hevyImportRoutes.post('/preview', async (c) => {
  const csv = await c.req.text();
  if (csv.trim() === '') throw badRequest('Body must be the Hevy CSV export');
  if (csv.length > MAX_CSV_BYTES) throw badRequest('CSV is larger than 20 MB');
  return c.json(await previewHevyImport(c.env.DB, c.var.userId, csv));
});

hevyImportRoutes.post('/commit', async (c) => {
  const body = await readJson(c, CommitBody);
  return c.json(await commitHevyImport(c.env.DB, c.var.userId, body.import_id, body.mappings));
});
```

Replace `backend/src/app.ts` with the final M1 version:

`backend/src/app.ts`:

```ts
import { Hono } from 'hono';
import { authRoutes } from './auth/routes';
import type { AppEnv } from './env';
import { exerciseRoutes } from './exercises/routes';
import { hevyImportRoutes } from './import/hevy/routes';
import { errorHandler, notFound } from './lib/errors';
import { referenceRoutes } from './reference/routes';
import { syncRoutes } from './sync/routes';

export function buildApp(): Hono<AppEnv> {
  const app = new Hono<AppEnv>();
  app.onError(errorHandler);
  app.notFound(notFound);
  app.get('/v1/health', (c) => c.json({ ok: true }));
  app.route('/v1/auth', authRoutes);
  app.route('/v1/sync', syncRoutes);
  app.route('/v1/reference', referenceRoutes);
  app.route('/v1/exercises', exerciseRoutes);
  app.route('/v1/import/hevy', hevyImportRoutes);
  return app;
}
```

- [ ] **Step 4: Run the whole workspace**

Run: `pnpm test && pnpm typecheck`
Expected:
- data: `Test Files  4 passed (4)`, `Tests  39 passed (39)` (`38 passed | 1 skipped` if `data/sources/` is absent);
- backend: `Test Files  16 passed (16)`, `Tests  126 passed (126)`, with no `Unhandled` block and no non-ASCII header warnings;
- both typechecks print `Done`.

- [ ] **Step 5: Smoke-test with wrangler dev**

```bash
cp backend/.dev.vars.example backend/.dev.vars
pnpm -C backend db:migrate:local
pnpm -C backend db:seed:local
pnpm -C backend dev   # leave running, use a second terminal
```

Then:

```bash
TOKEN=$(curl -s -X POST localhost:8787/v1/auth/dev -H 'content-type: application/json' -d '{"apple_sub":"me"}' | node -pe 'JSON.parse(require("fs").readFileSync(0)).access_token')
curl -s -X POST localhost:8787/v1/sync -H "authorization: Bearer $TOKEN" -H 'content-type: application/json' -d '{"cursor":0,"changes":[]}' | head -c 120; echo
curl -s -X POST localhost:8787/v1/import/hevy/preview -H "authorization: Bearer $TOKEN" -H 'content-type: text/csv' --data-binary @backend/test/fixtures/hevy-kg.csv | head -c 160; echo
```

Expected: `{"cursor":1,"has_more":false,"changes":[{"table":"user_settings",…` and `{"import_id":"…","workouts":4,"sets":29,"unmatched":[{"hevy_name":"Cable Woodchopper Deluxe",…`. Stop `wrangler dev` afterwards.

- [ ] **Step 6: Commit**

```bash
git add backend/src/import/hevy/service.ts backend/src/import/hevy/routes.ts backend/src/app.ts backend/test/hevy-import.test.ts
git commit -m "feat(backend): Hevy import preview/commit with dedupe and saved mappings"
```

---

### Task 20: CI, deploy script, README, contract additions

**Files:**
- Create: `.github/workflows/ci.yml`, `backend/scripts/deploy.sh`, `README.md`
- Modify: `docs/superpowers/plans/00-contracts.md` (append §12)

**Interfaces:**
- `ci.yml` has three jobs:
  - `backend-data` (ubuntu): `pnpm install --frozen-lockfile`, `pnpm typecheck`, `pnpm test`;
  - `ios` (macos-26, `continue-on-error`): skips until `ios/project.yml` exists;
  - `deploy`: runs only on `main` pushes when the repo variable `EDDY_DEPLOY_ENABLED == 'true'`, with secrets `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`.
- `deploy.sh [--check]`:
  - It exits 2 and changes nothing when Wrangler is not logged in or `EDDY_ZONE_READY` is not `1`.
  - It creates or finds the `eddy` D1 database (location `oc`) and patches the placeholder ID into `wrangler.jsonc`.
  - It applies remote migrations, loads the seed, deploys, and sets a random `SESSION_SECRET` when none exists.

- [ ] **Step 1: Write the CI workflow**

`.github/workflows/ci.yml`:

```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:

concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: true

jobs:
  backend-data:
    name: Backend + data (typecheck, tests)
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: pnpm/action-setup@v6
      - uses: actions/setup-node@v7
        with:
          node-version: 26
          cache: pnpm
      - run: pnpm install --frozen-lockfile
      - run: pnpm typecheck
      - run: pnpm test

  ios:
    name: iOS (optional until the app exists)
    runs-on: macos-26
    continue-on-error: true
    steps:
      - uses: actions/checkout@v7
      - name: Build and test
        run: |
          if [ ! -f ios/project.yml ]; then
            echo "ios/project.yml not found yet; skipping."
            exit 0
          fi
          brew install xcodegen
          xcodegen generate --spec ios/project.yml
          xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy \
            -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=latest' CODE_SIGNING_ALLOWED=NO

  deploy:
    name: Deploy API
    needs: backend-data
    if: github.event_name == 'push' && github.ref == 'refs/heads/main' && vars.EDDY_DEPLOY_ENABLED == 'true'
    runs-on: ubuntu-latest
    environment: production
    steps:
      - uses: actions/checkout@v7
      - uses: pnpm/action-setup@v6
      - uses: actions/setup-node@v7
        with:
          node-version: 26
          cache: pnpm
      - run: pnpm install --frozen-lockfile
      - name: Deploy
        working-directory: backend
        env:
          CLOUDFLARE_API_TOKEN: ${{ secrets.CLOUDFLARE_API_TOKEN }}
          CLOUDFLARE_ACCOUNT_ID: ${{ secrets.CLOUDFLARE_ACCOUNT_ID }}
          EDDY_ZONE_READY: '1'
        run: bash scripts/deploy.sh
```

- [ ] **Step 2: Lint the workflow**

Run: `curl -sL https://github.com/rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_darwin_arm64.tar.gz | tar xz -C /tmp actionlint && /tmp/actionlint .github/workflows/ci.yml && echo OK`
Expected: `OK`. (actionlint 1.7.12 knows the `macos-26` label; older versions reject it.)

- [ ] **Step 3: Write the deploy script**

`backend/scripts/deploy.sh`:

```bash
#!/usr/bin/env bash
# Deploys the Eddy API to Cloudflare (D1 migrations + reference seed + Worker).
#
# Usage: bash scripts/deploy.sh [--check]
#   --check   report prerequisites and planned actions only; change nothing.
#
# Prerequisites (contracts §11). When one is missing the script lists it and exits 2 without changing anything:
#   1. Wrangler is logged in (`pnpm exec wrangler login`), or CLOUDFLARE_API_TOKEN (+ CLOUDFLARE_ACCOUNT_ID) is set.
#   2. The eddy.au zone is on the same Cloudflare account. Wrangler cannot check this, so confirm it with EDDY_ZONE_READY=1.
set -euo pipefail
cd "$(dirname "$0")/.."

CHECK_ONLY=0
[[ "${1:-}" == "--check" ]] && CHECK_ONLY=1
wr() { pnpm exec wrangler "$@"; }
PLACEHOLDER=00000000-0000-0000-0000-000000000000

missing=()
if ! wr whoami >/dev/null 2>&1; then
  missing+=("Cloudflare login: run 'pnpm exec wrangler login' (CI: set CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID)")
fi
if [[ "${EDDY_ZONE_READY:-}" != "1" ]]; then
  missing+=("Custom domain: add the eddy.au zone to this Cloudflare account, then re-run with EDDY_ZONE_READY=1")
fi
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "Deploy prerequisites missing (nothing was changed):"
  printf '  - %s\n' "${missing[@]}"
  exit 2
fi

current_id=$(grep -o '"database_id": *"[^"]*"' wrangler.jsonc | sed 's/.*"\([^"]*\)"$/\1/')
if [[ "$current_id" == "$PLACEHOLDER" ]]; then
  existing=$(wr d1 list --json 2>/dev/null | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const db=JSON.parse(s).find(d=>d.name==="eddy");process.stdout.write(db?db.uuid:"")})')
  if [[ -z "$existing" ]]; then
    if [[ $CHECK_ONLY == 1 ]]; then
      echo "Would run: wrangler d1 create eddy --location oc, then write its ID into wrangler.jsonc"
    else
      wr d1 create eddy --location oc
      existing=$(wr d1 list --json | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>process.stdout.write(JSON.parse(s).find(d=>d.name==="eddy").uuid))')
    fi
  fi
  if [[ -n "$existing" && $CHECK_ONLY == 0 ]]; then
    sed -i.bak "s/$PLACEHOLDER/$existing/" wrangler.jsonc && rm wrangler.jsonc.bak
    echo "wrangler.jsonc now points at D1 database $existing. Commit this change."
  elif [[ -n "$existing" ]]; then
    echo "Would write existing D1 database ID $existing into wrangler.jsonc"
  fi
else
  echo "D1 database: $current_id"
fi

if [[ $CHECK_ONLY == 1 ]]; then
  echo "Would run: d1 migrations apply eddy --remote; d1 execute eddy --remote --file seed/reference.sql; deploy;"
  echo "           and set SESSION_SECRET if the Worker has none."
  exit 0
fi

wr d1 migrations apply eddy --remote
wr d1 execute eddy --remote --file seed/reference.sql
wr deploy
if ! wr secret list --format json 2>/dev/null | grep -q '"SESSION_SECRET"'; then
  echo "Setting a random SESSION_SECRET (first deploy)."
  openssl rand -base64 48 | tr -d '\n' | wr secret put SESSION_SECRET
fi
echo "Deployed. Check: curl https://api.eddy.au/v1/health"
```

Run: `chmod +x backend/scripts/deploy.sh && bash -n backend/scripts/deploy.sh && echo SYNTAX OK && (cd backend && bash scripts/deploy.sh --check; echo "exit=$?")`
Expected: `SYNTAX OK`. Then one of two outputs:
- when not logged in, both prerequisites are listed, followed by `exit=2`;
- when logged in, only `Custom domain: add the eddy.au zone …` is listed, followed by `exit=2`.

Nothing is created in either case. **Do not run the script without `--check`.** The user runs the real deploy once the prerequisites exist (contracts §11).

- [ ] **Step 4: Write the README**

`README.md`:

````markdown
# Eddy

A personal all-in-one training app (workouts, recovery, skills, protein) with a Claude integration.
Design: [docs/superpowers/specs/2026-09-30-aio-fit-design.md](docs/superpowers/specs/2026-09-30-aio-fit-design.md).
Cross-milestone contracts: [docs/superpowers/plans/00-contracts.md](docs/superpowers/plans/00-contracts.md).

```
backend/   Cloudflare Worker (Hono, D1): REST /v1
data/      seed builders: free-exercise-db + curated muscles → backend/seed/reference.sql, ios/Eddy/Resources/reference.json
ios/       SwiftUI app (milestone 1b)
docs/      spec, plans, research
```

## Local development

Requirements: Node 26, pnpm 11 (`corepack enable`), and for iOS later, Xcode 26.2.

```bash
pnpm install                     # installs backend + data; approves the workerd/esbuild build scripts
pnpm test                        # backend (Workers runtime, local D1) + data tests
pnpm typecheck
```

Run the API locally on http://localhost:8787 with a local D1 database:

```bash
cp backend/.dev.vars.example backend/.dev.vars   # DEV_AUTH=1 and a local SESSION_SECRET
cd backend
pnpm db:migrate:local            # wrangler d1 migrations apply eddy --local
pnpm db:seed:local               # loads muscles + exercises from seed/reference.sql
pnpm dev                         # wrangler dev
```

Try it:

```bash
TOKEN=$(curl -s -X POST localhost:8787/v1/auth/dev -H 'content-type: application/json' \
  -d '{"apple_sub":"me"}' | node -pe 'JSON.parse(require("fs").readFileSync(0)).access_token')
curl -s -X POST localhost:8787/v1/sync -H "authorization: Bearer $TOKEN" \
  -H 'content-type: application/json' -d '{"cursor":0,"changes":[]}'
curl -s -X POST localhost:8787/v1/import/hevy/preview -H "authorization: Bearer $TOKEN" \
  -H 'content-type: text/csv' --data-binary @backend/test/fixtures/hevy-kg.csv
```

`/v1/auth/dev` only exists when `DEV_AUTH=1` (local and tests). It is never set in production.

## Reference data

```bash
pnpm seed:fetch    # downloads the pinned free-exercise-db into data/sources/ (gitignored)
pnpm seed:build    # regenerates backend/seed/reference.sql, ios/Eddy/Resources/reference.json, data/version.json
```

The version only bumps when content changes, and each row keeps the version it last changed in, so
`GET /v1/reference?since=N` returns real deltas. Commit the regenerated files.

## Deploy

```bash
cd backend
bash scripts/deploy.sh --check   # reports prerequisites and planned actions; changes nothing
EDDY_ZONE_READY=1 bash scripts/deploy.sh
```

Prerequisites (the script stops with exit code 2 and lists what is missing):

1. `pnpm exec wrangler login` (CI uses `CLOUDFLARE_API_TOKEN` + `CLOUDFLARE_ACCOUNT_ID` secrets).
2. The `eddy.au` zone on the same Cloudflare account, for the `api.eddy.au` custom domain. Confirm with `EDDY_ZONE_READY=1`.

On first run the script creates the `eddy` D1 database (location hint `oc`), writes its ID into
`backend/wrangler.jsonc` (commit that), applies migrations, loads the seed, deploys, and sets a random
`SESSION_SECRET` if the Worker has none. CI deploys on pushes to `main` only when the repository variable
`EDDY_DEPLOY_ENABLED` is `true`.
````

- [ ] **Step 5: Record the contract additions**

Append this section to the end of `docs/superpowers/plans/00-contracts.md`:

```markdown
## 12. Additions from M1a (backend foundation)

1. **Tooling pin:** Vitest 3 requires `@cloudflare/vitest-pool-workers` 0.12.21 (the last Vitest 3 release). Its workerd is dated 2026-03-10, so `compatibility_date` is `2026-03-01`. Upgrading to Vitest 4 moves both.
2. **Error code** `internal` (500) for unexpected exceptions.
3. **Equipment vocabulary** (`exercises.equipment`, `equipment_profiles.equipment`): `barbell, ez_bar, dumbbell, kettlebell, cable, machine, bands, medicine_ball, exercise_ball, foam_roller, bench, pull_up_bar, dip_bars, rings, other`. `[]` means bodyweight. Source of truth: `data/src/vocab.ts`.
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
```

- [ ] **Step 6: Final verification**

Run: `pnpm install --frozen-lockfile && pnpm typecheck && pnpm test`
Expected: the lockfile is unchanged, both typechecks print `Done`, and backend reports 126 passed. Data reports `39 passed` when `data/sources/` exists (your machine, after Task 13). Without it (CI, or a fresh clone) data reports `38 passed | 1 skipped`: the freshness check needs the downloaded source.

- [ ] **Step 7: Commit**

```bash
git add .github/workflows/ci.yml backend/scripts/deploy.sh README.md docs/superpowers/plans/00-contracts.md
git commit -m "chore: CI workflow, prerequisite-checked deploy script, README, contract additions"
```

---

## Self-review results

**1. Spec coverage** (spec §14 milestone 1, backend and data half, plus the task brief):

| Requirement | Task |
|---|---|
| pnpm workspace root (`backend`, `data`), scripts `test` and `typecheck` | 1, 10, 13 |
| Hono + zod + jose scaffold; `wrangler.jsonc` with D1, custom domain route and cron; `index.ts` `{ fetch, scheduled }` | 1 |
| vitest-pool-workers with migrations and seed applied in setup | 1, 13 |
| lib: `uuidv7`, errors, time, json | 1, 2 |
| `0001_core.sql` per contracts §4 | 3 |
| Apple identity token via JWKS (jose), tested with an injected local keypair | 6 |
| Sessions: HS256 1 h access token; rotating opaque refresh token hashed in `sessions` | 5 |
| Dev auth gated on `DEV_AUTH` | 7 |
| `requireUser` | 7 |
| Sync registry, `allocateSeq`, `applyChanges`/`pullChanges`, route | 4, 8, 9 |
| Sync tests: LWW, tombstones, idempotent retry, cross-user forbidden, `has_more` pagination, unknown table and columns | 8, 9 |
| `GET /v1/reference?since` | 14 |
| Seed pipeline: fetch free-exercise-db, 22 muscles with params, muscle map, overrides (incl. `bw_factor`), tracking inference, SQL + JSON outputs, unit tests | 10–13 |
| Seed validation (spec §12): ≥1 primary muscle; every muscle maps to MuscleMap | 10, 12, 13 |
| Substitutes: same primaries, equipment ⊆ profile, scored, max 10, suggestions for unknown ids | 15, 16 |
| Hevy CSV import: researched columns and date format; kg/lbs; RPE→RIR; missing RPE → 2 (estimated); set types; supersets | 17, 19 |
| Hevy matching (exact/alias → map → trigram with suggestions); `import_jobs` preview/commit; dedupe by `external_ref`; realistic fixture | 17, 18, 19 |
| GitHub Actions `ci.yml` (backend+data tests and typecheck; optional macOS iOS job) | 20 |
| Deploy task that runs only when prerequisites exist, and otherwise documents them | 20 |
| Local dev README section | 20 |

**Gaps, which are deliberate and belong to other milestones:**
- The iOS app, exercise library UI, custom exercise editor, routines, live workout and units display are M1b. This plan only produces `ios/Eddy/Resources/reference.json`.
- Media from ExerciseDB/wger (spec §4) is not fetched. `media` holds the free-exercise-db images only. The swappable media provider is an iOS concern.
- Muscle overrides cover 79 exercises, not the spec's "~150". Name rules cover the common patterns. Adding more is data-only: edit `data/curated/exercise-overrides.json`, then run `pnpm seed:build`.

**2. Placeholder scan:** I searched for "TBD", "TODO", "implement later", "similar to" and "add appropriate". None appear. The only placeholder value is the D1 `database_id` all-zero UUID. It is intentional, documented in `wrangler.jsonc`, and replaced by `deploy.sh`.

**3. Type consistency:** these names match across tasks:
- `ExerciseRow` is defined in `backend/src/exercises/repo.ts` (Task 15) and used by `substitutes.ts`, `match.ts` and `service.ts`. `data/src/types.ts` has its own `ExerciseRow` for the seed shape; they are separate packages, so the names do not collide.
- `SessionTokens` fields match the contracts §6 response.
- `SyncChange`/`Rejection` come from `sync/protocol.ts` and are used by `service.ts` and `routes.ts`.
- `FetchLike`, `api`, `authed(fetchFn, token)`, `createTestUser(env?, sub?)` and `jsonBody(body, method?)` are defined in Task 7 and used unchanged afterwards.
- `app.ts` is shown in full at every stage (Tasks 1, 7, 9, 14, 16, 19).

**4. Review Focus:** five items are listed. Each has a named test in its owning task: Tasks 8 (×2), 17 (×2, plus Task 19) and 19.

**How this plan was checked:** every code block above was run as written in a scratch workspace on this machine (Node 26.0.0, pnpm 11.11.0). Results:
- backend: 16 files, 126 tests; data: 4 files, 39 tests; both typechecks clean;
- `wrangler dev` smoke test passed (auth/dev, sync, reference, Hevy preview);
- `deploy.sh --check` exited 2 with the zone prerequisite listed;
- actionlint 1.7.12 is clean on `ci.yml`.
