import { env } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { PURGES_PER_CRON } from '../src/account/purges';
import { buildApp } from '../src/app';
import { createIssue, GitHubError, githubConfig, GITHUB_USER_AGENT } from '../src/bug-reports/github';
import {
  BUG_REPORT_CRON_QUERY_BUDGET, BUG_REPORTS_PER_CRON, CONFIG_RETRY_MS, GITHUB_CALLS_PER_REPORT, LEASE_MS, MAX_ATTEMPTS, MAX_TELEMETRY_BYTES,
  REPORTS_PER_DAY, retryDelay, runBugReportCron, submitBugReport,
} from '../src/bug-reports/service';
import { QUARTER_HOUR_QUERY_BUDGET, runQuarterHour } from '../src/cron';
import type { Env } from '../src/env';
import { countQueries } from '../src/lib/query-count';
import { CRON_BATCH, EXTERNAL_CALLS_PER_ROW } from '../src/strava/uploads';
import { uuidv7 } from '../src/lib/ids';
import { createTestUser } from './helpers';

const TOKEN = 'github_pat_test_0123456789';
const ghEnv: Env = { ...env, GITHUB_ISSUES_REPO: 'edkranz/eddy', GITHUB_ISSUES_TOKEN: TOKEN };
const noTokenEnv: Env = { ...env, GITHUB_ISSUES_REPO: 'edkranz/eddy', GITHUB_ISSUES_TOKEN: undefined };

interface IssueCall { url: string; headers: Headers; json: { title: string; body: string; labels?: string[] } }
type Answer = (call: IssueCall) => Response | Promise<Response>;

/** A fake GitHub issues API: stubs global fetch, records every call, and creates issue 100, 101, … */
class FakeGitHub {
  calls: IssueCall[] = [];
  answers: Answer[] = [];
  next = 100;
  install(): this {
    vi.spyOn(globalThis, 'fetch').mockImplementation(async (input, init) => {
      const req = new Request(input as RequestInfo, init);
      const call: IssueCall = { url: req.url, headers: req.headers, json: await req.json() };
      this.calls.push(call);
      const answer = this.answers.shift();
      if (answer) return answer(call);
      const n = this.next++;
      return Response.json({ number: n, html_url: `https://github.com/edkranz/eddy/issues/${n}` }, { status: 201 });
    });
    return this;
  }
  fail(times: number, status: number, headers: Record<string, string> = {}): void {
    for (let i = 0; i < times; i++) this.answers.push(() => Response.json({ message: 'nope' }, { status, headers }));
  }
}

const app = buildApp();
const post = (e: Env, token: string | null, body: unknown, headers: Record<string, string> = {}) => app.request('/v1/bug-reports', {
  method: 'POST',
  headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}), ...headers },
  body: typeof body === 'string' ? body : JSON.stringify(body),
}, e);

const valid = { title: '  Timer froze  ', description: 'The rest timer froze.', telemetry: { screen: 'Workout', breadcrumbs: ['Opened Workout'] } };

interface Row {
  id: string; user_id: string; source: string; kind: string; title: string; description: string; telemetry: string; status: string; attempts: number;
  next_attempt_at: number | null; issue_number: number | null; issue_url: string | null; last_error: string | null; posted_at: string | null;
}
const row = (id: string) => env.DB.prepare('SELECT * FROM bug_reports WHERE id = ?').bind(id).first<Row>();

let gh: FakeGitHub;
beforeEach(() => {
  gh = new FakeGitHub().install();
});
afterEach(() => vi.restoreAllMocks());

