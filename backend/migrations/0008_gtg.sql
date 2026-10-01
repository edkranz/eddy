-- M8: grease the groove
CREATE TABLE gtg_programs (
  id TEXT PRIMARY KEY,
  exercise_id TEXT NOT NULL,
  reps_per_set INTEGER NOT NULL,
  window_start TEXT NOT NULL,          -- 'HH:MM' local
  window_end TEXT NOT NULL,            -- 'HH:MM' local, must be > window_start (no midnight crossing)
  interval_min INTEGER NOT NULL,
  weekdays TEXT NOT NULL,              -- JSON [1..7], ISO (1 = Monday)
  active INTEGER NOT NULL DEFAULT 1,
  current_max INTEGER,
  max_tested_at TEXT,
  user_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_gtg_programs_sync ON gtg_programs(user_id, server_seq);

CREATE TABLE gtg_sets (
  id TEXT PRIMARY KEY,
  program_id TEXT NOT NULL,
  exercise_id TEXT NOT NULL,
  reps INTEGER NOT NULL,
  status TEXT NOT NULL,                -- done | skipped
  at TEXT NOT NULL,
  user_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_gtg_sets_sync ON gtg_sets(user_id, server_seq);
CREATE INDEX idx_gtg_sets_at ON gtg_sets(user_id, at);
