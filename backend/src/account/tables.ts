import { SYNC_TABLES } from '../db/sync-tables';

/**
 * Every D1 table that holds a user's rows, with the column that names the user. Account deletion empties each of
 * them, then deletes the `users` row. test/account-delete.test.ts reads the schema and fails when a table with a
 * `user_id` column is missing here, so a migration that adds a user-owned table must add it to this list.
 *
 * `exercises` and `foods` also hold global reference rows (user_id NULL): `user_id = ?` matches only the user's own.
 */
export const SERVER_ONLY_USER_TABLES = [
  'sessions', // refresh tokens of the app's sign-ins
  'api_keys', // MCP / access-key sign-in keys (hashes only)
  'recovery_snapshots', // nightly engine snapshots (src/cron/snapshots.ts)
  'hevy_exercise_map', // remembered Hevy name → exercise matches
  'import_jobs', // Hevy import previews waiting for a commit
  'strava_uploads', // the Strava upload outbox
  'strava_connections', // the cached Strava link status
  'sync_counters', // the user's server_seq counter
] as const;

/** Synced tables first, then the server-only ones. Order does not matter for correctness (one transaction). */
export const USER_OWNED_TABLES: readonly string[] = [...Object.keys(SYNC_TABLES), ...SERVER_ONLY_USER_TABLES];