describe('POST /v1/bug-reports', () => {
  it('files a feature suggestion with the enhancement label, and stores its kind', async () => {
    const u = await createTestUser();
    const res = await post(ghEnv, u.accessToken, { ...valid, kind: 'feature', telemetry: { trigger: 'settings' } });
    expect(res.status).toBe(201);
    const body = await res.json<{ id: string }>();
    expect(gh.calls[0]!.json.labels).toEqual(['enhancement', 'from-app']);
    expect(gh.calls[0]!.json.body).toContain('- **Source:** Eddy app (Settings › Report a bug)');
    expect(await row(body.id)).toMatchObject({ kind: 'feature' });
  });

  it('treats a body without kind (older app builds) as a bug, and refuses an unknown kind', async () => {
    const u = await createTestUser();
    const body = await (await post(ghEnv, u.accessToken, valid)).json<{ id: string }>();
    expect(await row(body.id)).toMatchObject({ kind: 'bug' });
    expect(gh.calls[0]!.json.labels).toEqual(['bug', 'from-app']);
    expect((await post(ghEnv, u.accessToken, { ...valid, kind: 'idea' })).status).toBe(400);
  });

  it('needs a session', async () => {
    expect((await post(ghEnv, null, valid)).status).toBe(401);
    expect(gh.calls).toHaveLength(0);
  });

  it('posts the report as a GitHub issue and answers with it', async () => {
    const u = await createTestUser();
    const res = await post(ghEnv, u.accessToken, valid);
    expect(res.status).toBe(201);
    expect(res.headers.get('cache-control')).toBe('no-store');
    const body = await res.json<{ id: string; status: string; issue_number: number; issue_url: string }>();
    expect(body).toEqual({ id: expect.any(String), status: 'posted', issue_number: 100, issue_url: 'https://github.com/edkranz/eddy/issues/100' });

    expect(gh.calls).toHaveLength(1);
    const call = gh.calls[0]!;
    expect(call.url).toBe('https://api.github.com/repos/edkranz/eddy/issues');
    expect(call.headers.get('authorization')).toBe(`Bearer ${TOKEN}`);
    expect(call.headers.get('accept')).toBe('application/vnd.github+json');
    expect(call.headers.get('x-github-api-version')).toBe('2022-11-28');
    expect(call.headers.get('user-agent')).toBe(GITHUB_USER_AGENT);
    expect(call.json.title).toBe('Timer froze');
    expect(call.json.labels).toEqual(['bug', 'from-app']);
    expect(call.json.body).toContain('The rest timer froze.');
    expect(call.json.body).toContain('- **Screen:** `Workout`');
    expect(call.json.body).toContain(u.userId);
    expect(call.json.body).toContain(body.id);
    expect(call.json.body).not.toContain(TOKEN);

    expect(await row(body.id)).toMatchObject({
      user_id: u.userId, source: 'app', title: 'Timer froze', status: 'posted', attempts: 1, issue_number: 100,
      issue_url: 'https://github.com/edkranz/eddy/issues/100', next_attempt_at: null, last_error: null, posted_at: expect.any(String),
    });
  });

  it('stores the report as queued without a GitHub token, and calls nothing', async () => {
    const u = await createTestUser();
    const res = await post(noTokenEnv, u.accessToken, valid);
    expect(res.status).toBe(201);
    const body = await res.json<{ id: string }>();
    expect(body).toEqual({ id: expect.any(String), status: 'queued', issue_number: null, issue_url: null });
    expect(gh.calls).toHaveLength(0);
    expect(await row(body.id)).toMatchObject({ status: 'queued', attempts: 0, next_attempt_at: expect.any(Number) });
  });

  it('answers queued when GitHub fails, and leaves the report for the cron', async () => {
    const u = await createTestUser();
    gh.fail(1, 502);
    const before = Date.now();
    const res = await post(ghEnv, u.accessToken, valid);
    expect(res.status).toBe(201);
    const body = await res.json<{ id: string; status: string }>();
    expect(body.status).toBe('queued');
    const r = (await row(body.id))!;
    expect(r).toMatchObject({ status: 'failed', attempts: 1, last_error: 'unavailable (HTTP 502)', issue_url: null });
    expect(r.next_attempt_at).toBeGreaterThanOrEqual(before + retryDelay(1));
  });

  it('stores the telemetry without secrets or emails', async () => {
    const u = await createTestUser();
    const res = await post(noTokenEnv, u.accessToken, { ...valid, telemetry: { screen: 'Settings', refresh_token: 'r', note: 'me@example.com' } });
    const { id } = await res.json<{ id: string }>();
    expect(JSON.parse((await row(id))!.telemetry)).toEqual({ screen: 'Settings', refresh_token: '[redacted]', note: '[redacted email]' });
  });

  it.each([
    ['malformed JSON', '{"title":'],
    ['no title', { description: 'd', telemetry: {} }],
    ['a blank title', { title: '   ', description: 'd', telemetry: {} }],
    ['a title over 120', { title: 't'.repeat(121), description: 'd', telemetry: {} }],
    ['no description', { title: 't', telemetry: {} }],
    ['a description over 8000', { title: 't', description: 'd'.repeat(8001), telemetry: {} }],
    ['no telemetry', { title: 't', description: 'd' }],
    ['telemetry that is an array', { title: 't', description: 'd', telemetry: [1] }],
    ['telemetry that is a string', { title: 't', description: 'd', telemetry: 'x' }],
  ])('400 for %s', async (_, body) => {
    const u = await createTestUser();
    const res = await post(ghEnv, u.accessToken, body);
    expect(res.status).toBe(400);
    expect(await res.json()).toMatchObject({ error: { code: 'bad_request' } });
    expect(gh.calls).toHaveLength(0);
  });

  it('accepts 120 and 8000 characters exactly', async () => {
    const u = await createTestUser();
    const res = await post(noTokenEnv, u.accessToken, { title: 't'.repeat(120), description: 'd'.repeat(8000), telemetry: {} });
    expect(res.status).toBe(201);
  });

  it('413 when the telemetry is over 64 KB', async () => {
    const u = await createTestUser();
    const telemetry = { blob: 'x'.repeat(MAX_TELEMETRY_BYTES) };
    const res = await post(ghEnv, u.accessToken, { ...valid, telemetry });
    expect(res.status).toBe(413);
    expect(await res.json()).toMatchObject({ error: { code: 'payload_too_large' } });
    // Just under the limit is fine.
    const fits = { blob: 'x'.repeat(MAX_TELEMETRY_BYTES - 20) };
    expect((await post(noTokenEnv, u.accessToken, { ...valid, telemetry: fits })).status).toBe(201);
    // A body far past any valid size is refused before it is parsed.
    expect((await post(ghEnv, u.accessToken, 'x'.repeat(200_000))).status).toBe(413);
    expect(gh.calls).toHaveLength(0);
  });

  it(`429 past ${REPORTS_PER_DAY} reports in 24 hours, counting app and Claude together`, async () => {
    const u = await createTestUser();
    const other = await createTestUser();
    const now = Date.now();
    for (let i = 0; i < REPORTS_PER_DAY - 1; i++) {
      await submitBugReport(noTokenEnv, u.userId, { source: i % 2 ? 'app' : 'mcp', title: `t${i}`, description: 'd', telemetry: {} }, now - 3_600_000);
    }
    expect((await post(noTokenEnv, u.accessToken, valid)).status).toBe(201);
    const res = await post(ghEnv, u.accessToken, valid);
    expect(res.status).toBe(429);
    expect(await res.json()).toEqual({ error: { code: 'rate_limited', message: expect.stringContaining(`${REPORTS_PER_DAY} bug reports a day`) } });
    expect(gh.calls).toHaveLength(0);
    // Another user is not limited, and the window moves on.
    expect((await post(noTokenEnv, other.accessToken, valid)).status).toBe(201);
    const later = await submitBugReport(noTokenEnv, u.userId, { source: 'app', title: 't', description: 'd', telemetry: {} }, now + 86_400_000 - 3_600_000 + 1);
    expect(later.status).toBe('queued');
  });
});

