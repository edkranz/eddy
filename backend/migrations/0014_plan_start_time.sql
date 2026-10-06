-- Planned workout start time and reminder (docs/superpowers/specs/2026-10-06-notifications-design.md §6).
-- No backfill: existing plans stay untimed.
ALTER TABLE planned_workouts ADD COLUMN start_time TEXT;          -- 'HH:MM' local (user_settings.timezone), NULL = untimed
ALTER TABLE planned_workouts ADD COLUMN remind_before_min INTEGER; -- 0..1440, NULL = no reminder; requires start_time
