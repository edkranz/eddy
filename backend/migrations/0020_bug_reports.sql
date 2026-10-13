-- Bug reports from the app (shake to report) and from Claude (MCP report_bug), posted as GitHub issues
-- (src/bug-reports/). Server-only: never synced or exported; account deletion empties it (the GitHub issue stays).

-- One row per report. A report is posted to GitHub in the request that makes it; one that could not be (no token set,
-- GitHub down) stays here and the 15-minute cron posts it later. The row is the outbox and the record of the issue.
CREATE TABLE bug_reports (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  source TEXT NOT NULL CHECK (source IN ('app', 'mcp')),
  title TEXT NOT NULL,
  description TEXT NOT NULL,
  telemetry TEXT NOT NULL,                      -- JSON object, at most 64 KB, secrets and emails redacted
  issue_number INTEGER,
  issue_url TEXT,
  status TEXT NOT NULL CHECK (status IN ('queued', 'posted', 'failed')),
  attempts INTEGER NOT NULL DEFAULT 0,          -- posts tried (a GitHub configuration error does not count)
  next_attempt_at INTEGER,                      -- epoch ms the next post is due (or a running post's lease ends); NULL when no post is left
  last_error TEXT,                              -- error code of the last failed post (never a token)
  created_at TEXT NOT NULL,
  posted_at TEXT
);
-- The per-user rate limit counts the last 24 hours; account deletion deletes by user.
CREATE INDEX idx_bug_reports_user ON bug_reports(user_id, created_at);
CREATE INDEX idx_bug_reports_due ON bug_reports(next_attempt_at) WHERE next_attempt_at IS NOT NULL;
