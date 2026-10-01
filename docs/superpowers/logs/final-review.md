# Final cross-milestone review (2026-10-01)

Fresh-context review of the whole app (backend, data, iOS) after M1–M9, focused on integration gaps that
per-milestone reviews could miss. No sub-agents.

## Issues fixed (test first, then fix)

| Severity | Issue | Fix | Commit |
|---|---|---|---|
| Important | `equipment_profile_today` was always `null`. Contracts said "null until M4", but no milestone filled it, while `get_training_state` and the morning-plan prompt tell Claude to use it. | The engine takes the user's live equipment profiles (`sort`, `name` order) and returns the first whose `default_weekdays` include today's ISO weekday in `user_settings.timezone` (same rule as iOS `todaysProfileId`). Contracts §7 updated. | `fix(engine): fill equipment_profile_today from default weekdays` |
| Important | Account switch after a forced sign-out (`LocalStore.claim` in `AppModel.refresh`) wiped the rows but left the previous account's pending and delivered GTG prompts (their text names that account's exercises) and the rest timer. Sign-out did both; the two paths had drifted. | `AppModel.claimStore(for:)` and `signOut()` share `resetAccountState()` (rest timer, live workout, GTG prompts, training-state and skill caches). Test seams: `AppModel(defaults:gtgCenter:)`. | `fix(ios): clear GTG prompts and live state when another account claims the store` |
| Minor (perf) | Every launch decoded the whole 1.9 MB `reference.json` on the main actor just to compare its version (118 ms in the simulator). | Decode a version-only probe first; the full decode runs only when the bundle is newer (now 4 ms). | `perf(ios): check the bundled reference version before decoding it` |

## Cross-checks added

- **Sync contract (iOS ↔ backend).** `pnpm -C backend sync-tables:export` writes `SYNC_TABLES` to
  `ios/EddyTests/Fixtures/sync-tables.json`; `backend/test/sync-contract.test.ts` fails when the file is stale.
  `ios/EddyTests/SyncContractTests.swift` checks that `SyncRegistry` has exactly the backend's 20 tables, that every
  model's `toRow()` has exactly the backend columns plus created/updated/deleted (nil is sent as null, never
  omitted), that JSON columns are real JSON and bool columns true/false, and that every row round-trips through
  `apply(row:)`. `SyncFixtures.oneOfEach()` must cover every registered type, so a new synced model fails the test
  until it is added. Hand check before the test: all 20 tables and every column matched.
