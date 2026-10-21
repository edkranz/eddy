-- Backlog batch (#31 - Load steps by equipment): the smallest load step for cable and machine exercises, in kg. Synced,
-- the same as dumbbell_increment_kg (0012). NULL = the engine's default for that equipment.
ALTER TABLE user_settings ADD COLUMN cable_increment_kg REAL;
ALTER TABLE user_settings ADD COLUMN machine_increment_kg REAL;
