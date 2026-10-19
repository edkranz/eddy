import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import fixtures from '../../ios/EddyTests/Fixtures/gtg-schedule-cases.json';
import { gtgPromptTimes, gtgSessionWarnings } from '../src/engine/gtg';
import { gtgAnswersConflict, gtgDaySchedule, gtgDayState, gtgDeliveredOutsidePause, minSpacingOf } from '../src/engine/gtg-schedule';
import { localDateOf } from '../src/lib/zoned';
import type { EngineGtgProgram, EngineGtgSet } from '../src/engine/types';
import { createTestUser } from './helpers';
import { T0, makeInput } from './engine-gtg-fixtures';
import { PROGRAM_ID, syncRows, wireGtgSet, wireProgram } from './gtg-helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

type Case = (typeof fixtures)[number] & {
  program: { paused_until?: string };
  sets: { at: string; status: string; program?: string }[];
  day?: { date: string; target: number; done: number; short: number };
  states?: { now: string; due: string | null; upcoming: string[]; planned: number; done: number; still_fit: number; short: number }[];
};

const iso = (ms: number) => new Date(ms).toISOString();

function engineProgram(c: Case): EngineGtgProgram {
  const p = c.program;
  return {
    id: 'p1', exerciseId: 'pullups', repsPerSet: 5, windowStart: p.window_start, windowEnd: p.window_end,
    intervalMin: p.interval_min, weekdays: p.weekdays, active: true,
    scheduleMode: p.schedule_mode as 'rest' | 'fit_window', minSpacingMin: p.min_spacing_min,
    pausedUntil: p.paused_until ? Date.parse(p.paused_until) : null,
  };
}

function engineSets(c: Case): EngineGtgSet[] {
  return c.sets.map((s, i) => ({
    id: `s${i}`, at: Date.parse(s.at), programId: s.program === 'other' ? 'p2' : 'p1', exerciseId: 'pullups', reps: 5,
    status: s.status === 'skipped' ? 'skipped' : 'done',
  }));
}

// The iOS GTGScheduleTests read the same file, so the app's notifications and the engine's projection agree.
describe('adaptive GTG schedule (shared fixtures with iOS GTGSchedule)', () => {
  it.each(fixtures as Case[])('$name', (c) => {
    const times = gtgPromptTimes(engineProgram(c), Date.parse(c.from), Date.parse(c.to), c.timezone, engineSets(c));
    expect(times.map(iso)).toEqual(c.prompts);
    if (c.day) {
      const answers = engineSets(c).filter((s) => s.programId === 'p1');
      const day = gtgDaySchedule(engineProgram(c), c.day.date, c.timezone,
        answers.filter((s) => new Date(s.at).toLocaleDateString('en-CA', { timeZone: c.timezone }) === c.day!.date));
      expect({ date: c.day.date, target: day.target, done: day.done, short: day.short }).toEqual(c.day);
    }
    for (const s of c.states ?? []) {
      const now = Date.parse(s.now);
      const date = localDateOf(now, c.timezone);
      const st = gtgDayState(engineProgram(c), date, c.timezone,
        engineSets(c).filter((x) => x.programId === 'p1' && x.at <= now && localDateOf(x.at, c.timezone) === date),
        now, gtgDeliveredOutsidePause(engineProgram(c).pausedUntil));
      const { now: _now, ...expected } = s;
      expect({ due: st.due === null ? null : iso(st.due), upcoming: st.upcoming.map(iso), planned: st.planned,
        done: st.done, still_fit: st.stillFit, short: st.short }, `${c.name} at ${s.now}`).toEqual(expected);
    }
  });

  it('covers both modes, early and late sets, the window end, a pause and both DST changes', () => {
    const names = (fixtures as Case[]).map((c) => c.name).join('\n');
    for (const word of ['rest:', 'fit_window:', 'late', 'before the 10:00', 'window end', 'do not fit', 'pause', 'spring forward', 'fall back', 'due', 'still fit', '10:30']) {
      expect(names).toContain(word);
    }
  });
});