- **Wipe covers every model.** `AccountResetTests.wipeRemovesEverySyncedModel` inserts one row of every synced type
  and asserts `LocalStore.wipeUserData` leaves none (reference exercises kept, cached foods' `lastUsedAt` cleared).
  Sign-out also clears keychain tokens, photos, training-state and skill caches, the sync cursor, Health anchors and
  GTG notifications.
- **TrainingState.** Zod schema and Swift `Codable` agree field by field (M3 muscles + `stretch_min_7d`, M3
  `exercises_next`/`next_target`/`deload_flag`, M5 skills, M6 `activities_7d`, M8 `gtg` incl. `exercise_id` and
  `warning`, M9 `protein`, `equipment_profile_today`). A real response from the end-to-end run is now an iOS fixture
  (`training-state-e2e.json`) and decodes with every section filled.
- **Reference import performance.** `ReferenceImportPerformanceTests`: first launch imports the bundled file (1040
  exercises, 1588 AFCD foods, 25 skills / 166 steps) into an on-disk store in ~0.5 s (Debug, simulator; limit 3 s);
  later launches 4 ms (limit 100 ms). Inserts were already batched (one prefetch per table, dictionary upsert).

## Security review (checked, no change needed)

- Every SQL statement in `backend/src` (extracted and read one by one) on a user table filters by `user_id`, or by
  `id = userId` for `user_settings`; joins repeat the owner (`we.user_id = s.user_id`, `f.user_id IS NULL OR = l.user_id`,
  `e.user_id IS NULL OR = w.user_id`). Every MCP tool passes `ctx.userId` from the provider's props.
- Sync: `UPDATE … WHERE id = ? AND user_id = ?`; an id owned by another user or a global row (exercises, foods) is
  `forbidden`; non-UUID ids are `invalid_id` (reference slugs and `afcd-`/`off-` ids can never be claimed);
  `foods.source`/`ref_version` are not syncable; `user_settings` id must equal the caller. Verified live: another
  user's push of the victim's workout, a reference exercise, an AFCD food and the victim's settings was rejected
  4/4, and nothing of the victim's was pulled.
- API keys: 256-bit random, stored as SHA-256 (unique index lookup, no byte compare), revocation and owner scoping
  tested. An app session JWT on `/mcp` → 401; an API key on REST → 401; unknown `eddy_` key → 401.
- OAuth: unregistered `redirect_uri` → 400 page (no redirect); a foreign `resource` → `invalid_target`; API-key
  tokens get audience `<base>/mcp`.
- Photos: reads only serve keys under `photos/<caller>/`; purge rebuilds keys from ids.
- Logging: only error objects and anonymous user ids (cron); the iOS app has no print/Logger calls.
- DEV_AUTH: not in `wrangler.jsonc` vars, `.dev.vars` is gitignored and never uploaded; production
  `wrangler secret list` shows only `SESSION_SECRET`; `POST /v1/auth/dev` on api.eddy.au → 404.

## End-to-end (wrangler dev, fresh local D1 with migrations + v8 seed)

Script: dev sign-in; one sync push of 36 rows (settings with 1.8 g/kg, Gym/Home profiles, 80 kg weigh-in, bench
80 kg ×8/8/7 then 82.5 kg ×8/8/7, weighted pull-ups +10 kg ×6/6/5, squats 100 kg 4×5, a push-up GTG program with 4
done + 1 skipped sets today, a HealthKit 10 km/50 min run at HR 160, food logs incl. AFCD chicken breast, a
front-lever goal) → 0 rejected. `GET /v1/training-state` against docs/research/training-science.md:
chest 6 / lats 3 / quads 4 / biceps 1.5 weekly hard sets (synergist 0.5); chest 73 % a day after bench, lats 97 %
after 4 days; bench `add_rep` at 82.5 kg toward [8,8,8] (double progression, trend up); pull-ups `add_rep` with
`added_kg` 10; `activities_7d` 10 km / 50 min with a hard run; protein target 144 g (1.8 × 80); GTG 4 sets /
40 reps; `equipment_profile_today` = Home on a Thursday (after the fix). MCP with an API key over streamable HTTP
(the `@modelcontextprotocol/client` used by the backend tests): `tools/list` 22 tools, `get_training_state`,
`search_exercises` (q "bench press"), `create_planned_workout` (Home profile → `equipment_missing` for the barbell
bench and `under_recovered` chest; the GTG warning is folded into it per R6 and appears in training-state's
`gtg[].warning`), `log_food` (2 items), `get_skill_progress` (list and one skill). The plan (created_by claude, doc
and engine_warnings as JSON) and both food logs synced back through `/v1/sync`; the other user pulled none.

## Final state

- `pnpm -r test`: data 197 (16 files), backend 817 (106 files). `pnpm -r typecheck` clean.
- iOS `xcodebuild test` (iPhone 17 Pro, iOS 26.2): TEST SUCCEEDED, 557 tests in 112 suites + 1 UI test.
- Production: `wrangler d1 migrations apply eddy --remote` → no migrations to apply (remote reference already v8 with
  1588 AFCD foods); `wrangler deploy` → version `79e95918-a261-44d8-aece-047e95f515ce` on api.eddy.au (no DNS change,
  no DEV_AUTH). Smoke: `/v1/health` `{"ok":true}`; training-state, foods and `/mcp` without auth → 401;
  `/v1/auth/dev` → 404.

## Remaining minor issues (not fixed)

- Food search is substring-only: "eggs" misses AFCD "Egg, chicken, …" (singular "egg" finds it), so `log_food`
  picked an OFF egg product (same 12.6 g/100 g). Light plural stemming in `foods/rank.ts` tokens would fix it.
- Plan `under_recovered` (logged events only) and training-state's GTG warning (also counts remaining prompts) can
  quote different percentages for the same session (67 % vs 81 % in the run). By design (R6), but confusing.
- `POST /v1/photos` upsert has no `user_id` guard in `ON CONFLICT` (the owner is checked just before; only a
  same-UUID race could matter).
- Access JWTs are not revoked server-side on sign-out (1 h TTL; there is no server sign-out endpoint).
- Sync accepts child rows that reference another user's parent ids (e.g. `gtg_sets.program_id`); inert because every
  read joins on the owner.
- Carried over from M9: UPC-E not expanded, accented names, no max `q` length, negative `protein_g` via sync.
