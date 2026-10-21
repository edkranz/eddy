# Eddy export format (`eddy-export`, version 1)

Settings › Account › **Export data** in the app saves one JSON file, `eddy-export-YYYY-MM-DD.json` (the date in the
user's time zone), with everything the account holds. **Import data** merges such a file into the signed-in account.
The same document is available over the API:

| Endpoint | Contract |
|---|---|
| `GET /v1/account/export?contract=2` | 200 `{"document": {format, version, exported_at, user, settings}, "next": cursor}`: the header and the first page cursor ([Export](#export)). `contract` is the app's export contract (absent: 1); 400 when it is not a positive integer |
| `GET /v1/account/export?cursor=…` | 200 `{"section": name \| null, "rows": [...], "next": cursor \| null}`: one page. 400 for a cursor the server did not write |
| `POST /v1/account/import` | Body: one part of an export document. 200 with an import summary ([Import](#import)). At most 500 rows (200 of `routines` or `planned_workouts`) and 2 MB per request |
| `POST /v1/account/import/finish` | 200 `{"done": bool}`: works through what imports left for later; call until `done` ([Deferred work](#deferred-work)) |
| `DELETE /v1/account` | Body `{"confirm":"DELETE"}`. 200 with what happened outside the database ([Account deletion](#account-deletion)). Permanent |

All of them need the app's bearer token (`Authorization: Bearer <access token>`), answer `Cache-Control: no-store`,
and are not MCP tools. `GET /v1/me` answers 401 once the account is gone; the app uses it to settle a deletion whose
answer it never got.

The format name, version, section order and import limits are exported to
`ios/EddyTests/Fixtures/account-export.json` by `pnpm -C backend sync-tables:export`
(`backend/src/account/format.ts` `accountExportContract`). A backend test fails when that file is stale, and the iOS
`AccountDataTests` check the app's constants against it.

## Document

```json
{
  "format": "eddy-export",
  "version": 1,
  "exported_at": "2026-10-09T08:00:00.000Z",
  "user": { "id": "0199…", "email": null, "created_at": "2026-09-30T…" },
  "settings": { "units": "metric", "timezone": "Australia/Sydney", "...": "...", "created_at": "…", "updated_at": "…" },
  "equipment_profiles": [ { "id": "0199…", "name": "Gym", "...": "...", "created_at": "…", "updated_at": "…" } ],
  "exercises": [], "foods": [], "routine_folders": [], "routines": [], "workouts": [], "workout_exercises": [],
  "sets": [], "body_measurements": [], "progress_photos": [], "user_muscle_overrides": [], "user_skill_goals": [],
  "skill_measurements": [], "activities": [], "planned_workouts": [], "gtg_programs": [], "gtg_sets": [],
  "food_logs": [], "saved_meals": [], "user_exercise_settings": [],
  "hevy_exercise_map": [ { "hevy_name": "Bench Press (Barbell)", "exercise_id": "barbell-bench-press-medium-grip" } ],
  "weekly_schedule_slots": [], "limitations": [], "coach_tasks": []
}
```

- The keys always appear in this order. Each row section is named after its table and holds the account's **live**
  rows (deleted rows are left out), oldest write first. There is a section for every synced table
  (`backend/test/sync-contract.test.ts` checks it); `user_settings` is the `settings` object.
- A row's fields are its table's sync columns (the same names and types as `POST /v1/sync`, see
  `backend/src/db/sync-tables.ts` and `docs/superpowers/plans/00-contracts.md`) plus `created_at` and `updated_at`.
  Every field is present (`null` when empty). JSON columns are JSON values (`doc`, `equipment`, `muscles`, `items`,
  `servings`, `meta`, …); boolean columns are `true`/`false`; times are ISO-8601 UTC instants; weights are kg,
  lengths cm or m (as named). `user_id`, `server_seq` and `deleted_at` are not included.
- Ids are the app's client-generated UUIDv7s, so rows keep their ids across an export and an import, and rows refer
  to each other by id (`sets.workout_exercise_id`, `workout_exercises.workout_id`, `routines.folder_id`,
  `food_logs.food_id`, …). `exercise_id` values that are not UUIDs are Eddy's reference exercises (the same on every
  account).
- `settings` is the account's settings row without its `id` (which is the account id).
- `weekly_schedule_slots`, `limitations` and `coach_tasks` are the coach's records (contracts §21). They are not synced
  tables: a row has its table's columns (less `user_id`) and `created_at` and `updated_at`, JSON columns (`run`,
  `muscle_ids`, `exercise_ids`) are JSON values, and the sections are paged by `id`. An import adds a row the account
  lacks, replaces one only when the file's `updated_at` is newer, and refuses an id of another account.
- `exercises` and `foods` hold only the user's custom exercises and foods, not the reference library.
- `progress_photos` lists photo metadata (`id`, `pose`, `at`). The images are not in the file, and an import skips
  this section.

**Not exported:** API key hashes, sessions and refresh tokens, MCP OAuth grants and tokens (Eddy holds no Strava
tokens; the Strava gateway does), the Strava connection and upload log, the nightly recovery snapshots (derived from
the rows above, recomputed by the server), Hevy import previews, `activities.duplicate_of` (recomputed after an
import) and photo storage paths.

## Export

The export is read a page per request, so no request reads, encodes or holds more than one page of rows: about 3 µs
of CPU per row was measured, so a heavy account's history in one response would pass the Workers Free plan's 10 ms of
CPU per request, and in time its 50 D1 queries.

1. `GET /v1/account/export?contract=2` returns `{"document": {…}, "next": "<cursor>"}`: the document's header keys
   (`format` to `settings`) and a cursor. One D1 query (the user, the settings row and the account's sync counter, in
   one batch). `contract` says which sections the client knows (see [Export contracts](#export-contracts)).
2. `GET /v1/account/export?cursor=<next>` returns `{"section": "<name>", "rows": [ … ], "next": "<cursor>" | null}`:
   up to 1,000 rows of one section (200 of `routines` and `planned_workouts`, whose docs are larger), in document
   form. A section with no rows has no page: the server passes over empty sections within the request (one indexed
   query each). `section` is `null` with no rows when nothing is left.
3. The client writes the header, then each page's rows into its section in the order above (a section no page names
   is empty), until `next` is `null`.

The cursor is opaque (base64url JSON: the contract, the section, the last row read, and the snapshot bound). Pages read rows on the
`(user_id, server_seq)` index with `deleted_at IS NULL` and `server_seq ≤` the account's sync counter when the export
began. So the export never holds a row twice: a row rewritten while the export runs gets a new `server_seq` past the
bound and is not read again (and, if its page had not been read yet, it is in the next export instead). Rows written
after the export began are not in it. The Hevy matches (not a synced table) are paged by name.

Both bodies keep their payload last (`document`, then `rows`), so the app copies the header and each page's rows into
the file as sent, byte for byte, and never holds more than a page in memory or parses and writes the rows out again.
It assembles the file off the main thread and deletes it if any page fails or is cut off: never a file that misses
rows.

### Export contracts

An app writes the file in the section order it knows and refuses a page of a section it does not know (rather than
write a file it cannot describe). So the first request names the client's **export contract**, and the export holds
only the sections that contract knows. The contract rides in the cursor; page requests do not repeat it.

| `contract` | Sections |
|---|---|
| 1 (or absent: apps from before contracts) | `equipment_profiles` to `saved_meals`, then `hevy_exercise_map` |
| 2 (the current app) | All of the sections above: adds `user_exercise_settings`, `weekly_schedule_slots`, `limitations` and `coach_tasks` |

A higher contract than the server knows gets every section. The document `version` stays 1: a file from any contract
is a valid version 1 document, and an import accepts any subset of the sections. The current contract is
`export_contract` in `ios/EddyTests/Fixtures/account-export.json`.

## Import

`POST /v1/account/import` merges one part of a document into the signed-in account:

- **Validation.** `format` must be `eddy-export` and `version` 1 (another version: `400 unsupported_version`). A
  top-level key this version does not define is `400 bad_request` (the message names it) rather than skipped, so a
  typo never loses a section silently; the app refuses such a file before sending it. Each section must be an array
  of objects with a string `id` and `updated_at`; anything else is `400 bad_request` and nothing is imported.
- **Limits.** At most 500 rows per request (settings and Hevy matches count) and at most 200 rows of `routines` or of
  `planned_workouts` (their docs are validated row by row): more is `413 too_large`. A body over 2 MB is
  `413 too_large` before it is read.
- **Rows go through the sync push** (`applyChanges`, contracts §5) in its import mode, so they get the same per-row
  checks (UUID ids, valid routine and plan docs, enums, natural keys, plan rules) and fresh `server_seq`s: every device
  pulls them on its next sync. `user_id`, `server_seq` and `deleted_at` in the file are ignored; imported rows are live.
- **Merge by `updated_at`.** A row the account does not have is added with its id, `created_at` and `updated_at`. A
  row the account has is replaced only when the file's `updated_at` is newer; the same or an older one is skipped
  (the account's copy wins ties). Importing the same file twice therefore writes nothing the second time.
- **Older files.** A `gtg_programs` row without `max_test_interval_days` (an export from before it existed) imports
  with 14, the column's default.
- **Settings** replace the account's settings when any value differs (an import is an explicit restore; a new
  account's default settings are always newer than the file). They are written with the time of the import as
  `updated_at`. Equal settings are skipped.
- **Ids that are not the account's.** A row whose id belongs to another account is rejected
  (`id_used_by_another_account`), and one whose id is a reference library row (a global exercise or food) is rejected
  as `id_used_by_reference_data`; the other row is never read back or changed. Ids are never regenerated: rows refer
  to each other by id (also inside routine and plan docs and saved meals), so a renamed row would break those links.
  To move data between two live accounts, delete the old one first.
- **Unique values.** A workout whose `external_ref` (a Hevy workout id) another workout of the account already has,
  or that an earlier row of the same part claims, is rejected as `duplicate: external_ref already used by <id>`.
- **Hevy matches** the account lacks are added; a Hevy name the account already matched keeps its match. A match
  must name an exercise the account can see (a reference exercise, or a custom exercise of the account, imported
  earlier in the same file or already there); otherwise it is rejected as `unknown_exercise`.
- **Sections** are applied in dependency order: custom exercises and foods, folders and routines, workouts and their
  exercises and sets, …, activities before planned workouts, Hevy matches last.

### Import mode

The import mode of the sync push (`backend/src/sync/service.ts` `ApplyOptions`) keeps every rule above and makes a
request's cost independent of what the rows hold:

- **Bulk lookups.** Existing ids, natural keys (`activities.hk_uuid`, and `gtg_sets`' program and prompt, a two-column
  key) and unique columns are each read with one query per section, the values passed as one JSON parameter.
- **No GTG prompt race checks.** A sync push checks a new GTG answer against other answers to the same prompt before
  and after the write (two devices answering one prompt). An export is one account's consistent state, so an import
  skips both; the prompt natural key is still checked.
- **Bounded retry.** A database error in a write batch (for example a required field left out of a hand-made file)
  fails the whole batch; the sync push then retries row by row to find the bad row. An import retries at most 10 rows
  and reports the rest as `not_written` (importing the file again retries them).
- **Deferred work.** The activity duplicate rule and run matching do not run in the request; see below.

Measured: a part of 500 GTG sets costs 5 D1 queries (3 when imported again), a part of 300 runs and 200 run plans on
200 dates 9 (`backend/test/account-data.test.ts`), and about 4 ms of CPU each (500 sets, GTG sets or activities, or
200 routines or plans with six-exercise docs: JSON parse, checks and statements). The sync push's per-row prompt checks
and per-date run matching would have cost about 1,500 and several hundred queries.

Response:

```json
{
  "sections": {
    "settings": { "received": 1, "applied": 1, "skipped": 0, "rejected": 0 },
    "workouts": { "received": 412, "applied": 410, "skipped": 2, "rejected": 0 }
  },
  "totals": { "received": 413, "applied": 411, "skipped": 2, "rejected": 0 },
  "errors": [ { "section": "routines", "id": "0199…", "reason": "invalid_doc" } ],
  "errors_truncated": false,
  "followups": true
}
```

`errors` lists at most 100 rejected rows; the counts are always complete. `followups` is true when the part wrote
activities, workouts or plans, which leaves deferred work.

**Large files.** A bigger export is sent in parts, each a valid document (`format`, `version`, `exported_at`, and a
slice of the sections, in the order above; `settings` in the first part) within the limits above. The app does this
itself (off the main thread), splits a part again if it is over 2 MB, and adds up the summaries. Splitting a section
across parts is fine: rows are independent once the rows they refer to exist, and the section order keeps referenced
rows in earlier parts.

### Deferred work

After a sync push, the server re-applies the activity duplicate rule (an Apple Watch run and the same run from
another source: one is hidden) and run matching (a planned run is done when a run is logged on its date) around the
rows it wrote. For an import part that would mean loading every activity and workout of years of history at once and
1–3 queries per plan date. An import instead records the time range its rows cover (`import_followups`, in the same
transaction as the rows), and the work is done later, a week of that range at a time:

- The app calls `POST /v1/account/import/finish` after the last part, until it answers `{"done": true}`. Each call
  spends at most 40 D1 queries and works through as many weeks as fit (a week with runs planned on every day costs up
  to 27, a week without plans 3–4); weeks without activities, workouts or run plans are skipped.
- The 15-minute cron does the same for one account per run (30 queries), so the work finishes even if the app never
  calls it.
- Every step can run again safely: two runs at once, a run cut off part-way, or a later import widening the range only
  repeat work.

Until then, imported activities show as not duplicates and run plans keep the match the file gave them.

### Round trip

Export → delete the account → sign in again (a new account) → import → export gives the same document except:
`exported_at`, `user` (the new account's id and creation time), `settings.created_at` and `settings.updated_at`
(the new account's settings row), the order of rows within a section (by write order), and `progress_photos`
(not imported). `backend/test/account-data.test.ts` checks this.

## Account deletion

`DELETE /v1/account` with `{"confirm":"DELETE"}`:

1. **One D1 transaction** revokes access and deletes the data: the user's sessions and API keys first, then every row
   of the user in every user-owned table (`backend/src/account/tables.ts`; `backend/test/account-delete.test.ts`
   fails when a table with a `user_id` column is missing from that list), then the `users` row. In the same
   transaction it records the three steps outside the database as pending (`account_purges`: the account id and the
   step, nothing else). Either all of that happens or none of it does. Deleted rows count towards D1's daily
   rows-written allowance.
2. **The steps outside the database** run, and each one that finishes removes its record:
   - Strava: unlinks the athlete at the gateway (`DELETE /v1/link`; the gateway deauthorises Eddy at Strava when no
     other client links the athlete);
   - MCP OAuth: revokes every grant of the user (and with it their access and refresh tokens) in Workers KV;
   - photos: deletes the user's progress photos from R2 (when R2 is bound).

   A step that fails keeps its record, and the 15-minute cron retries it (15 minutes later, then doubling, at most a
   day apart) until it succeeds. Log lines hold only the step, an error code and the account id.

Response:

```json
{
  "deleted": true,
  "strava": "unlinked",
  "oauth_grants": "revoked",
  "oauth_grants_revoked": 1,
  "photos": "deleted",
  "photos_deleted": 12,
  "retrying": []
}
```

`strava` is `unlinked`, `not_linked` (the gateway had no link), `unavailable` (no gateway key on this server) or
`failed`; `oauth_grants` is `revoked` or `failed`; `photos` is `deleted`, `unavailable` (R2 not bound) or `failed`.
`retrying` lists the failed steps, which the server finishes in the background.

Afterwards every credential of the account is refused: refresh tokens and API keys (looked up in D1) at once; access
tokens within a minute (the API checks their session, and a session it confirmed is remembered for up to a minute
per Worker instance); leftover OAuth tokens within a minute even while their grant is still in KV (`/mcp` checks that
the user exists, remembered the same way). In that minute no request can write for the account: every write reserves
its `server_seq` in the same transaction, and that reservation fails once the user is gone, which rolls the write
back; photo uploads check the account before storing anything.

**The app** stops syncing and uploading photos before it sends the request, and marks the deletion as pending on the
iPhone. When the server confirms, it wipes the iPhone's copy of the account and returns to sign-in. When the request
may have reached the server but no answer came back, it says it could not confirm the deletion and offers a retry; a
retry, or the check the app makes at its next launch or refresh while the mark is set (`GET /v1/me`), that finds the
session gone means the account was deleted, and the iPhone is wiped.

**Sign in with Apple:** Eddy stores only the Apple user id (`sub`) and the email Apple shared. It never exchanges an
authorization code, so it holds no Apple refresh or access token, and there is nothing to revoke through Apple's
`/auth/revoke`. If Eddy ever stores Apple tokens, account deletion must revoke them. Signing in with the same Apple
ID after a deletion creates a new, empty account.
