import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import fixtures from '../../ios/EddyTests/Fixtures/plan-time-cases.json';
import { writeSyncedRow } from '../src/db/server-write';
import { loadGtgEngineData } from '../src/gtg/repo';
import { planStartEpoch } from '../src/lib/zoned';
import { validatePlanForUser } from '../src/plans/validation-service';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { apiFetch, planDoc, seedTestExercises, setUserSettings } from './m4-fixtures';

type Plan = {
  id: string; status: string; date: string; start_time: string | null; remind_before_min: number | null;
  starts_at: string | null; remind_at: string | null;
};
type Written = { planned_workout: Plan; warnings: unknown[]; note?: string };

function isoDate(offsetDays: number): string {
  return new Date(Date.now() + offsetDays * 86_400_000).toISOString().slice(0, 10);
}

async function setup(timezone = 'UTC') {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  await setUserSettings(u.userId, { timezone, preferredTrainingTime: '07:00' });
  return { ...u, ex, client: await connectDirect(u.userId) };
}

// The iOS PlanTimeTests read the same file, so the device and the server place a plan at the same instant.
describe('planStartEpoch (shared fixtures with iOS PlanTime)', () => {
  it.each(fixtures)('$date $start_time in $timezone is $starts_at ($note)', (c) => {
    expect(new Date(planStartEpoch(c.date, c.start_time, c.timezone)).toISOString()).toBe(c.starts_at);
  });
});

