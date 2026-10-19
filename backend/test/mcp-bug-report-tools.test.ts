import { createExecutionContext, env } from 'cloudflare:test';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { REPORTS_PER_DAY, submitBugReport } from '../src/bug-reports/service';
import type { Env } from '../src/env';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect, connectDirectWith } from './mcp-harness';

const ghEnv: Env = { ...env, GITHUB_ISSUES_REPO: 'edkranz/eddy', GITHUB_ISSUES_TOKEN: 'github_pat_test' };
const noTokenEnv: Env = { ...env, GITHUB_ISSUES_TOKEN: undefined };

afterEach(() => vi.restoreAllMocks());

/** Stubs GitHub: every issue is #7. Returns the request bodies it got. */
function fakeGitHub(): { title: string; body: string; labels: string[] }[] {
  const bodies: { title: string; body: string; labels: string[] }[] = [];
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (input, init) => {
    bodies.push(await new Request(input as RequestInfo, init).json());
    return Response.json({ number: 7, html_url: 'https://github.com/edkranz/eddy/issues/7' }, { status: 201 });
  });
  return bodies;
}

const telemetryOf = async (id: string) => JSON.parse((await env.DB.prepare('SELECT telemetry FROM bug_reports WHERE id = ?').bind(id)
  .first<{ telemetry: string }>())!.telemetry) as Record<string, unknown>;

describe('MCP report_bug', () => {
  it('is listed, and is not read-only', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const tool = (await client.listTools()).tools.find((t) => t.name === 'report_bug');
    expect(tool?.annotations?.readOnlyHint).not.toBe(true);
    expect(tool?.description).toContain('GitHub issue');
    expect(client.getInstructions()).toContain('report_bug');
    await client.close();
  });

  it('posts the report as a from-mcp issue with the telemetry the server adds, and returns the issue', async () => {
    const bodies = fakeGitHub();
    const { userId } = await createTestUser(env);
    const client = await connectDirectWith(userId, ghEnv, createExecutionContext());
    const out = await callJson<{ id: string; status: string; issue_number: number; issue_url: string; message: string }>(client, 'report_bug', {
      title: 'Recovery is 140%', description: 'get_training_state says chest recovery_pct is 140.', expected: 'At most 100.',
      steps: 'Call get_training_state after a deload week.', tool_name: 'get_training_state', tool_input: { include: ['muscles'] },
      severity: 'medium',
    });
    expect(out).toEqual({
      id: expect.any(String), status: 'posted', issue_number: 7, issue_url: 'https://github.com/edkranz/eddy/issues/7',
      message: 'Reported as issue #7.',
    });
    expect(bodies).toHaveLength(1);
    expect(bodies[0]!.labels).toEqual(['bug', 'from-mcp']);
    expect(bodies[0]!.title).toBe('Recovery is 140%');
    expect(bodies[0]!.body).toContain('get_training_state says chest recovery_pct is 140.\n\n**Expected:** At most 100.\n\n**Steps to reproduce**\n\nCall get_training_state');
    expect(bodies[0]!.body).toContain('- **Eddy tool:** `get_training_state`');
    expect(bodies[0]!.body).toContain('- **MCP client:** `via api_key`');

    const t = await telemetryOf(out.id);
    expect(t).toMatchObject({
      source: 'mcp', reported_at: expect.any(String), timezone: expect.any(String),
      mcp: { via: 'api_key', tool_name: 'get_training_state', tool_input: { include: ['muscles'] }, severity: 'medium' },
      server: { name: 'eddy', version: '1.0.0' },
    });
    // A 2025-era client announces itself only in initialize, which a stateless server does not keep: no client then.
    expect((t.mcp as Record<string, unknown>).client).toBeUndefined();
    const stored = await env.DB.prepare('SELECT source, user_id FROM bug_reports WHERE id = ?').bind(out.id).first();
    expect(stored).toEqual({ source: 'mcp', user_id: userId });
    await client.close();
  });

  it('answers queued without a token, and needs only a title and description', async () => {
    const bodies = fakeGitHub();
    const { userId } = await createTestUser(env);
    const client = await connectDirectWith(userId, noTokenEnv, createExecutionContext());
    const out = await callJson<{ status: string; issue_url: string | null; message: string }>(client, 'report_bug', { title: 'x', description: 'y' });
    expect(out).toMatchObject({ status: 'queued', issue_url: null, message: expect.stringContaining('nothing to retry') });
    expect(bodies).toHaveLength(0);
    await client.close();
  });

  it('refuses a blank title and an unknown severity, and says when the daily limit is reached', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirectWith(userId, noTokenEnv, createExecutionContext());
    expect(await callError(client, 'report_bug', { title: ' ', description: 'y' })).toMatch(/title/);
    expect(await callError(client, 'report_bug', { title: 't', description: 'y', severity: 'critical' })).toMatch(/severity/);
    for (let i = 0; i < REPORTS_PER_DAY; i++) {
      await submitBugReport(noTokenEnv, userId, { source: 'mcp', title: 't', description: 'd', telemetry: {} });
    }
    expect(await callError(client, 'report_bug', { title: 't', description: 'y' })).toMatch(/bug reports a day/);
    await client.close();
  });

  it('files a feature suggestion as an enhancement, and refuses an unknown kind', async () => {
    const bodies = fakeGitHub();
    const { userId } = await createTestUser(env);
    const client = await connectDirectWith(userId, ghEnv, createExecutionContext());
    const out = await callJson<{ id: string; status: string }>(client, 'report_bug', {
      title: 'Four-week protein average', description: 'get_protein_summary could return a 28-day average.', kind: 'feature',
    });
    expect(out.status).toBe('posted');
    expect(bodies[0]!.labels).toEqual(['enhancement', 'from-mcp']);
    expect(bodies[0]!.body).toContain('Eddy feature suggestion');
    expect(await env.DB.prepare('SELECT kind FROM bug_reports WHERE id = ?').bind(out.id).first()).toEqual({ kind: 'feature' });
    expect(await callError(client, 'report_bug', { title: 't', description: 'y', kind: 'idea' })).toMatch(/kind/);
    await client.close();
  });

  it('cuts a huge tool_input instead of failing the report', async () => {
    fakeGitHub();
    const { userId } = await createTestUser(env);
    const client = await connectDirectWith(userId, ghEnv, createExecutionContext());
    const out = await callJson<{ id: string; status: string }>(client, 'report_bug', {
      title: 't', description: 'd', tool_input: { blob: 'x'.repeat(100_000) },
    });
    expect(out.status).toBe('posted');
    const t = await telemetryOf(out.id) as { mcp: { tool_input: string } };
    expect(t.mcp.tool_input).toMatch(/… \(truncated\)$/);
    await client.close();
  });
});
