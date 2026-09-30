-- Eddy M1 core schema. Owned by milestone 1 (see docs/superpowers/plans/00-contracts.md §4).
-- Synced tables carry the standard sync columns: user_id, created_at, updated_at, deleted_at, server_seq.

CREATE TABLE users (id TEXT PRIMARY KEY, apple_sub TEXT NOT NULL UNIQUE, email TEXT, created_at TEXT NOT NULL);
CREATE TABLE sessions (id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id), refresh_hash TEXT NOT NULL UNIQUE,
  created_at TEXT NOT NULL, expires_at TEXT NOT NULL, revoked_at TEXT);
CREATE TABLE sync_counters (user_id TEXT PRIMARY KEY, value INTEGER NOT NULL);
CREATE TABLE reference_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);

CREATE TABLE muscles (id TEXT PRIMARY KEY, name TEXT NOT NULL, region TEXT NOT NULL,
  musclemap_ids TEXT NOT NULL, tau_h REAL NOT NULL, capacity_c REAL NOT NULL,
  weekly_target_min REAL NOT NULL, weekly_target_max REAL NOT NULL, ref_version INTEGER NOT NULL);

CREATE TABLE exercises (id TEXT PRIMARY KEY, user_id TEXT,
  name TEXT NOT NULL, source TEXT NOT NULL,
  category TEXT NOT NULL,
  equipment TEXT NOT NULL, mechanic TEXT, force TEXT, level TEXT, instructions TEXT NOT NULL,
  tracking_type TEXT NOT NULL,
  bw_factor REAL, eccentric_heavy INTEGER NOT NULL DEFAULT 0, straight_arm INTEGER NOT NULL DEFAULT 0,
  muscles TEXT NOT NULL, media TEXT NOT NULL, aliases TEXT NOT NULL, ref_version INTEGER,
  created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_exercises_sync ON exercises(user_id, server_seq);

CREATE TABLE user_settings (id TEXT PRIMARY KEY,
  units TEXT NOT NULL DEFAULT 'metric', timezone TEXT NOT NULL DEFAULT 'Australia/Sydney',
  sex TEXT, birth_year INTEGER, training_status TEXT NOT NULL DEFAULT 'trained',
  preferred_training_time TEXT NOT NULL DEFAULT '07:00', hr_rest REAL, hr_max REAL,
  protein_g_per_kg REAL NOT NULL DEFAULT 1.6, bar_kg REAL NOT NULL DEFAULT 20,
  plates TEXT NOT NULL,
  bands TEXT NOT NULL,
  default_rest_s INTEGER NOT NULL DEFAULT 120, preferences TEXT NOT NULL,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_user_settings_sync ON user_settings(user_id, server_seq);

CREATE TABLE equipment_profiles (id TEXT PRIMARY KEY, name TEXT NOT NULL, equipment TEXT NOT NULL,
  default_weekdays TEXT NOT NULL, sort INTEGER NOT NULL DEFAULT 0,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_equipment_profiles_sync ON equipment_profiles(user_id, server_seq);

CREATE TABLE routine_folders (id TEXT PRIMARY KEY, name TEXT NOT NULL, sort INTEGER NOT NULL DEFAULT 0,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_routine_folders_sync ON routine_folders(user_id, server_seq);

CREATE TABLE routines (id TEXT PRIMARY KEY, folder_id TEXT, name TEXT NOT NULL, notes TEXT, doc TEXT NOT NULL,
  sort INTEGER NOT NULL DEFAULT 0,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_routines_sync ON routines(user_id, server_seq);

CREATE TABLE workouts (id TEXT PRIMARY KEY, name TEXT NOT NULL, started_at TEXT NOT NULL, ended_at TEXT,
  routine_id TEXT, planned_workout_id TEXT, equipment_profile_id TEXT, source TEXT NOT NULL DEFAULT 'app',
  notes TEXT, external_ref TEXT,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_workouts_sync ON workouts(user_id, server_seq);
CREATE UNIQUE INDEX idx_workouts_external ON workouts(user_id, external_ref) WHERE external_ref IS NOT NULL;
CREATE INDEX idx_workouts_started ON workouts(user_id, started_at);

CREATE TABLE workout_exercises (id TEXT PRIMARY KEY, workout_id TEXT NOT NULL, exercise_id TEXT NOT NULL,
  sort INTEGER NOT NULL, superset TEXT, notes TEXT,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_workout_exercises_sync ON workout_exercises(user_id, server_seq);
CREATE INDEX idx_wex_workout ON workout_exercises(workout_id);

CREATE TABLE sets (id TEXT PRIMARY KEY, workout_exercise_id TEXT NOT NULL, sort INTEGER NOT NULL,
  type TEXT NOT NULL,
  side TEXT,
  weight_kg REAL, added_kg REAL, assist_kg REAL, reps INTEGER, hold_s REAL, duration_s REAL, distance_m REAL,
  rir INTEGER, rir_estimated INTEGER NOT NULL DEFAULT 0, completed_at TEXT, is_max_test INTEGER NOT NULL DEFAULT 0,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_sets_sync ON sets(user_id, server_seq);
CREATE INDEX idx_sets_wex ON sets(workout_exercise_id);

CREATE TABLE hevy_exercise_map (user_id TEXT NOT NULL, hevy_name TEXT NOT NULL, exercise_id TEXT NOT NULL,
  PRIMARY KEY (user_id, hevy_name));
CREATE TABLE import_jobs (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, payload TEXT NOT NULL, created_at TEXT NOT NULL);