describe('gtgDaySchedule', () => {
  const base: EngineGtgProgram = {
    id: 'p1', exerciseId: 'pullups', repsPerSet: 5, windowStart: '09:00', windowEnd: '17:00', intervalMin: 60,
    weekdays: [1, 2, 3, 4, 5, 6, 7], active: true,
  };
  const SYD = 'Australia/Sydney';

  it('defaults to rest-based with a 30 min floor when the columns are absent (older rows, older tests)', () => {
    const day = gtgDaySchedule(base, '2026-10-07', SYD, [{ at: Date.parse('2026-10-06T22:30:00.000Z'), status: 'done' }]);
    expect(day.prompts[0]).toBe(Date.parse('2026-10-06T23:30:00.000Z'));
    expect(minSpacingOf(base)).toBe(30);
    expect(minSpacingOf({ ...base, minSpacingMin: 2 })).toBe(10);
    expect(minSpacingOf({ ...base, minSpacingMin: 900 })).toBe(240);
  });

  it('reads an unknown mode as rest', () => {
    const day = gtgDaySchedule({ ...base, scheduleMode: 'smart' as never }, '2026-10-07', SYD,
      [{ at: Date.parse('2026-10-06T22:30:00.000Z'), status: 'done' }]);
    expect(day.prompts[0]).toBe(Date.parse('2026-10-06T23:30:00.000Z'));
  });

  it('fit_window: a set after the window end leaves the rest short and sends nothing', () => {
    const day = gtgDaySchedule({ ...base, scheduleMode: 'fit_window' }, '2026-10-07', SYD,
      [{ at: Date.parse('2026-10-07T06:30:00.000Z'), status: 'done' }]);
    expect(day).toEqual({ prompts: [], target: 9, done: 1, short: 8 });
  });

  it('answering every prompt on time keeps the projected schedule (fit_window to the floored minute)', () => {
    for (const scheduleMode of ['rest', 'fit_window'] as const) {
      const program = { ...base, scheduleMode };
      const first = Date.parse('2026-10-06T22:05:00.000Z');
      const planned = gtgDaySchedule(program, '2026-10-07', SYD, [{ at: first, status: 'done' }]).prompts;
      const answered = [{ at: first, status: 'done' as const }, { at: planned[0]!, status: 'done' as const }];
      const next = gtgDaySchedule(program, '2026-10-07', SYD, answered).prompts;
      expect(next).toHaveLength(planned.length - 1);
      next.forEach((t, i) => expect(Math.abs(t - planned[i + 1]!)).toBeLessThanOrEqual(scheduleMode === 'rest' ? 0 : 60_000));
    }
  });
});

describe('gtgAnswersConflict (notifications §9.3)', () => {
  const t = (hhmm: string) => Date.parse(`2026-10-07T${hhmm}:00.000Z`);

  it('the same prompt answered twice conflicts', () => {
    expect(gtgAnswersConflict({ promptAt: t('00:00'), at: t('00:05') }, { promptAt: t('00:00'), at: t('00:01') })).toBe(true);
  });

  it('two devices showing different prompts for one slot conflict, in either order', () => {
    const a = { promptAt: t('00:20'), at: t('00:21') }; // re-anchored device: 10:20 prompt
    const b = { promptAt: t('00:00'), at: t('00:22') }; // device that had not synced: 10:00 prompt
    expect(gtgAnswersConflict(b, a)).toBe(true);
    expect(gtgAnswersConflict(a, b)).toBe(true);
  });

  it('consecutive prompts answered in turn do not conflict', () => {
    expect(gtgAnswersConflict({ promptAt: t('01:30'), at: t('01:31') }, { promptAt: t('00:00'), at: t('00:30') })).toBe(false);
    expect(gtgAnswersConflict({ promptAt: t('00:00'), at: t('00:30') }, { promptAt: t('01:30'), at: t('01:31') })).toBe(false);
  });

  it('a set without a prompt logged between the prompt and its answer makes the answer stale', () => {
    expect(gtgAnswersConflict({ promptAt: t('00:00'), at: t('00:40') }, { promptAt: null, at: t('00:15') })).toBe(true);
    expect(gtgAnswersConflict({ promptAt: t('00:00'), at: t('00:10') }, { promptAt: null, at: t('00:15') })).toBe(false);
    expect(gtgAnswersConflict({ promptAt: t('00:20'), at: t('00:40') }, { promptAt: null, at: t('00:15') })).toBe(false);
  });
});