describe('GitHub client', () => {
  const config = { repo: 'edkranz/eddy', token: TOKEN };
  const issue = { title: 'T', body: 'B', labels: ['bug', 'from-app'] };

  it('needs both the repo and the token, and a repo of the form owner/name', () => {
    expect(githubConfig(ghEnv)).toEqual(config);
    expect(githubConfig(noTokenEnv)).toBeNull();
    expect(githubConfig({ ...ghEnv, GITHUB_ISSUES_REPO: undefined })).toBeNull();
    expect(githubConfig({ ...ghEnv, GITHUB_ISSUES_REPO: 'https://github.com/edkranz/eddy' })).toBeNull();
  });

  it('creates the issue again without labels, once, when GitHub refuses them (422)', async () => {
    gh.fail(1, 422);
    expect(await createIssue(config, issue)).toEqual({ number: 100, url: 'https://github.com/edkranz/eddy/issues/100' });
    expect(gh.calls.map((c) => c.json.labels)).toEqual([['bug', 'from-app'], undefined]);

    gh.calls = [];
    gh.fail(2, 422);
    await expect(createIssue(config, issue)).rejects.toMatchObject({ code: 'invalid', status: 422 });
    expect(gh.calls).toHaveLength(2);
  });

  it.each([
    [401, {}, 'unauthorized', true],
    [403, {}, 'forbidden', true],
    [403, { 'x-ratelimit-remaining': '0' }, 'rate_limited', false],
    [404, {}, 'not_found', true],
    [429, {}, 'rate_limited', false],
    [503, {}, 'unavailable', false],
    [302, {}, 'unexpected', false],
  ] as const)('HTTP %i %o is %s', async (status, headers, code, isConfig) => {
    gh.fail(1, status, headers);
    const err = await createIssue(config, issue).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(GitHubError);
    expect(err).toMatchObject({ code, status });
    expect((err as GitHubError).isConfig).toBe(isConfig);
    expect((err as Error).message).not.toContain(TOKEN);
  });

  it('a network error or an unreadable answer is an error, never an issue', async () => {
    gh.answers.push(() => { throw new TypeError('Network connection lost'); });
    await expect(createIssue(config, issue)).rejects.toMatchObject({ code: 'network' });
    gh.answers.push(() => new Response('<html>', { status: 201 }));
    await expect(createIssue(config, issue)).rejects.toMatchObject({ code: 'unexpected' });
  });
});

