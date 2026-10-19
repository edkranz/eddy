-- A report is a bug or a feature suggestion (#25 - Feature suggestions in bug reports). The kind picks the GitHub
-- label (bug / enhancement) and the issue footer. Stored, not only sent, because the 15-minute cron rebuilds a queued
-- report's issue from this row. Rows from before this migration are bugs.
ALTER TABLE bug_reports ADD COLUMN kind TEXT NOT NULL DEFAULT 'bug' CHECK (kind IN ('bug', 'feature'));
