-- Rest days and planned runs (docs/superpowers/specs/2026-10-08-rest-and-run-plans-design.md §3.1).
-- Existing plans are strength sessions: they take the default kind and stay unmatched and unlocked.
ALTER TABLE planned_workouts ADD COLUMN kind TEXT NOT NULL DEFAULT 'strength';   -- strength|run|rest
ALTER TABLE planned_workouts ADD COLUMN activity_id TEXT;                        -- run: matched activities.id, NULL = none
ALTER TABLE planned_workouts ADD COLUMN match_locked INTEGER NOT NULL DEFAULT 0; -- 1 = user unlinked or linked by hand; auto-match leaves it alone
CREATE INDEX idx_planned_workouts_activity ON planned_workouts(user_id, activity_id) WHERE activity_id IS NOT NULL;