describe('engine projection follows the adaptive schedule', () => {
  it('gtg_fatigue counts the prompts left after the last logged set', () => {
    // Fri 2 Oct 09:30 Sydney; pull session Sat 07:00. Grid: 10:00 … 17:00 = 8 prompts. After a set at 09:30
    // (rest-based): 10:30 … 16:30 = 7.
    const now = T0 + 30 * 60_000;
    const program: EngineGtgProgram = {
      id: 'p1', exerciseId: 'pullups', repsPerSet: 5, windowStart: '09:00', windowEnd: '17:00', intervalMin: 60,
      weekdays: [1, 2, 3, 4, 5, 6, 7], active: true,
    };
    const session = { id: 'plan', at: Date.parse('2026-10-02T21:00:00.000Z'), mainExerciseIds: ['pullups'] };
    const heavyLats = { at: T0, muscleId: 'lats', poolA: 2.5, poolB: 0, hardSets: 0 };
    const set: EngineGtgSet = { id: 's', at: now, programId: 'p1', exerciseId: 'pullups', reps: 5, status: 'done' };
    const before = gtgSessionWarnings(makeInput({ now, gtgPrograms: [program] }), [heavyLats], session);
    expect(before[0]?.projectedSets).toBe(8);
    const after = gtgSessionWarnings(makeInput({ now, gtgPrograms: [program], gtgSets: [set] }), [heavyLats], session);
    expect(after[0]?.projectedSets).toBe(7);
  });
});

describe('gtg_programs.schedule_mode and min_spacing_min', () => {
  it('sync round-trips them, keeps them when a row omits them, and validates them', async () => {
    const { accessToken } = await createTestUser(env);
    const ok = await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ schedule_mode: 'fit_window', min_spacing_min: 45 }) }]);
    expect(ok.rejected).toEqual([]);
    expect(ok.changes.find((c) => c.table === 'gtg_programs')?.row).toMatchObject({ schedule_mode: 'fit_window', min_spacing_min: 45 });
    // An older app build pushes the row without the new columns: the stored values stay.
    const older = await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ reps_per_set: 6, updated_at: '2026-10-02T01:00:00.000Z' }) }]);
    expect(older.rejected).toEqual([]);
    const row = await env.DB.prepare('SELECT schedule_mode, min_spacing_min, reps_per_set FROM gtg_programs WHERE id = ?').bind(PROGRAM_ID)
      .first<{ schedule_mode: string; min_spacing_min: number; reps_per_set: number }>();
    expect(row).toEqual({ schedule_mode: 'fit_window', min_spacing_min: 45, reps_per_set: 6 });
    for (const [bad, reason] of [
      [{ schedule_mode: 'smart' }, 'invalid_schedule_mode'],
      [{ schedule_mode: null }, 'invalid_schedule_mode'],
      [{ min_spacing_min: 5 }, 'invalid_min_spacing'],
      [{ min_spacing_min: 241 }, 'invalid_min_spacing'],
      [{ min_spacing_min: 30.5 }, 'invalid_min_spacing'],
      [{ min_spacing_min: null }, 'invalid_min_spacing'],
    ] as const) {
      const res = await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ ...bad, updated_at: '2026-10-02T02:00:00.000Z' }) }]);
      expect(res.rejected.map((r) => r.reason)).toEqual([reason]);
    }
  });

  it('a program synced before the column existed reads as rest-based with a 30 min floor', async () => {
    const { accessToken } = await createTestUser(env);
    const res = await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram() }]);
    expect(res.changes.find((c) => c.table === 'gtg_programs')?.row).toMatchObject({ schedule_mode: 'rest', min_spacing_min: 30 });
  });

  it('create_gtg_program and update_gtg_program set them; get_gtg_summary shows them and the next prompt', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const created = await callJson<{ program: Record<string, unknown> }>(client, 'create_gtg_program', { exercise_id: 'pullups', reps_per_set: 5 });
    expect(created.program).toMatchObject({ schedule_mode: 'rest', min_spacing_min: 30 });
    const fit = await callJson<{ program: Record<string, unknown> }>(client, 'create_gtg_program', {
      exercise_id: 'pushups', reps_per_set: 8, schedule_mode: 'fit_window', min_spacing_min: 20,
    });
    expect(fit.program).toMatchObject({ schedule_mode: 'fit_window', min_spacing_min: 20 });
    const updated = await callJson<{ program: Record<string, unknown> }>(client, 'update_gtg_program', {
      program_id: created.program.id, schedule_mode: 'fit_window', min_spacing_min: 60,
    });
    expect(updated.program).toMatchObject({ schedule_mode: 'fit_window', min_spacing_min: 60 });
    const unchanged = await callJson<{ program: Record<string, unknown> }>(client, 'update_gtg_program', { program_id: created.program.id, reps_per_set: 6 });
    expect(unchanged.program).toMatchObject({ schedule_mode: 'fit_window', min_spacing_min: 60 });
    expect(await callError(client, 'update_gtg_program', { program_id: created.program.id, schedule_mode: 'smart' })).toMatch(/schedule_mode/);
    expect(await callError(client, 'update_gtg_program', { program_id: created.program.id, min_spacing_min: 5 })).toMatch(/min_spacing_min/);
    const summary = await callJson<{ programs: {
      schedule_mode: string; min_spacing_min: number; next_prompt_at: string | null; planned: number; still_fit: number;
      due_since: string | null;
    }[] }>(client, 'get_gtg_summary', {});
    expect(summary.programs.map((p) => [p.schedule_mode, p.min_spacing_min])).toEqual([['fit_window', 60], ['fit_window', 20]]);
    for (const p of summary.programs) {
      expect(p.next_prompt_at === null || Number.isFinite(Date.parse(p.next_prompt_at))).toBe(true);
      expect(Number.isInteger(p.planned) && Number.isInteger(p.still_fit)).toBe(true);
      expect(p.due_since === null || Number.isFinite(Date.parse(p.due_since))).toBe(true);
    }
    await client.close();
  });
});

