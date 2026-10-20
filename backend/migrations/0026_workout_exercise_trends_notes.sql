-- Backlog batch (#41 - Exclude from trends, #32 - Compact history): both synced.
-- exclude_from_trends 0/1: an entry the athlete leaves out of progress, e1RM, PRs and next targets (it still counts for
-- recovery, volume and fatigue). plan_notes: the plan's per-exercise cue, kept apart from the athlete's own `notes`.
ALTER TABLE workout_exercises ADD COLUMN exclude_from_trends INTEGER NOT NULL DEFAULT 0;
ALTER TABLE workout_exercises ADD COLUMN plan_notes TEXT;
