import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { gtgPromptTimes } from '../src/engine/gtg';
import type { EngineGtgProgram } from '../src/engine/types';
import { createTestUser } from './helpers';
import { PROGRAM_ID, syncRows, wireGtgSet, wireProgram } from './gtg-helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

const PROMPT = '2026-10-02T03:00:00.000Z';
const SET_A = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8da1';
const SET_B = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8da2';

// Notifications §9.3: two devices answering the same prompt keep one row.
describe('gtg_sets.prompt_at natural key', () => {
  it('rejects a second answer to the same prompt from another device as a duplicate', async () => {
    const { accessToken } = await createTestUser(env);
    await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram() }]);
    const first = await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: PROMPT }) }]);
    expect(first.rejected).toEqual([]);
    // Same instant in another ISO spelling (no milliseconds): normalised before the key is compared.
    const second = await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: SET_B, prompt_at: '2026-10-02T03:00:00Z' }) }]);
    expect(second.rejected).toEqual([{ table: 'gtg_sets', id: SET_B, reason: `duplicate: program_id,prompt_at already used by ${SET_A}` }]);
    const rows = await env.DB.prepare('SELECT id, prompt_at FROM gtg_sets WHERE program_id = ?').bind(PROGRAM_ID).all<{ id: string; prompt_at: string }>();
    expect(rows.results).toEqual([{ id: SET_A, prompt_at: PROMPT }]);
  });

  it('rejects two answers to one prompt in the same push', async () => {
    const { accessToken } = await createTestUser(env);
    const res = await syncRows(accessToken, [
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: PROMPT }) },
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_B, prompt_at: PROMPT }) },
    ]);
    expect(res.rejected.map((r) => r.reason)).toEqual([`duplicate: program_id,prompt_at already used by ${SET_A}`]);
  });

  it('never compares sets without a prompt (Today, MCP, retries) and lets a row update itself', async () => {
    const { accessToken } = await createTestUser(env);
    const res = await syncRows(accessToken, [
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: null }) },
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_B }) },
    ]);
    expect(res.rejected).toEqual([]);
    const later = '2026-10-02T05:00:00.000Z';
    await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: PROMPT }) }]);
    const again = await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: PROMPT, reps: 6, updated_at: later }) }]);
    expect(again.rejected).toEqual([]);
  });

  it('reports a unique-index hit the lookup could not see (a partial row) as a duplicate, keeping one row', async () => {
    const { accessToken } = await createTestUser(env);
    const SET_C = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8da3';
    await syncRows(accessToken, [
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: PROMPT }) },
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_C, prompt_at: null }) },
    ]);
    // No program_id in the row, so the pre-write lookup has no key to compare; the index still refuses the write.
    const res = await syncRows(accessToken, [{
      table: 'gtg_sets', row: { id: SET_C, prompt_at: PROMPT, updated_at: '2026-10-02T05:00:00.000Z' },
    }]);
    expect(res.rejected).toEqual([{ table: 'gtg_sets', id: SET_C, reason: `duplicate: program_id,prompt_at already used by ${SET_A}` }]);
    const rows = await env.DB.prepare('SELECT id FROM gtg_sets WHERE program_id = ? AND prompt_at IS NOT NULL').bind(PROGRAM_ID).all<{ id: string }>();
    expect(rows.results).toEqual([{ id: SET_A }]);
  });

  it('lets another device answer a prompt whose set was deleted (a tombstone holds no key)', async () => {
    const { accessToken } = await createTestUser(env);
    const deletedAt = '2026-10-02T04:00:00.000Z';
    await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: PROMPT }) }]);
    const tombstone = await syncRows(accessToken, [{
      table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: PROMPT, updated_at: deletedAt, deleted_at: deletedAt }),
    }]);
    expect(tombstone.rejected).toEqual([]);
    const answer = await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: SET_B, prompt_at: PROMPT }) }]);
    expect(answer.rejected).toEqual([]);
    const live = await env.DB.prepare('SELECT id FROM gtg_sets WHERE program_id = ? AND deleted_at IS NULL').bind(PROGRAM_ID).all<{ id: string }>();
    expect(live.results).toEqual([{ id: SET_B }]);
    // A tombstone pushed for a third copy of the same prompt is accepted too, and restoring the first copy now
    // collides with the live answer, so sync reports the usual duplicate.
    const SET_C = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8da4';
    const third = await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: SET_C, prompt_at: PROMPT, deleted_at: deletedAt }) }]);
    expect(third.rejected).toEqual([]);
    const restore = await syncRows(accessToken, [{
      table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: PROMPT, updated_at: '2026-10-02T06:00:00.000Z', deleted_at: null }),
    }]);
    expect(restore.rejected).toEqual([{ table: 'gtg_sets', id: SET_A, reason: `duplicate: program_id,prompt_at already used by ${SET_B}` }]);
  });

  it('accepts an answer pushed with the tombstone of the set that held its prompt, in either order', async () => {
    const deletedAt = '2026-10-02T04:00:00.000Z';
    for (const [n, tombstoneFirst] of [true, false].entries()) {
      const { accessToken } = await createTestUser(env);
      const [a, b] = [`${SET_A.slice(0, -2)}e${n}`, `${SET_B.slice(0, -2)}f${n}`];
      await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: a, prompt_at: PROMPT }) }]);
      // Offline, the user deleted A and logged B for the same prompt; both reach the server in one push.
      const tombstone = { table: 'gtg_sets', row: wireGtgSet({ id: a, prompt_at: PROMPT, updated_at: deletedAt, deleted_at: deletedAt }) };
      const answer = { table: 'gtg_sets', row: wireGtgSet({ id: b, prompt_at: PROMPT, updated_at: deletedAt }) };
      const res = await syncRows(accessToken, tombstoneFirst ? [tombstone, answer] : [answer, tombstone]);
      expect(res.rejected).toEqual([]);
      const live = await env.DB.prepare('SELECT id FROM gtg_sets WHERE id IN (?, ?) AND deleted_at IS NULL').bind(a, b).all<{ id: string }>();
      expect(live.results).toEqual([{ id: b }]);
    }
  });

  it('still rejects the answer when the pushed tombstone loses to a newer server copy', async () => {
    const { accessToken } = await createTestUser(env);
    await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: PROMPT, updated_at: '2026-10-02T05:00:00.000Z' }) }]);
    const deletedAt = '2026-10-02T04:00:00.000Z';
    const res = await syncRows(accessToken, [
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: PROMPT, updated_at: deletedAt, deleted_at: deletedAt }) },
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_B, prompt_at: PROMPT, updated_at: deletedAt }) },
    ]);
    expect(res.rejected).toEqual([{ table: 'gtg_sets', id: SET_B, reason: `duplicate: program_id,prompt_at already used by ${SET_A}` }]);
  });

  it('keeps users apart and validates the instant', async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    expect((await syncRows(a.accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: PROMPT }) }])).rejected).toEqual([]);
    const other = await syncRows(b.accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: SET_B, prompt_at: PROMPT }) }]);
    expect(other.rejected).toEqual([]);
    const bad = await syncRows(a.accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8da3', prompt_at: 'soon' }) }]);
    expect(bad.rejected.map((r) => r.reason)).toEqual(['invalid_prompt_at']);
  });

  it('accepts only a full ISO instant with seconds and Z or an offset', async () => {
    const { accessToken } = await createTestUser(env);
    const id = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8da3';
    // Strings Date() would read anyway: an epoch-ish number, a bare date, a local time with no offset, no seconds.
    for (const prompt_at of ['1', '2026-10-02', '2026-10-02T03:00:00', '2026-10-02T03:00Z', '2026-10-02 03:00:00Z', '2026-02-30T03:00:00Z', 1759374000000]) {
      const res = await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id, prompt_at }) }]);
      expect(res.rejected.map((r) => r.reason), String(prompt_at)).toEqual(['invalid_prompt_at']);
    }
    const ok = await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id, prompt_at: '2026-10-02T13:00:00+10:00' }) }]);
    expect(ok.rejected).toEqual([]);
    expect(ok.changes.find((c) => c.table === 'gtg_sets')?.row.prompt_at).toBe(PROMPT);
  });
});

