-- GTG days on Strava (#25 - GTG days on Strava): once a user's grease-the-groove day has ended (60 min after the latest
-- window end of the programs that ran), the 15-minute cron uploads every done set of that local day as one
-- WeightTraining activity. A separate outbox from strava_uploads, whose workout_id is NOT NULL UNIQUE: a GTG day has no
-- workout, and rebuilding that live table is riskier than a twin. Same columns and semantics as strava_uploads (0017,
-- 0019): a claim leases the row (next_attempt_at, claim_id), sent_at marks a send whose outcome is unknown,
-- strava_upload_id a file Strava is processing, sent_as the path. Server-only; account deletion empties it.
CREATE TABLE strava_gtg_uploads (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  gtg_day TEXT NOT NULL,                        -- the local day, YYYY-MM-DD in the user's settings time zone
  status TEXT NOT NULL CHECK (status IN ('pending', 'done', 'failed', 'skipped')),
  strava_activity_id TEXT,
  attempts INTEGER NOT NULL DEFAULT 0,
  next_attempt_at INTEGER,
  claim_id TEXT,
  sent_at INTEGER,
  dedupe_check TEXT,
  last_error TEXT,
  strava_upload_id TEXT,
  sent_as TEXT CHECK (sent_as IN ('file', 'manual')),
  file_error TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (user_id, gtg_day)
);
CREATE INDEX idx_strava_gtg_uploads_due ON strava_gtg_uploads(next_attempt_at) WHERE status = 'pending';