describe('a prompt answered on two devices with different adaptive schedules (§9.3)', () => {
  const SET_A = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8db1';
  const SET_B = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8db2';
  const SET_C = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8db3';

  it('rejects the stale answer as a duplicate, whichever arrives second', async () => {
    for (const [n, order] of [[SET_A, SET_B], [SET_B, SET_A]].entries()) {
      const { accessToken } = await createTestUser(env);
      const programId = `01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8dc${n}`;
      await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ id: programId }) }]);
      const rows: Record<string, Record<string, unknown>> = {
        // The phone re-anchored on a set at 09:20 and prompted at 10:20; the watch had not synced and prompted at 10:00.
        [SET_A]: wireGtgSet({ id: `${SET_A.slice(0, -1)}${n}`, program_id: programId, prompt_at: '2026-10-01T23:20:00.000Z', at: '2026-10-01T23:21:00.000Z' }),
        [SET_B]: wireGtgSet({ id: `${SET_B.slice(0, -1)}${n + 5}`, program_id: programId, prompt_at: '2026-10-01T23:00:00.000Z', at: '2026-10-01T23:21:30.000Z' }),
      };
      const first = await syncRows(accessToken, [{ table: 'gtg_sets', row: rows[order[0]!]! }]);
      expect(first.rejected).toEqual([]);
      const second = await syncRows(accessToken, [{ table: 'gtg_sets', row: rows[order[1]!]! }]);
      const [firstId, secondId] = [rows[order[0]!]!.id, rows[order[1]!]!.id];
      expect(second.rejected).toEqual([{ table: 'gtg_sets', id: secondId, reason: `duplicate: prompt already answered by ${firstId}` }]);
    }
  });

  it('accepts the next prompt answered after it, sets without a prompt, and answers once the other set is deleted', async () => {
    const { accessToken } = await createTestUser(env);
    await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram() }]);
    const answered = await syncRows(accessToken, [
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: '2026-10-01T23:00:00.000Z', at: '2026-10-01T23:30:00.000Z' }) },
    ]);
    expect(answered.rejected).toEqual([]);
    const next = await syncRows(accessToken, [
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_B, prompt_at: '2026-10-02T00:30:00.000Z', at: '2026-10-02T00:31:00.000Z' }) },
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_C, prompt_at: null, at: '2026-10-01T23:40:00.000Z' }) },
    ]);
    expect(next.rejected).toEqual([]);
    // A tick on Today at 10:45 (no prompt), then an answer to the 10:30 prompt at 10:50 on a device that had not synced.
    const D = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8db4';
    const E = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8db5';
    await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: D, prompt_at: null, at: '2026-10-02T01:45:00.000Z' }) }]);
    const stale = await syncRows(accessToken, [
      { table: 'gtg_sets', row: wireGtgSet({ id: E, prompt_at: '2026-10-02T01:30:00.000Z', at: '2026-10-02T01:50:00.000Z' }) },
    ]);
    expect(stale.rejected).toEqual([{ table: 'gtg_sets', id: E, reason: `duplicate: prompt already answered by ${D}` }]);
    const deletedAt = '2026-10-02T02:00:00.000Z';
    await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: D, prompt_at: null, at: '2026-10-02T01:45:00.000Z', updated_at: deletedAt, deleted_at: deletedAt }) }]);
    const retry = await syncRows(accessToken, [
      { table: 'gtg_sets', row: wireGtgSet({ id: E, prompt_at: '2026-10-02T01:30:00.000Z', at: '2026-10-02T01:50:00.000Z', updated_at: deletedAt }) },
    ]);
    expect(retry.rejected).toEqual([]);
  });

  it('keeps one of two overlapping answers pushed at the same time from two devices', async () => {
    for (let n = 0; n < 5; n++) {
      const { accessToken } = await createTestUser(env);
      const programId = `01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8d${(0xa0 + n).toString(16)}`;
      const [a, b] = [`${SET_A.slice(0, -2)}a${n}`, `${SET_B.slice(0, -2)}b${n}`];
      await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ id: programId }) }]);
      const [phone, watch] = await Promise.all([
        syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: a, program_id: programId, prompt_at: '2026-10-01T23:20:00.000Z', at: '2026-10-01T23:21:00.000Z' }) }]),
        syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: b, program_id: programId, prompt_at: '2026-10-01T23:00:00.000Z', at: '2026-10-01T23:21:30.000Z' }) }]),
      ]);
      const live = await env.DB.prepare('SELECT id FROM gtg_sets WHERE program_id = ? AND deleted_at IS NULL').bind(programId).all<{ id: string }>();
      expect(live.results).toHaveLength(1);
      // The device whose answer lost is told so (and drops its copy, §9.3); the other's answer stands.
      const kept = live.results[0]!.id;
      const lost = kept === a ? b : a;
      expect([...phone.rejected, ...watch.rejected]).toEqual([{ table: 'gtg_sets', id: lost, reason: `duplicate: prompt already answered by ${kept}` }]);
    }
  });

  it('keeps the first of two overlapping answers in one push', async () => {
    const { accessToken } = await createTestUser(env);
    await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram() }]);
    const res = await syncRows(accessToken, [
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_A, prompt_at: '2026-10-01T23:20:00.000Z', at: '2026-10-01T23:21:00.000Z' }) },
      { table: 'gtg_sets', row: wireGtgSet({ id: SET_B, prompt_at: '2026-10-01T23:00:00.000Z', at: '2026-10-01T23:21:30.000Z' }) },
    ]);
    expect(res.rejected).toEqual([{ table: 'gtg_sets', id: SET_B, reason: `duplicate: prompt already answered by ${SET_A}` }]);
    // The dropped answer is a tombstone in the same response's pull, so every device converges on one set.
    expect(res.changes.find((c) => c.table === 'gtg_sets' && c.row.id === SET_B)?.row.deleted_at).toEqual(expect.any(String));
    const live = await env.DB.prepare('SELECT id FROM gtg_sets WHERE program_id = ? AND deleted_at IS NULL').bind(PROGRAM_ID).all<{ id: string }>();
    expect(live.results).toEqual([{ id: SET_A }]);
  });

  it('accepts an overlapping answer pushed with the tombstone of the set that answered first, in either order', async () => {
    const deletedAt = '2026-10-02T00:00:00.000Z';
    for (const [n, tombstoneFirst] of [true, false].entries()) {
      const { accessToken } = await createTestUser(env);
      const programId = `01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8de${n}`;
      const [a, b] = [`${SET_A.slice(0, -2)}e${n}`, `${SET_B.slice(0, -2)}f${n}`];
      await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ id: programId }) }]);
      const first = { program_id: programId, prompt_at: '2026-10-01T23:20:00.000Z', at: '2026-10-01T23:21:00.000Z' };
      await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet({ id: a, ...first }) }]);
      // Offline, the user deleted A and answered an overlapping prompt with B; both reach the server in one push.
      const tombstone = { table: 'gtg_sets', row: wireGtgSet({ id: a, ...first, updated_at: deletedAt, deleted_at: deletedAt }) };
      const answer = { table: 'gtg_sets', row: wireGtgSet({
        id: b, program_id: programId, prompt_at: '2026-10-01T23:00:00.000Z', at: '2026-10-01T23:21:30.000Z', updated_at: deletedAt,
      }) };
      const res = await syncRows(accessToken, tombstoneFirst ? [tombstone, answer] : [answer, tombstone]);
      expect(res.rejected).toEqual([]);
      const live = await env.DB.prepare('SELECT id FROM gtg_sets WHERE program_id = ? AND deleted_at IS NULL').bind(programId).all<{ id: string }>();
      expect(live.results).toEqual([{ id: b }]);
    }
  });
});