// Notifications §9.4: a manual pause, synced from the app or set by Claude.
describe('gtg_programs.paused_until', () => {
  const program = (o: Partial<EngineGtgProgram> = {}): EngineGtgProgram => ({
    id: 'p1', exerciseId: 'pullups', repsPerSet: 5, windowStart: '09:00', windowEnd: '12:00',
    intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7], active: true, ...o,
  });
  const from = Date.parse('2026-10-01T14:00:00.000Z'); // Fri 2 Oct 00:00 Sydney
  const to = from + 86_400_000;

  it('skips engine prompts before the pause ends; a past pause changes nothing', () => {
    const all = gtgPromptTimes(program(), from, to, 'Australia/Sydney');
    expect(all).toHaveLength(4);
    const paused = gtgPromptTimes(program({ pausedUntil: Date.parse('2026-10-02T00:30:00.000Z') }), from, to, 'Australia/Sydney');
    expect(paused.map((t) => new Date(t).toISOString())).toEqual(['2026-10-02T01:00:00.000Z', '2026-10-02T02:00:00.000Z']);
    expect(gtgPromptTimes(program({ pausedUntil: from - 1 }), from, to, 'Australia/Sydney')).toEqual(all);
    expect(gtgPromptTimes(program({ pausedUntil: null }), from, to, 'Australia/Sydney')).toEqual(all);
  });

  it('syncs, normalises and validates the column', async () => {
    const { accessToken } = await createTestUser(env);
    const ok = await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ paused_until: '2026-10-03T00:00:00+10:00' }) }]);
    expect(ok.rejected).toEqual([]);
    expect(ok.changes.find((c) => c.table === 'gtg_programs')?.row.paused_until).toBe('2026-10-02T14:00:00.000Z');
    for (const paused_until of ['tomorrow', '2026-10-03', '2026-10-03T00:00:00', '1']) {
      const bad = await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ paused_until, updated_at: '2026-10-02T01:00:00.000Z' }) }]);
      expect(bad.rejected.map((r) => r.reason), paused_until).toEqual(['invalid_paused_until']);
    }
  });

  it('is set by update_gtg_program as an instant, "tomorrow" or null, and shown by get_gtg_summary', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const { program: p } = await callJson<{ program: { id: string } }>(client, 'create_gtg_program', { exercise_id: 'pullups', reps_per_set: 5 });
    expect((p as Record<string, unknown>).paused_until).toBeNull();

    const tomorrow = await callJson<{ program: { paused_until: string }; note: string }>(client, 'update_gtg_program', { program_id: p.id, paused_until: 'tomorrow' });
    const until = Date.parse(tomorrow.program.paused_until);
    expect(until).toBeGreaterThan(Date.now());
    expect(until - Date.now()).toBeLessThanOrEqual(25 * 3_600_000);
    // Next local midnight in the test user's timezone (Australia/Sydney by default).
    expect(new Intl.DateTimeFormat('en-AU', { timeZone: 'Australia/Sydney', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(until)).toBe('00:00');
    expect(tomorrow.note).toMatch(/Paused until/);

    const summary = await callJson<{ programs: { paused_until: string | null; active: boolean }[] }>(client, 'get_gtg_summary', {});
    expect(summary.programs[0]).toMatchObject({ paused_until: tomorrow.program.paused_until, active: true });

    const at = new Date(Date.now() + 3 * 3_600_000).toISOString();
    expect((await callJson<{ program: { paused_until: string } }>(client, 'update_gtg_program', { program_id: p.id, paused_until: at })).program.paused_until).toBe(at);
    expect(await callError(client, 'update_gtg_program', { program_id: p.id, paused_until: new Date(Date.now() - 60_000).toISOString() }))
      .toBe('paused_until is in the past; pass null to resume');
    expect((await callJson<{ program: { paused_until: string | null } }>(client, 'update_gtg_program', { program_id: p.id, paused_until: null })).program.paused_until).toBeNull();
    // Other updates keep a pause.
    await callJson(client, 'update_gtg_program', { program_id: p.id, paused_until: at });
    expect((await callJson<{ program: { paused_until: string } }>(client, 'update_gtg_program', { program_id: p.id, reps_per_set: 6 })).program.paused_until).toBe(at);
    await client.close();
  });

  it("create_gtg_program fills an omitted window from the user's notification defaults", async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    await callJson(client, 'update_settings', { notifications: { gtg: { default_window: { start: '10:00', end: '16:00', interval_min: 90 } } } });
    const r = await callJson<{ program: Record<string, unknown> }>(client, 'create_gtg_program', { exercise_id: 'pullups', reps_per_set: 5, window_end: '15:00' });
    expect(r.program).toMatchObject({ window_start: '10:00', window_end: '15:00', interval_min: 90 });
    await client.close();
  });
});
