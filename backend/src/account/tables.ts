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
  'strava_gtg_uploads', // the Strava outbox for GTG days
  'strava_connections', // the cached Strava link status
  'sync_counters', // the user's server_seq counter
  'import_followups', // duplicate rule and run matching an account import left for later (account/followups.ts)
  'weekly_schedule_slots', // the coach's weekly schedule (shared/coach.ts); in the account export
  'limitations', // what the athlete is working around; in the account export
  'coach_tasks', // what the coach has to do later; in the account export
  'bug_reports', // bug reports and their GitHub issue numbers (bug-reports/service.ts); the issues on GitHub stay
] as const;

/**
 * Sessions and API keys first, so the transaction revokes access before it deletes the data (one transaction either
 * way; the order reads as the intent). Then the synced tables and the other server-only ones.
 */
export const USER_OWNED_TABLES: readonly string[] = [
  'sessions', 'api_keys', ...Object.keys(SYNC_TABLES), ...SERVER_ONLY_USER_TABLES.filter((t) => t !== 'sessions' && t !== 'api_keys'),
];

/**
 * Tables with a `user_id` column that account deletion keeps: `account_purges` holds the deletion's own unfinished
 * steps outside D1 (account/purges.ts), keyed by the deleted account's id and nothing else.
 */
export const RETAINED_AFTER_DELETION = ['account_purges'] as const;