describe('planned workout start_time and remind_before_min (MCP)', () => {
  it('stores both and returns the derived starts_at and remind_at', async () => {
    const { client, ex } = await setup('Australia/Sydney');
    const date = '2030-10-07';
    const r = await callJson<Written>(client, 'create_planned_workout', {
      date, name: 'Push A', doc: planDoc(ex.bench, 3), rationale: 'Chest fresh.', start_time: '17:30', remind_before_min: 30,
    });
    expect(r.planned_workout).toMatchObject({
      start_time: '17:30', remind_before_min: 30, starts_at: '2030-10-07T06:30:00.000Z', remind_at: '2030-10-07T06:00:00.000Z',
    });
    const listed = await callJson<{ planned_workouts: Plan[] }>(client, 'get_planned_workouts', { from: date, to: date });
    expect(listed.planned_workouts[0]).toMatchObject({ start_time: '17:30', remind_before_min: 30, remind_at: '2030-10-07T06:00:00.000Z' });

    // 1440 = 24 hours before the start; untimed plans derive nothing.
    const dayBefore = await callJson<Written>(client, 'update_planned_workout', { id: r.planned_workout.id, remind_before_min: 1440 });
    expect(dayBefore.planned_workout.remind_at).toBe('2030-10-06T06:30:00.000Z');
    const untimed = await callJson<Written>(client, 'create_planned_workout', { date, name: 'Pull', doc: planDoc(ex.bench, 2), rationale: 'r' });
    expect(untimed.planned_workout).toMatchObject({ start_time: null, remind_before_min: null, starts_at: null, remind_at: null });
  });

  it('places a start time in a DST gap one hour later', async () => {
    const { client, ex } = await setup('Australia/Sydney');
    const r = await callJson<Written>(client, 'create_planned_workout', {
      date: '2026-10-04', name: 'Early', doc: planDoc(ex.bench, 2), rationale: 'r', start_time: '02:30',
    });
    expect(r.planned_workout.starts_at).toBe('2026-10-03T16:30:00.000Z');
  });

  it('rejects bad times, bad reminders and a reminder without a start time', async () => {
    const { client, ex } = await setup();
    const base = { date: isoDate(2), name: 'X', doc: planDoc(ex.bench, 2), rationale: 'r' };
    expect(await callError(client, 'create_planned_workout', { ...base, start_time: '5pm' })).toMatch(/start_time must be a 24-hour local time HH:MM/);
    expect(await callError(client, 'create_planned_workout', { ...base, start_time: '24:00' })).toMatch(/start_time must be/);
    expect(await callError(client, 'create_planned_workout', { ...base, start_time: '17:00', remind_before_min: 1441 })).toMatch(/remind_before_min must be 0-1440/);
    expect(await callError(client, 'create_planned_workout', { ...base, start_time: '17:00', remind_before_min: 2.5 })).toMatch(/remind_before_min must be 0-1440/);
    expect(await callError(client, 'create_planned_workout', { ...base, remind_before_min: 30 }))
      .toBe('remind_before_min needs start_time; set start_time too, or pass remind_before_min: null');

    const { planned_workout: p } = await callJson<Written>(client, 'create_planned_workout', base);
    expect(await callError(client, 'update_planned_workout', { id: p.id, remind_before_min: 15 })).toMatch(/remind_before_min needs start_time/);
    expect(await callError(client, 'update_planned_workout', { id: p.id, start_time: null, remind_before_min: 15 })).toMatch(/remind_before_min needs start_time/);
  });

  it('clears the reminder with the start time, and says so', async () => {
    const { client, ex } = await setup();
    const { planned_workout: p } = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(2), name: 'X', doc: planDoc(ex.bench, 2), rationale: 'r', start_time: '18:00', remind_before_min: 60,
    });
    const moved = await callJson<Written>(client, 'update_planned_workout', { id: p.id, start_time: '19:00' });
    expect(moved.planned_workout).toMatchObject({ start_time: '19:00', remind_before_min: 60 });
    expect(moved.note).toBeUndefined();
    const noReminder = await callJson<Written>(client, 'update_planned_workout', { id: p.id, remind_before_min: null });
    expect(noReminder.planned_workout).toMatchObject({ start_time: '19:00', remind_before_min: null, remind_at: null });
    await callJson(client, 'update_planned_workout', { id: p.id, remind_before_min: 0 });
    const cleared = await callJson<Written>(client, 'update_planned_workout', { id: p.id, start_time: null });
    expect(cleared.planned_workout).toMatchObject({ start_time: null, remind_before_min: null, starts_at: null });
    expect(cleared.note).toMatch(/remind_before_min was cleared too/);
  });

  it('locks the time and reminder of started and done plans, but not of skipped ones', async () => {
    const { client, ex } = await setup();
    const { planned_workout: p } = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(1), name: 'X', doc: planDoc(ex.bench, 2), rationale: 'r', start_time: '18:00',
    });
    await callJson(client, 'update_planned_workout', { id: p.id, status: 'skipped' });
    const skipped = await callJson<Written>(client, 'update_planned_workout', { id: p.id, start_time: '18:30', remind_before_min: 10 });
    expect(skipped.planned_workout).toMatchObject({ status: 'skipped', start_time: '18:30', remind_before_min: 10 });
    for (const status of ['started', 'done']) {
      await env.DB.prepare('UPDATE planned_workouts SET status = ? WHERE id = ?').bind(status, p.id).run();
      expect(await callError(client, 'update_planned_workout', { id: p.id, start_time: '19:00' })).toMatch(new RegExp(`already ${status}.*start time and reminder`));
      expect(await callError(client, 'update_planned_workout', { id: p.id, remind_before_min: null })).toMatch(/already/);
      // Passing the stored values back is not a change.
      expect((await callJson<Written>(client, 'update_planned_workout', { id: p.id, start_time: '18:30' })).planned_workout.start_time).toBe('18:30');
    }
  });

  it("never changes another user's plan", async () => {
    const a = await setup();
    const b = await setup();
    const { planned_workout: p } = await callJson<Written>(a.client, 'create_planned_workout', {
      date: isoDate(1), name: 'X', doc: planDoc(a.ex.bench, 2), rationale: 'r',
    });
    expect(await callError(b.client, 'update_planned_workout', { id: p.id, start_time: '06:00' })).toMatch(/not found/);
  });

  it('describes the new fields to Claude', async () => {
    const { client } = await setup();
    const { tools } = await client.listTools();
    for (const name of ['create_planned_workout', 'update_planned_workout']) {
      const tool = tools.find((t) => t.name === name)!;
      expect(tool.description).toMatch(/start_time/);
      expect(Object.keys((tool.inputSchema as { properties: Record<string, unknown> }).properties)).toEqual(
        expect.arrayContaining(['start_time', 'remind_before_min']),
      );
    }
    // The lock covers the time and reminder too (updatePlannedWorkout returns 409 for them), but not a started plan's doc.
    expect(tools.find((t) => t.name === 'update_planned_workout')!.description)
      .toMatch(/started keeps its status, kind, date, equipment profile, variant_group, start_time and remind_before_min, but you can still replace a strength plan's doc/);
  });
});

