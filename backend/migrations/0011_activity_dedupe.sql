-- v1.1 §2: cross-source de-duplication of activities (Apple Health sources only).
-- meta: JSON written by the iOS importer, e.g. {"source_bundle_id","source_name","device_name","device_model","product_type"}.
--       activities/dedupe.ts reads it to rank sources (Apple Watch first, then the Strava app, then other sources).
-- duplicate_of: server-owned (never accepted from a push). NULL = shown. Otherwise the id of the row that hides this
--       one: the kept activity (same session from two sources) or the logged Eddy workout it overlaps.
--       Hidden rows still sync; the engine, training state and MCP get_activities skip them.
ALTER TABLE activities ADD COLUMN meta TEXT;
ALTER TABLE activities ADD COLUMN duplicate_of TEXT;
CREATE INDEX idx_activities_duplicate_of ON activities(user_id, duplicate_of) WHERE duplicate_of IS NOT NULL;
