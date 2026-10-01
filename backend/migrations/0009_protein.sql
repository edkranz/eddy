-- M9 Protein.
-- foods holds three kinds of rows:
--   * AFCD reference rows: user_id NULL, source 'afcd', ref_version set (seeded from backend/seed/reference.sql)
--   * cached Open Food Facts / USDA rows: user_id NULL, source 'off'|'usda', ref_version NULL, server_seq 0 (never synced)
--   * custom foods: user_id set, source 'custom' (synced; SYNC_TABLES.foods omits source so the default applies)
CREATE TABLE foods (
  id TEXT PRIMARY KEY,
  user_id TEXT,
  source TEXT NOT NULL DEFAULT 'custom',
  name TEXT NOT NULL,
  brand TEXT,
  barcode TEXT,
  protein_per_100g REAL NOT NULL,
  kcal_per_100g REAL,
  servings TEXT NOT NULL DEFAULT '[]',
  ref_version INTEGER,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_foods_sync ON foods(user_id, server_seq);
CREATE INDEX idx_foods_barcode ON foods(barcode) WHERE barcode IS NOT NULL;

CREATE TABLE food_logs (
  id TEXT PRIMARY KEY,
  at TEXT NOT NULL,
  food_id TEXT,
  grams REAL,
  protein_g REAL NOT NULL,
  kcal REAL,
  note TEXT,
  user_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_food_logs_sync ON food_logs(user_id, server_seq);
CREATE INDEX idx_food_logs_at ON food_logs(user_id, at);

CREATE TABLE saved_meals (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  items TEXT NOT NULL,
  user_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  server_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_saved_meals_sync ON saved_meals(user_id, server_seq);
