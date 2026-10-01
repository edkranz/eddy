-- M5: skill trees. Reference tables (seeded by data/, not synced) and user tables (synced).

CREATE TABLE skills (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  kind TEXT NOT NULL,                        -- strength|flexibility
  straight_arm INTEGER NOT NULL DEFAULT 0,
  description TEXT NOT NULL,
  ref_version INTEGER NOT NULL
);

CREATE TABLE skill_steps (
  id TEXT PRIMARY KEY,
  skill_id TEXT NOT NULL,
  sort INTEGER NOT NULL,
  exercise_id TEXT,
  name TEXT NOT NULL,
  criterion TEXT NOT NULL,                   -- JSON, see backend/src/shared/skills.ts Criterion
  ref_version INTEGER NOT NULL
);
CREATE INDEX idx_skill_steps_skill ON skill_steps(skill_id, sort);
CREATE INDEX idx_skill_steps_version ON skill_steps(ref_version);

CREATE TABLE skill_step_prereqs (
  step_id TEXT NOT NULL,
  requires_step_id TEXT NOT NULL,
  PRIMARY KEY (step_id, requires_step_id)
);

CREATE TABLE user_skill_goals (
  id TEXT PRIMARY KEY,
  skill_id TEXT NOT NULL,
  current_step_id TEXT,
  active INTEGER NOT NULL DEFAULT 1,
  started_at TEXT NOT NULL,
  step_history TEXT NOT NULL DEFAULT '[]',   -- JSON [{ "step_id": "...", "at": "<iso>" }], appended on every step change
  user_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_user_skill_goals_sync ON user_skill_goals(user_id, server_seq);

CREATE TABLE skill_measurements (
  id TEXT PRIMARY KEY,
  skill_id TEXT NOT NULL,
  step_id TEXT,
  metric TEXT NOT NULL,
  value REAL NOT NULL,
  unit TEXT NOT NULL,                        -- cm|deg|s
  at TEXT NOT NULL,
  user_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_skill_measurements_sync ON skill_measurements(user_id, server_seq);
CREATE INDEX idx_skill_measurements_skill ON skill_measurements(user_id, skill_id, at);
