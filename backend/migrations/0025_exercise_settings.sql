-- Backlog batch (#38 - Per-exercise rules, #39 - Avoid and prefer, #16 - Max test reminders for lifts): one synced row
-- per user and exercise holding the athlete's rules for it, so the coach states them as data instead of coach_notes
-- prose. NULL in reps_min, reps_max, load_increment_kg, preference, max_test_interval_days and reason = no rule.
-- ignore_next_target and suppress_warnings are the coach's switches: `reason` (at most 300 characters) is required
-- whenever either is set, checked by the sync validator (shared/exercise-settings.ts), not here.
-- Uniqueness is among live rows: a deleted row (a tombstone the phone has to pull) must not block a new row for the
-- same exercise, the same as idx_gtg_sets_prompt.
CREATE TABLE user_exercise_settings (
  id TEXT PRIMARY KEY,
  exercise_id TEXT NOT NULL,
  reps_min INTEGER,
  reps_max INTEGER,
  load_increment_kg REAL,
  ignore_next_target INTEGER NOT NULL DEFAULT 0,
  suppress_warnings TEXT NOT NULL DEFAULT '[]',
  preference TEXT CHECK (preference IN ('avoid', 'prefer')),
  max_test_interval_days INTEGER,
  reason TEXT,
  user_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_user_exercise_settings_sync ON user_exercise_settings(user_id, server_seq);
CREATE UNIQUE INDEX idx_user_exercise_settings_exercise ON user_exercise_settings(user_id, exercise_id) WHERE deleted_at IS NULL;
