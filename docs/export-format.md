# Eddy export format (`eddy-export`, version 1)

Settings › Account › **Export data** in the app downloads one JSON file, `eddy-export-YYYY-MM-DD.json`, with
everything the account holds. **Import data** merges such a file into the signed-in account. The same document is
available over the API:

| Endpoint | Contract |
|---|---|
| `GET /v1/account/export` | 200, `application/json`, `Content-Disposition: attachment; filename="eddy-export-YYYY-MM-DD.json"` (UTC date) |
| `POST /v1/account/import` | Body: an export document. 200 with an import summary (below). At most 1,000 rows and 8 MB per request |
| `DELETE /v1/account` | Body `{"confirm":"DELETE"}`. 200 `{ deleted, strava, oauth_grants_revoked, photos_deleted }`. Permanent |

All three need the app's bearer token (`Authorization: Bearer <access token>`). They are not MCP tools.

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
  "food_logs": [], "saved_meals": [],
  "hevy_exercise_map": [ { "hevy_name": "Bench Press (Barbell)", "exercise_id": "barbell-bench-press" } ]
}
```

- The keys always appear in this order. Each row section is named after its table and holds the account's **live**
  rows (deleted rows are left out), oldest write first.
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
- `exercises` and `foods` hold only the user's custom exercises and foods, not the reference library.
- `progress_photos` lists photo metadata (`id`, `pose`, `at`). The images are not in the file, and an import skips
  this section.

**Not exported:** API key hashes, sessions and refresh tokens, MCP OAuth grants and tokens (Eddy holds no Strava
tokens; the Strava gateway does), the Strava connection and upload log, the nightly recovery snapshots (derived from
the rows above, recomputed by the server), Hevy import previews, `activities.duplicate_of` (recomputed on import),
and photo storage paths.

## Import

`POST /v1/account/import` merges the document into the signed-in account:

- **Validation.** `format` must be `eddy-export` and `version` 1 (another version: `400 unsupported_version`). Each
  section must be an array of objects with a string `id` and `updated_at`; anything else is `400 bad_request` and
  nothing is imported. Over 1,000 rows (settings and Hevy matches count) or 8 MB is `413 too_large`.
- **Rows go through the sync push** (`applyChanges`, contracts §5), so they get the same per-row checks (UUID ids,
  valid routine and plan docs, enums, natural keys) and fresh `server_seq`s: every device pulls them on its next sync.
  `user_id`, `server_seq` and `deleted_at` in the file are ignored; imported rows are live.
- **Merge by `updated_at`.** A row the account does not have is added with its id, `created_at` and `updated_at`. A
  row the account has is replaced only when the file's `updated_at` is newer; the same or an older one is skipped
  (the account's copy wins ties). Importing the same file twice therefore writes nothing the second time.
- **Settings** replace the account's settings when any value differs (an import is an explicit restore; a new
  account's default settings are always newer than the file). They are written with the time of the import as
  `updated_at`. Equal settings are skipped.
- **Ids of another account.** A row whose id belongs to another account is rejected
  (`id_used_by_another_account`) and the other account's row is never read back or changed. Ids are never
  regenerated: rows refer to each other by id (also inside routine and plan docs and saved meals), so a renamed row
  would break those links. To move data between two live accounts, delete the old one first.
- **Hevy matches** the account lacks are added; a Hevy name the account already matched keeps its match.
- **Sections** are applied in dependency order: custom exercises and foods, folders and routines, workouts and their
  exercises and sets, …, activities before planned workouts.

Response:

```json
{
  "sections": {
    "settings": { "received": 1, "applied": 1, "skipped": 0, "rejected": 0 },
    "workouts": { "received": 412, "applied": 410, "skipped": 2, "rejected": 0 }
  },
  "totals": { "received": 413, "applied": 411, "skipped": 2, "rejected": 0 },
  "errors": [ { "section": "routines", "id": "0199…", "reason": "invalid_doc" } ],
  "errors_truncated": false
}
```

`errors` lists at most 100 rejected rows; the counts are always complete.

**Large files.** One request takes at most 1,000 rows. A bigger export is sent in parts, each a valid document
(`format`, `version`, and a slice of the sections, in the order above; `settings` in the first part). The app does
this itself and adds up the summaries. Splitting a section across parts is fine: rows are independent once the rows
they refer to exist, and the section order keeps referenced rows in earlier parts.

### Round trip

Export → delete the account → sign in again (a new account) → import → export gives the same document except:
`exported_at`, `user` (the new account's id and creation time), `settings.created_at` and `settings.updated_at`
(the new account's settings row), the order of rows within a section (by write order), and `progress_photos`
(not imported). `backend/test/account-data.test.ts` checks this.

## Limits and cost

- **Export** streams the document: each table is read in pages of 2,000 rows on its `(user_id, server_seq)` index and
  written out before the next page is read, so the Worker holds one page at a time (memory stays flat for years of
  history). A heavy account (about 50,000 rows, 15 MB) is about 45 D1 queries and some hundreds of milliseconds of
  CPU, well inside the paid plan's 30 s. On the Workers Free plan (10 ms CPU per request), a very large export may
  be cut off; the app then shows an error rather than a partial file (a cut-off body is not valid JSON). The export
  is not a snapshot: a sync that lands while it streams may or may not be in it.
- **Import** caps a request at 1,000 rows: at most two sync pushes of 500 rows, a few dozen D1 queries.
- **Deletion** is one D1 batch (one transaction). Deleted rows count towards D1's daily rows-written allowance.

## Account deletion

`DELETE /v1/account` with `{"confirm":"DELETE"}`:

1. Unlinks Strava at the gateway (`DELETE /v1/link`; the gateway deauthorises Eddy at Strava when no other client
   links the athlete). Best effort: if the gateway is down the deletion goes on, and the log line holds only the
   step, an error code and the user id.
2. Revokes every MCP OAuth grant of the user (and with it their access and refresh tokens) in Workers KV.
3. Deletes the user's progress photos from R2 (when R2 is bound).
4. Deletes every row of the user in every user-owned table, then the `users` row, in one D1 transaction
   (`backend/src/account/tables.ts`; `backend/test/account-delete.test.ts` fails when a table with a `user_id`
   column is missing from that list).

Afterwards every credential of the account is refused: access tokens (the API checks their session on every
request), refresh tokens, API keys (REST sign-in and `/mcp`) and leftover OAuth tokens (`/mcp` checks the user).

**Sign in with Apple:** Eddy stores only the Apple user id (`sub`) and the email Apple shared. It never exchanges an
authorization code, so it holds no Apple refresh or access token, and there is nothing to revoke through Apple's
`/auth/revoke`. If Eddy ever stores Apple tokens, account deletion must revoke them.
