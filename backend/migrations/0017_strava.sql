-- Push finished workouts to Strava through the Strava gateway (strava.eddy.au). Server-only tables: never synced,
-- every query is scoped by user_id. The gateway holds the Strava tokens; Eddy keeps no Strava credential.

-- The user's Strava link as last seen at the gateway (GET /v1/link), so a sync push can decide whether to queue an
-- upload without calling the gateway. A row exists only while the gateway reported the user as connected.
CREATE TABLE strava_connections (
  user_id TEXT PRIMARY KEY,
  athlete_id TEXT NOT NULL,
  athlete_name TEXT,
  scopes TEXT NOT NULL,                         -- comma-separated scopes the athlete granted
  connected_at TEXT NOT NULL,                   -- ISO; only workouts that end after this are uploaded (no backfill)
  needs_reconnect TEXT,                         -- NULL, or why uploads stopped: 'not_connected' | 'insufficient_scope'
  checked_at INTEGER NOT NULL,                  -- epoch ms of the last gateway check (status cache)
  updated_at TEXT NOT NULL
);

-- One row per workout that was considered for Strava: the upload outbox and its outcome. workout_id is unique, so a
-- workout is queued at most once. A claim moves next_attempt_at forward (a lease) and stamps claim_id; the write that
-- precedes each create is conditional on claim_id, so a worker whose lease ran out never sends a row another took.
-- Strava's createActivity has no idempotency key: sent_at marks a create whose outcome is unknown (network error,
-- timeout, 5xx, or a worker cut off mid-send), and the next attempt first looks for the activity on Strava.
CREATE TABLE strava_uploads (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  workout_id TEXT NOT NULL UNIQUE,
  status TEXT NOT NULL CHECK (status IN ('pending', 'done', 'failed', 'skipped')),
  strava_activity_id TEXT,
  attempts INTEGER NOT NULL DEFAULT 0,
  next_attempt_at INTEGER,                      -- epoch ms; set while pending
  claim_id TEXT,                                -- the worker that holds the lease
  sent_at INTEGER,                              -- epoch ms of a create that may have reached Strava; NULL once it is known not to have
  dedupe_check TEXT,                            -- the duplicate check before a re-send: 'matched' | 'not_found' | 'no_read_scope' | 'unavailable'
  last_error TEXT,                              -- failure or skip reason (no tokens)
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_strava_uploads_user ON strava_uploads(user_id, status);
CREATE INDEX idx_strava_uploads_due ON strava_uploads(next_attempt_at) WHERE status = 'pending';