describe('planned_workouts start_time sync', () => {
  const id = '01927d6e-8f00-7000-8000-0000000000a1';
  const doc = planDoc('barbell-bench-press-medium-grip', 1);
  const row = (updatedAt: string, extra: Record<string, unknown> = {}) => ({
    id, date: '2026-10-01', name: 'Push A', status: 'planned', created_by: 'user', rationale: null, equipment_profile_id: null,
    variant_group: null, doc, engine_warnings: [], created_at: '2026-09-30T21:00:00.000Z', updated_at: updatedAt, deleted_at: null, ...extra,
  });
  async function push(token: string, r: Record<string, unknown>) {
    const res = await apiFetch('/v1/sync', token, { method: 'POST', body: JSON.stringify({ cursor: 0, changes: [{ table: 'planned_workouts', row: r }] }) });
    return res.json<{ rejected: { reason: string }[] }>();
  }

  it('validates the fields with the §6.3 rules', async () => {
    const { accessToken } = await createTestUser(env);
    const t = '2026-09-30T21:00:00.000Z';
    const reasons = async (extra: Record<string, unknown>) => (await push(accessToken, row(t, extra))).rejected.map((r) => r.reason);
    expect(await reasons({ start_time: '7pm' })).toEqual(['invalid_start_time']);
    expect(await reasons({ start_time: 1730 })).toEqual(['invalid_start_time']);
    expect(await reasons({ start_time: '17:30', remind_before_min: -1 })).toEqual(['invalid_reminder']);
    expect(await reasons({ start_time: '17:30', remind_before_min: 1441 })).toEqual(['invalid_reminder']);
    expect(await reasons({ start_time: null, remind_before_min: 30 })).toEqual(['invalid_reminder']);
    expect(await reasons({ remind_before_min: 30 })).toEqual(['invalid_reminder']);
    expect(await reasons({ start_time: '17:30', remind_before_min: 30 })).toEqual([]);
    expect(await reasons({ start_time: null, remind_before_min: null })).toEqual([]);
  });

  it('keeps the stored time and reminder when an older build pushes a status change without them', async () => {
    const { accessToken } = await createTestUser(env);
    await push(accessToken, row('2026-09-30T21:00:00.000Z', { start_time: '17:30', remind_before_min: 30 }));
    await push(accessToken, row('2026-09-30T22:00:00.000Z', { status: 'skipped' }));
    const stored = await env.DB.prepare('SELECT status, start_time, remind_before_min FROM planned_workouts WHERE id = ?').bind(id)
      .first<{ status: string; start_time: string; remind_before_min: number }>();
    expect(stored).toEqual({ status: 'skipped', start_time: '17:30', remind_before_min: 30 });
  });

  it('clears the stored reminder when a push clears start_time without sending remind_before_min', async () => {
    const { accessToken } = await createTestUser(env);
    await push(accessToken, row('2026-09-30T21:00:00.000Z', { start_time: '17:30', remind_before_min: 30 }));
    expect((await push(accessToken, row('2026-09-30T22:00:00.000Z', { start_time: null }))).rejected).toEqual([]);
    const stored = await env.DB.prepare('SELECT start_time, remind_before_min FROM planned_workouts WHERE id = ?').bind(id)
      .first<{ start_time: string | null; remind_before_min: number | null }>();
    expect(stored).toEqual({ start_time: null, remind_before_min: null });
  });
});

