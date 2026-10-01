-- M2 History: body measurements and progress photos. Both are synced tables.

CREATE TABLE body_measurements (
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL,                      -- weight|body_fat|waist|chest|hips|neck|arm|thigh|calf
  value REAL NOT NULL,                     -- metric: kg (weight), cm (lengths), % (body_fat)
  unit TEXT NOT NULL,                      -- kg|cm|%
  source TEXT NOT NULL DEFAULT 'manual',   -- manual|healthkit
  at TEXT NOT NULL,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
  deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_body_measurements_sync ON body_measurements(user_id, server_seq);
CREATE INDEX idx_body_measurements_kind_at ON body_measurements(user_id, kind, at);

CREATE TABLE progress_photos (
  id TEXT PRIMARY KEY,
  r2_key TEXT NOT NULL,                    -- photos/<user_id>/<id>.<ext>; '' until uploaded
  pose TEXT NOT NULL,                      -- front|side|back|other
  at TEXT NOT NULL,
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
  deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_progress_photos_sync ON progress_photos(user_id, server_seq);
CREATE INDEX idx_progress_photos_at ON progress_photos(user_id, at);