describe('the bug report cron', () => {
  /** Reports other tests left due must not take this run's slots. */
  async function onlyDue(userId: string): Promise<void> {
    await env.DB.prepare('UPDATE bug_reports SET next_attempt_at = NULL WHERE user_id <> ?').bind(userId).run();
  }
  async function queued(userId: string, n: number, now: number): Promise<string[]> {
    const ids: string[] = [];
    for (let i = 0; i < n; i++) {
      ids.push((await submitBugReport(noTokenEnv, userId, { source: 'app', title: `Bug ${i}`, description: 'd', telemetry: { i } }, now + i)).id);
    }
    return ids;
  }

  it('rebuilds the issue with the stored kind, and a row from before 0021 is a bug', async () => {
    const u = await createTestUser();
    const now = Date.now();
    await submitBugReport(noTokenEnv, u.userId, { source: 'app', kind: 'feature', title: 'Dark chart', description: 'd', telemetry: {} }, now - 60_000);
    const legacy = uuidv7(now - 50_000);
    await env.DB.prepare(
      `INSERT INTO bug_reports (id, user_id, source, title, description, telemetry, status, attempts, next_attempt_at, created_at)
       VALUES (?, ?, 'app', 'Old crash', 'It crashed', '{}', 'queued', 0, ?, ?)`,
    ).bind(legacy, u.userId, now - 50_000, new Date(now - 50_000).toISOString()).run();
    await onlyDue(u.userId);
    expect(await runBugReportCron(ghEnv, now)).toEqual({ posted: 2, failed: 0 });
    expect(gh.calls.map((c) => [c.json.title, c.json.labels])).toEqual([
      ['Dark chart', ['enhancement', 'from-app']], ['Old crash', ['bug', 'from-app']],
    ]);
    expect(gh.calls[1]!.json.body).toContain(`Eddy bug report \`${legacy}\``);
  });

  it('does nothing without a token, not even a query', async () => {
    const counted = countQueries(env.DB);
    expect(await runBugReportCron({ ...noTokenEnv, DB: counted.db })).toEqual({ posted: 0, failed: 0 });
    expect(counted.queries).toBe(0);
  });

  it('posts queued reports once a token is set, oldest first, BUG_REPORTS_PER_CRON a run', async () => {
    const u = await createTestUser();
    const now = Date.now();
    const ids = await queued(u.userId, BUG_REPORTS_PER_CRON + 1, now - 60_000);
    await onlyDue(u.userId);
    const counted = countQueries(env.DB);
    expect(await runBugReportCron({ ...ghEnv, DB: counted.db }, now)).toEqual({ posted: BUG_REPORTS_PER_CRON, failed: 0 });
    expect(counted.queries).toBe(BUG_REPORT_CRON_QUERY_BUDGET);
    expect(gh.calls.map((c) => c.json.title)).toEqual(Array.from({ length: BUG_REPORTS_PER_CRON }, (_, i) => `Bug ${i}`));
    expect(await row(ids[0]!)).toMatchObject({ status: 'posted', attempts: 1, issue_number: 100, next_attempt_at: null });
    expect(await row(ids[BUG_REPORTS_PER_CRON]!)).toMatchObject({ status: 'queued', attempts: 0 });
    // The JSON block holds the stored telemetry.
    expect(gh.calls[1]!.json.body).toContain('"i": 1');

    expect(await runBugReportCron(ghEnv, now)).toEqual({ posted: 1, failed: 0 });
    expect(await runBugReportCron(ghEnv, now)).toEqual({ posted: 0, failed: 0 });
  });

  it('retries a failed post with a growing delay, and gives up after MAX_ATTEMPTS', async () => {
    const u = await createTestUser();
    const [id] = await queued(u.userId, 1, Date.now() - 60_000);
    await onlyDue(u.userId);
    let at = Date.now();
    for (let attempt = 1; attempt <= MAX_ATTEMPTS; attempt++) {
      gh.fail(1, 500);
      expect(await runBugReportCron(ghEnv, at)).toEqual({ posted: 0, failed: 1 });
      const r = (await row(id!))!;
      expect(r).toMatchObject({ status: 'failed', attempts: attempt, last_error: 'unavailable (HTTP 500)' });
      if (attempt < MAX_ATTEMPTS) {
        expect(r.next_attempt_at).toBe(at + retryDelay(attempt));
        // Not due before then.
        expect(await runBugReportCron(ghEnv, r.next_attempt_at! - 1)).toEqual({ posted: 0, failed: 0 });
        at = r.next_attempt_at!;
      } else {
        expect(r.next_attempt_at).toBeNull();
      }
    }
    expect(await runBugReportCron(ghEnv, at + 365 * 86_400_000)).toEqual({ posted: 0, failed: 0 });
    expect(gh.calls).toHaveLength(MAX_ATTEMPTS);
  });

  it('a token or repo set up wrong uses no attempt: the report waits for the owner to fix it', async () => {
    const u = await createTestUser();
    const [id] = await queued(u.userId, 1, Date.now() - 60_000);
    await onlyDue(u.userId);
    const at = Date.now();
    gh.fail(1, 401);
    expect(await runBugReportCron(ghEnv, at)).toEqual({ posted: 0, failed: 1 });
    expect(await row(id!)).toMatchObject({ status: 'queued', attempts: 0, last_error: 'unauthorized (HTTP 401)', next_attempt_at: at + CONFIG_RETRY_MS });
    expect(await runBugReportCron(ghEnv, at + CONFIG_RETRY_MS)).toEqual({ posted: 1, failed: 0 });
    expect(await row(id!)).toMatchObject({ status: 'posted', attempts: 1, last_error: null });
  });

  it('does not post a report the request is still posting (its lease)', async () => {
    const u = await createTestUser();
    const now = Date.now();
    const { id } = await submitBugReport(ghEnv, u.userId, { source: 'app', title: 'x', description: 'd', telemetry: {} }, now);
    // As if the request were cut off mid-post: the row still holds the lease.
    await env.DB.prepare(`UPDATE bug_reports SET status = 'queued', issue_number = NULL, next_attempt_at = ? WHERE id = ?`).bind(now + LEASE_MS, id).run();
    await onlyDue(u.userId);
    gh.calls = [];
    expect(await runBugReportCron(ghEnv, now + LEASE_MS - 1)).toEqual({ posted: 0, failed: 0 });
    expect(await runBugReportCron(ghEnv, now + LEASE_MS)).toEqual({ posted: 1, failed: 0 });
    expect(gh.calls).toHaveLength(1);
  });

  it('runs in the 15-minute cron, within the run\'s D1 and subrequest budgets', async () => {
    // Subrequests (Workers Free: 50): Strava's sweep at its costliest, a gateway call per purge, two calls per report.
    expect(CRON_BATCH * EXTERNAL_CALLS_PER_ROW + PURGES_PER_CRON + BUG_REPORTS_PER_CRON * GITHUB_CALLS_PER_REPORT).toBeLessThanOrEqual(50);
    expect(BUG_REPORT_CRON_QUERY_BUDGET).toBeLessThan(QUARTER_HOUR_QUERY_BUDGET);
    const u = await createTestUser();
    const [id] = await queued(u.userId, 1, Date.now() - 60_000);
    await onlyDue(u.userId);
    await runQuarterHour(ghEnv, Date.now());
    expect(await row(id!)).toMatchObject({ status: 'posted' });
  });
});
