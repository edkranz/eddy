-- Notification settings and GTG prompt bookkeeping (docs/superpowers/specs/2026-10-06-notifications-design.md §5).
-- No backfill: notifications NULL means every default applies, and the GTG columns start NULL.
ALTER TABLE user_settings ADD COLUMN notifications TEXT;          -- JSON NotificationPrefs, NULL = defaults
ALTER TABLE gtg_programs ADD COLUMN paused_until TEXT;            -- ISO instant; prompts before it are skipped
ALTER TABLE gtg_sets ADD COLUMN prompt_at TEXT;                   -- ISO instant of the answered prompt
-- UNIQUE among live rows: the sync lookup rejects a second answer as `duplicate:`, and the index also stops two
-- concurrent pushes. A deleted set (tombstone) frees its prompt for another device's answer.
CREATE UNIQUE INDEX idx_gtg_sets_prompt ON gtg_sets(user_id, program_id, prompt_at) WHERE prompt_at IS NOT NULL AND deleted_at IS NULL;
