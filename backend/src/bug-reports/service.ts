import type { Env } from '../env';
import { ApiError, unauthorized } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { createIssue, GitHubError, githubConfig, type GitHubConfig } from './github';
import { redactTelemetry, renderIssue, type BugReportKind, type ReportForIssue } from './issue';

/**
 * Bug reports from the app (POST /v1/bug-reports) and from Claude (MCP report_bug) become GitHub issues.
 *
 * A report is stored first, then posted to GitHub in the same request, so the reporter gets the issue link. GitHub
 * being unavailable never fails the report: without a token (GITHUB_ISSUES_TOKEN unset) it stays 'queued', and a post
 * that fails leaves it 'failed' with the next try due. The 15-minute cron (runBugReportCron) posts what is due, with
 * a growing delay, until MAX_ATTEMPTS posts have failed. A token or repo set up wrong (401, 403, 404) does not use an
 * attempt: the report waits CONFIG_RETRY_MS and is tried again until the owner fixes it.
 *
 * The post in the request holds a lease (next_attempt_at moved LEASE_MS ahead) so the cron does not post the same
 * report meanwhile; the cron's claim takes one the same way.
 */

/** The telemetry JSON may be at most this many bytes (413 past it). */
export const MAX_TELEMETRY_BYTES = 64 * 1024;
/** Reports per user in any 24 hours, app and Claude together (429 past it). */
export const REPORTS_PER_DAY = 20;
export const DAY_MS = 86_400_000;
/** Posts tried before a report is left 'failed' for good. */
export const MAX_ATTEMPTS = 5;
export const LEASE_MS = 2 * 60_000;
/** After a failed post: 15 minutes, then 30, 60, 120. */
export const RETRY_MS = 15 * 60_000;
/** After a 401, 403 or 404: the token or the repo needs the owner; try again this much later. */
export const CONFIG_RETRY_MS = 6 * 3_600_000;
/**
 * Reports one cron run posts. Each costs at most two GitHub calls (the retry without labels) and one D1 write, after
 * the one claim query: the 15-minute run (src/cron.ts) gives this job BUG_REPORT_CRON_QUERY_BUDGET queries.
 */
export const BUG_REPORTS_PER_CRON = 3;
export const GITHUB_CALLS_PER_REPORT = 2;
export const BUG_REPORT_CRON_QUERY_BUDGET = 1 + BUG_REPORTS_PER_CRON;

export type BugReportSource = 'app' | 'mcp';

export interface BugReportInput {
  source: BugReportSource;
  /** Default 'bug'. */
  kind?: BugReportKind;
  title: string;
  description: string;
  telemetry: Record<string, unknown>;
}

/** The answer to the reporter. 'queued': stored, and posted to GitHub later. */
export interface BugReportResult {
  id: string;
  status: 'posted' | 'queued';
  issue_number: number | null;
  issue_url: string | null;
}

export const telemetryBytes = (telemetry: unknown) => new TextEncoder().encode(JSON.stringify(telemetry)).length;

export const tooLarge = () =>
  new ApiError(413, 'payload_too_large', `Telemetry is larger than ${MAX_TELEMETRY_BYTES / 1024} KB; send less of it`);

/** The delay before the next try after `attempts` failed posts. */
export const retryDelay = (attempts: number) => RETRY_MS * 2 ** Math.max(0, attempts - 1);

/** No log line holds the token or the report's text: the report id, the user id and an error code. */
function warn(reportId: string, userId: string, err: unknown): string {
  const code = err instanceof GitHubError ? err.code : err instanceof Error ? err.name : 'error';
  console.warn(JSON.stringify({ msg: 'bug report post failed', report_id: reportId, user_id: userId, error: code }));
  return err instanceof GitHubError ? `${err.code} (HTTP ${err.status})` : code;
}

/**
 * Posts one report and records the outcome (one D1 write). `attempts` counts this post. Returns the issue, or null
 * when the post failed.
 */
async function post(
  db: D1Database, config: GitHubConfig, report: ReportForIssue, attempts: number, now: number,
): Promise<{ number: number; url: string } | null> {
  try {
    const issue = await createIssue(config, renderIssue(report));
    await db.prepare(
      `UPDATE bug_reports SET status = 'posted', issue_number = ?, issue_url = ?, posted_at = ?, next_attempt_at = NULL, last_error = NULL
       WHERE id = ?`,
    ).bind(issue.number, issue.url, new Date(now).toISOString(), report.id).run();
    return issue;
  } catch (err) {
    const error = warn(report.id, report.user_id, err);
    if (err instanceof GitHubError && err.isConfig) {
      await db.prepare(`UPDATE bug_reports SET status = 'queued', attempts = max(0, attempts - 1), last_error = ?, next_attempt_at = ? WHERE id = ?`)
        .bind(error, now + CONFIG_RETRY_MS, report.id).run();
    } else {
      await db.prepare(`UPDATE bug_reports SET status = 'failed', last_error = ?, next_attempt_at = ? WHERE id = ?`)
        .bind(error, attempts >= MAX_ATTEMPTS ? null : now + retryDelay(attempts), report.id).run();
    }
    return null;
  }
}