describe('server validation places timed plans at their start_time (§6.5)', () => {
  const NOW = Date.parse('2026-10-01T06:00:00.000Z');

  it('validates the candidate at start_time, else at preferred_training_time', async () => {
    const { userId, ex } = await setup('Australia/Sydney');
    const timed = await validatePlanForUser(env.DB, userId, { date: '2026-10-05', doc: planDoc(ex.bench, 2), profile: null, startTime: '17:30' }, NOW);
    expect(new Date(timed.at).toISOString()).toBe('2026-10-05T06:30:00.000Z');
    const untimed = await validatePlanForUser(env.DB, userId, { date: '2026-10-05', doc: planDoc(ex.bench, 2), profile: null }, NOW);
    expect(new Date(untimed.at).toISOString()).toBe('2026-10-04T20:00:00.000Z');
  });

  it('accepts start_time on POST /v1/plans/validate', async () => {
    const { accessToken, ex } = await setup();
    const res = await apiFetch('/v1/plans/validate', accessToken, {
      method: 'POST', body: JSON.stringify({ date: isoDate(1), doc: planDoc(ex.bench, 2), start_time: '18:00' }),
    });
    expect(res.status).toBe(200);
    // null means untimed, as on a stored plan: validated at preferred_training_time.
    const untimed = await apiFetch('/v1/plans/validate', accessToken, {
      method: 'POST', body: JSON.stringify({ date: isoDate(1), doc: planDoc(ex.bench, 2), start_time: null }),
    });
    expect(untimed.status).toBe(200);
    const bad = await apiFetch('/v1/plans/validate', accessToken, {
      method: 'POST', body: JSON.stringify({ date: isoDate(1), doc: planDoc(ex.bench, 2), start_time: '6pm' }),
    });
    expect(bad.status).toBe(400);
  });

  async function insertPlan(userId: string, date: string, doc: unknown, extra: Record<string, unknown> = {}): Promise<string> {
    const id = crypto.randomUUID();
    await writeSyncedRow(env.DB, userId, 'planned_workouts', {
      id, date, name: 'P', status: 'planned', created_by: 'claude', rationale: 'r', equipment_profile_id: null,
      variant_group: null, doc, engine_warnings: [], start_time: null, remind_before_min: null, ...extra,
    });
    return id;
  }
  const codes = (w: { code: string; muscle_id?: string }[]) => w.map((x) => `${x.code}:${x.muscle_id ?? ''}`);

  it('projects an earlier session on the same day, but not the plan itself or its alternatives', async () => {
    const { userId, ex } = await setup('UTC');
    const date = '2026-10-05';
    const candidate = { date, doc: planDoc(ex.bench, 3), profile: null, startTime: '18:00' };
    const morning = await insertPlan(userId, date, planDoc(ex.bench, 8), { start_time: '07:00', variant_group: 'home-or-gym' });
    expect(codes((await validatePlanForUser(env.DB, userId, candidate, NOW)).warnings)).toContain('under_recovered:chest');
    // Moving the morning plan itself to 18:00, or adding an alternative to it, must not count it against itself.
    expect(codes((await validatePlanForUser(env.DB, userId, { ...candidate, excludePlanId: morning }, NOW)).warnings))
      .not.toContain('under_recovered:chest');
    expect(codes((await validatePlanForUser(env.DB, userId, { ...candidate, variantGroup: 'home-or-gym' }, NOW)).warnings))
      .not.toContain('under_recovered:chest');
    // A later session that day is not projected into the candidate's fatigue.
    expect(codes((await validatePlanForUser(env.DB, userId, { ...candidate, startTime: '06:00' }, NOW)).warnings))
      .not.toContain('under_recovered:chest');
  });

  it('checks straight-arm spacing against a later session on the same day', async () => {
    const { userId } = await setup('UTC');
    const lever = { v: 1 as const, blocks: [{ kind: 'main' as const, items: [{ exercise_id: 'tuck-front-lever', sets: [{ type: 'normal' as const, hold_s: 10 }] }] }] };
    await insertPlan(userId, '2026-10-05', lever, { start_time: '18:00' });
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-05', doc: lever, profile: null, startTime: '07:00' }, NOW);
    expect(r.warnings.map((w) => w.code)).toContain('straight_arm_spacing');
  });

  it('feeds GTG warnings the plan start_time', async () => {
    const { userId, ex } = await setup('UTC');
    const now = Date.parse('2026-10-01T06:00:00.000Z');
    for (const [date, start] of [['2026-10-01', '17:45'], ['2026-10-02', null]] as const) {
      await writeSyncedRow(env.DB, userId, 'planned_workouts', {
        id: crypto.randomUUID(), date, name: 'P', status: 'planned', created_by: 'claude', rationale: 'r', equipment_profile_id: null,
        variant_group: null, doc: planDoc(ex.bench, 2), engine_warnings: [], start_time: start, remind_before_min: null,
      });
    }
    const { plannedSessions } = await loadGtgEngineData(env.DB, userId, now, 'UTC', '07:00');
    expect(plannedSessions.map((s) => new Date(s.at).toISOString()).sort()).toEqual(['2026-10-01T17:45:00.000Z', '2026-10-02T07:00:00.000Z']);
  });
});
