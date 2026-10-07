-- Adaptive GTG schedules (docs/superpowers/specs/2026-10-06-notifications-design.md §9.8).
-- Existing programs become rest-based (the next prompt one interval after the last answer) with a 30 min floor for
-- the fit-the-window mode. Both are validated by the sync service and the MCP tools, not by CHECK constraints.
ALTER TABLE gtg_programs ADD COLUMN schedule_mode TEXT NOT NULL DEFAULT 'rest';   -- 'rest' | 'fit_window'
ALTER TABLE gtg_programs ADD COLUMN min_spacing_min INTEGER NOT NULL DEFAULT 30; -- 10..240; fit_window never spaces prompts closer