/**
 * Stores a report and posts it. 413 when the telemetry is too large, 429 past REPORTS_PER_DAY. The insert itself
 * checks the limit (and that the account still exists), so two reports at once cannot both pass it.
 */
export async function submitBugReport(env: Env, userId: string, input: BugReportInput, now = Date.now()): Promise<BugReportResult> {
  if (telemetryBytes(input.telemetry) > MAX_TELEMETRY_BYTES) throw tooLarge();
  const config = githubConfig(env);
  const report: ReportForIssue = {
    id: uuidv7(now),
    user_id: userId,
    source: input.source,
    kind: input.kind ?? 'bug',
    title: input.title,
    description: input.description,
    telemetry: redactTelemetry(input.telemetry) as Record<string, unknown>,
    created_at: new Date(now).toISOString(),
  };
  // With a token, this request posts it (attempt 1, under a lease); without one it is due as soon as a token is set.
  const inserted = await env.DB.prepare(
    `INSERT INTO bug_reports (id, user_id, source, kind, title, description, telemetry, status, attempts, next_attempt_at, created_at)
     SELECT ?, ?, ?, ?, ?, ?, ?, 'queued', ?, ?, ?
     WHERE EXISTS (SELECT 1 FROM users WHERE id = ?)
       AND (SELECT COUNT(*) FROM bug_reports WHERE user_id = ? AND created_at > ?) < ?`,
  ).bind(
    report.id, userId, report.source, report.kind, report.title, report.description, JSON.stringify(report.telemetry),
    config ? 1 : 0, config ? now + LEASE_MS : now, report.created_at,
    userId, userId, new Date(now - DAY_MS).toISOString(), REPORTS_PER_DAY,
  ).run();
  if ((inserted.meta.changes ?? 0) === 0) {
    if (!(await env.DB.prepare('SELECT 1 FROM users WHERE id = ?').bind(userId).first())) throw unauthorized('Unknown user');
    throw new ApiError(429, 'rate_limited', `You can send ${REPORTS_PER_DAY} bug reports a day. Try again tomorrow.`);
  }
  const issue = config ? await post(env.DB, config, report, 1, now) : null;
  return {
    id: report.id,
    status: issue ? 'posted' : 'queued',
    issue_number: issue?.number ?? null,
    issue_url: issue?.url ?? null,
  };
}

interface Claimed { id: string; user_id: string; source: BugReportSource; kind: BugReportKind; title: string; description: string; telemetry: string; created_at: string; attempts: number }

function parseTelemetry(text: string): Record<string, unknown> {
  try {
    const value: unknown = JSON.parse(text);
    if (value !== null && typeof value === 'object' && !Array.isArray(value)) return value as Record<string, unknown>;
  } catch {
    // stored by submitBugReport, so always JSON; an empty object rather than a lost report
  }
  return {};
}

export interface BugReportCronReport { posted: number; failed: number }

/**
 * The 15-minute cron: posts the reports that are due (queued ones, and failed ones whose next try has come), oldest
 * due first, BUG_REPORTS_PER_CRON per run. Without a token it does nothing, not even a query.
 */
export async function runBugReportCron(env: Env, now = Date.now()): Promise<BugReportCronReport> {
  const report: BugReportCronReport = { posted: 0, failed: 0 };
  const config = githubConfig(env);
  if (!config) return report;
  const { results } = await env.DB.prepare(
    `UPDATE bug_reports SET attempts = attempts + 1, next_attempt_at = ?
     WHERE id IN (SELECT id FROM bug_reports WHERE next_attempt_at IS NOT NULL AND next_attempt_at <= ? AND status <> 'posted'
                  ORDER BY next_attempt_at LIMIT ?)
     RETURNING id, user_id, source, kind, title, description, telemetry, created_at, attempts`,
  ).bind(now + LEASE_MS, now, BUG_REPORTS_PER_CRON).all<Claimed>();
  for (const row of results) {
    const issue = await post(env.DB, config, { ...row, telemetry: parseTelemetry(row.telemetry) }, row.attempts, now);
    if (issue) report.posted++;
    else report.failed++;
  }
  if (results.length > 0) console.log(JSON.stringify({ msg: 'bug reports', ...report }));
  return report;
}
