-- Account deletion and import upkeep (docs/export-format.md). Server-only tables: never synced.

-- Steps of an account deletion outside D1 that have not finished yet: the Strava unlink at the gateway, the MCP OAuth
-- grants in Workers KV and the progress photos in R2. Written in the same D1 transaction that deletes the account, so
-- a step that fails (or a Worker cut off mid-deletion) is retried by the 15-minute cron (src/account/purges.ts) until
-- it succeeds. Holds only the deleted account's id and the step: no personal data. Deliberately NOT emptied by account
-- deletion (src/account/tables.ts RETAINED_AFTER_DELETION).
CREATE TABLE account_purges (
  user_id TEXT NOT NULL,
  step TEXT NOT NULL CHECK (step IN ('strava', 'oauth', 'photos')),
  attempts INTEGER NOT NULL DEFAULT 0,
  next_attempt_at INTEGER NOT NULL,             -- epoch ms
  created_at TEXT NOT NULL,
  PRIMARY KEY (user_id, step)
);
CREATE INDEX idx_account_purges_due ON account_purges(next_attempt_at);

-- Work an account import leaves for later (src/account/followups.ts): the activity duplicate rule and run matching
-- over the time range the imported rows cover, [from_ms, to_ms]. An import request only widens the range; the app's
-- POST /v1/account/import/finish and the 15-minute cron walk it a bounded window at a time (from_ms moves forward)
-- and delete the row once it is covered.
CREATE TABLE import_followups (
  user_id TEXT PRIMARY KEY,
  from_ms INTEGER NOT NULL,
  to_ms INTEGER NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_import_followups_updated ON import_followups(updated_at);

-- Account deletion deletes sessions and Hevy import previews by user; without these indexes each is a full table scan.
CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id);
CREATE INDEX IF NOT EXISTS idx_import_jobs_user ON import_jobs(user_id);
