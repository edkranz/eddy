-- M3: recovery engine. See docs/superpowers/plans/00-contracts.md §4.

-- Synced. NULL value = use the reference value from `muscles`.
CREATE TABLE user_muscle_overrides (
  id TEXT PRIMARY KEY,
  muscle_id TEXT NOT NULL,
  tau_h REAL,
  capacity_c REAL,
  weekly_target_min REAL,
  weekly_target_max REAL,
  user_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_user_muscle_overrides_sync ON user_muscle_overrides(user_id, server_seq);

-- Not synced. Written nightly by the cron (src/cron/snapshots.ts). Input for self-calibration (spec §15).
CREATE TABLE recovery_snapshots (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id),
  at TEXT NOT NULL,
  params_version INTEGER NOT NULL,
  state TEXT NOT NULL
);
CREATE UNIQUE INDEX idx_recovery_snapshots_user_at ON recovery_snapshots(user_id, at);
