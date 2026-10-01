CREATE TABLE planned_workouts (
  id TEXT PRIMARY KEY,
  date TEXT NOT NULL,                        -- local date YYYY-MM-DD
  name TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'planned',    -- planned|started|done|skipped
  created_by TEXT NOT NULL DEFAULT 'user',   -- claude|user
  rationale TEXT,
  equipment_profile_id TEXT,
  variant_group TEXT,
  doc TEXT NOT NULL,                         -- TemplateDoc JSON
  engine_warnings TEXT NOT NULL DEFAULT '[]',-- Warning[] JSON, set on write
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
  deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_planned_workouts_sync ON planned_workouts(user_id, server_seq);
CREATE INDEX idx_planned_workouts_date ON planned_workouts(user_id, date);

CREATE TABLE api_keys (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id),
  name TEXT NOT NULL,
  prefix TEXT NOT NULL,                      -- first 12 chars of the key, for display
  key_hash TEXT NOT NULL UNIQUE,             -- hex SHA-256 of the full key
  created_at TEXT NOT NULL,
  last_used_at TEXT,
  revoked_at TEXT
);
CREATE INDEX idx_api_keys_user ON api_keys(user_id);
