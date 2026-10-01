-- M6: activities imported from Apple Health (one row per HealthKit workout).
CREATE TABLE activities (
  id TEXT PRIMARY KEY,
  hk_uuid TEXT NOT NULL,
  type TEXT NOT NULL,                 -- run|walk|cycle|swim|yoga|flexibility|other (unknown values are read as 'other')
  started_at TEXT NOT NULL,
  ended_at TEXT NOT NULL,
  distance_m REAL,
  hr_avg REAL,
  hr_max REAL,
  ascent_m REAL,
  descent_m REAL,
  intensity_override TEXT,            -- light|moderate|hard|NULL
  user_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_activities_sync ON activities(user_id, server_seq);
CREATE UNIQUE INDEX idx_activities_hk ON activities(user_id, hk_uuid);
CREATE INDEX idx_activities_started ON activities(user_id, started_at);
