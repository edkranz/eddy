import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { SERVER_INSTRUCTIONS } from '../src/mcp/instructions';
import { buildMorningPlanPrompt } from '../src/mcp/morning-plan';
import { insertActivity } from './health-helpers';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertEquipmentProfile, insertWorkout, planDoc, seedTestExercises, setUserSettings } from './m4-fixtures';

type Warning = { code: string; message: string };
type Plan = {
  id: string; date: string; kind: string; name: string; status: string; doc: Record<string, unknown>; variant_group: string | null;
  equipment_profile_id: string | null; start_time: string | null; remind_before_min: number | null; starts_at: string | null;
  remind_at: string | null; activity_id: string | null; match_locked: boolean; engine_warnings: Warning[]; actual?: Record<string, unknown>;
};
type Written = { kind: string; planned_workout: Plan; warnings: Warning[]; other_plans_on_date?: { id: string; kind: string }[] };

function isoDate(offsetDays: number): string {
  return new Date(Date.now() + offsetDays * 86_400_000).toISOString().slice(0, 10);
}

async function setup(preferredTrainingTime = '07:00') {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  await setUserSettings(u.userId, { timezone: 'UTC', preferredTrainingTime });
  return { ...u, ex, client: await connectDirect(u.userId) };
}

/** Eight hard squat sets: a heavy leg session. */
const heavyLegs = (squat: string) => planDoc(squat, 8);

describe('create_planned_workout by kind (spec 4)', () => {
  it('writes a rest day, a run and a strength session, each with its kind and doc', async () => {
    const { client, ex } = await setup();
    const rest = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(3), kind: 'rest', rest: { note: 'Walk 30 min, mobility optional' }, rationale: 'Four days in a row; legs at 70%.',
    });
    expect(rest.kind).toBe('rest');
    expect(rest.warnings).toEqual([]);
    expect(rest.planned_workout).toMatchObject({
      kind: 'rest', name: 'Rest', status: 'planned', doc: { v: 1, note: 'Walk 30 min, mobility optional' }, starts_at: null, remind_at: null,
      activity_id: null, match_locked: false,
    });

    const run = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(4), kind: 'run', run: { type: 'easy', distance_km: 8, duration_min: 45, pace: { from: '5:15', to: '5:30' }, notes: 'Flat route' },
      start_time: '06:30', remind_before_min: 30, rationale: 'Easy aerobic volume.',
    });
    expect(run.kind).toBe('run');
    expect(run.planned_workout).toMatchObject({
      kind: 'run', name: 'Easy run', start_time: '06:30', remind_before_min: 30,
      starts_at: `${isoDate(4)}T06:30:00.000Z`, remind_at: `${isoDate(4)}T06:00:00.000Z`,
      doc: { v: 1, type: 'easy', distance_km: 8, duration_min: 45, pace: { from: '5:15', to: '5:30' }, notes: 'Flat route' },
    });

    const named = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(4), kind: 'run', name: 'Track session', run: { type: 'intervals', description: '6 x 800 m @ 5k pace' }, rationale: 'Speed.',
    });
    expect(named.planned_workout).toMatchObject({ name: 'Track session', doc: { type: 'intervals', description: '6 x 800 m @ 5k pace' } });
    expect(named.other_plans_on_date).toEqual([expect.objectContaining({ id: run.planned_workout.id, kind: 'run' })]);

    const strength = await callJson<Written>(client, 'create_planned_workout', { date: isoDate(4), name: 'Push', doc: planDoc(ex.bench, 3), rationale: 'Chest fresh.' });
    expect(strength.kind).toBe('strength');
    expect(strength.planned_workout.kind).toBe('strength');

    const listed = await callJson<{ planned_workouts: Plan[] }>(client, 'get_planned_workouts', { from: isoDate(3), to: isoDate(4) });
    expect(listed.planned_workouts.map((p) => p.kind)).toEqual(['rest', 'run', 'run', 'strength']);
    expect(listed.planned_workouts.every((p) => p.actual === undefined)).toBe(true);
  });

  it('explains what each kind needs', async () => {
    const { client, ex } = await setup();
    const date = isoDate(2);
    const err = (args: Record<string, unknown>) => callError(client, 'create_planned_workout', { date, rationale: 'r', ...args });
    expect(await err({ kind: 'run' })).toMatch(/a run plan needs a run object/);
    expect(await err({ kind: 'run', run: { type: 'easy' } })).toMatch(/needs a target/);
    expect(await err({ kind: 'run', run: { type: 'easy', distance_km: 5, pace: { from: '5:00', to: '5:10' }, hr_zone: 2 } })).toMatch(/pace or hr_zone, not both/);
    expect(await err({ kind: 'run', run: { type: 'easy', distance_km: 5 }, doc: planDoc(ex.bench, 2) })).toMatch(/cannot take doc/);
    expect(await err({ name: 'Push' })).toMatch(/a strength plan needs doc/);
    expect(await err({ doc: planDoc(ex.bench, 2) })).toMatch(/name is required/);
    expect(await err({ name: 'Push', doc: planDoc(ex.bench, 2), run: { type: 'easy', distance_km: 5 } })).toMatch(/cannot take run/);
    expect(await err({ kind: 'rest', start_time: '07:00' })).toMatch(/rest days have no start_time/);
    expect(await err({ kind: 'run', run: { type: 'easy', distance_km: 5 }, equipment_profile: 'Gym' })).toMatch(/only to strength plans/);
  });

  it('keeps runs out of variant groups', async () => {
    const { client, userId, ex } = await setup();
    await insertEquipmentProfile(userId, { name: 'Gym', equipment: ['barbell'] });
    const date = isoDate(2);
    expect(await callError(client, 'create_planned_workout', {
      date, kind: 'run', run: { type: 'easy', distance_km: 5 }, variant_group: date, rationale: 'r',
    })).toMatch(/run plans cannot be in a variant group/);
    const { planned_workout: r } = await callJson<Written>(client, 'create_planned_workout', { date, kind: 'run', run: { type: 'easy', distance_km: 5 }, rationale: 'r' });
    expect(await callError(client, 'update_planned_workout', { id: r.id, variant_group: date })).toMatch(/run plans cannot be in a variant group/);

    // A strength variant turned into a run leaves its group and profile.
    const { planned_workout: s } = await callJson<Written>(client, 'create_planned_workout', {
      date, name: 'Legs (gym)', doc: planDoc(ex.squat, 3), variant_group: date, equipment_profile: 'Gym', rationale: 'r',
    });
    const turned = await callJson<Written>(client, 'update_planned_workout', { id: s.id, kind: 'run', run: { type: 'recovery', duration_min: 30 } });
    expect(turned.planned_workout).toMatchObject({ kind: 'run', name: 'Recovery run', variant_group: null, equipment_profile_id: null });
  });
});

describe('rest_conflict (spec 3.4)', () => {
  it('fails a rest day on a date with sessions, and a session on a rest date, and explains the fix', async () => {
    const { client, ex } = await setup();
    const date = isoDate(2);
    const { planned_workout: push } = await callJson<Written>(client, 'create_planned_workout', { date, name: 'Push A', doc: planDoc(ex.bench, 3), rationale: 'r' });
    const restErr = await callError(client, 'create_planned_workout', { date, kind: 'rest', rationale: 'r' });
    expect(restErr).toMatch(/^rest_conflict: /);
    expect(restErr).toContain(`"Push A" (strength, planned, id ${push.id})`);
    expect(restErr).toMatch(/delete_planned_workout/);
    expect(restErr).toMatch(/update_planned_workout with kind "rest"/);

    const restDate = isoDate(3);
    const { planned_workout: rest } = await callJson<Written>(client, 'create_planned_workout', { date: restDate, kind: 'rest', rationale: 'r' });
    for (const args of [
      { name: 'Push B', doc: planDoc(ex.bench, 3) },
      { kind: 'run', run: { type: 'easy', distance_km: 5 } },
    ]) {
      const e = await callError(client, 'create_planned_workout', { date: restDate, rationale: 'r', ...args });
      expect(e, JSON.stringify(args)).toMatch(new RegExp(`^rest_conflict: ${restDate} is a rest day: "Rest" \\(rest, planned, id ${rest.id}\\)`));
    }
    expect(await callError(client, 'create_planned_workout', { date: restDate, kind: 'rest', rationale: 'r' }))
      .toMatch(new RegExp(`^rest_conflict: ${restDate} already has a plan: "Rest" \\(rest, planned, id ${rest.id}\\)`));
    // Moving a session onto the rest date fails the same way.
    expect(await callError(client, 'update_planned_workout', { id: push.id, date: restDate })).toMatch(/^rest_conflict: /);
  });

  it('lets skipped plans share a rest date and turns the only plan of a day into a rest day', async () => {
    const { client, ex } = await setup();
    const date = isoDate(2);
    const { planned_workout: push } = await callJson<Written>(client, 'create_planned_workout', {
      date, name: 'Push A', doc: planDoc(ex.bench, 3), start_time: '17:30', remind_before_min: 30, rationale: 'r',
    });
    const rested = await callJson<Written>(client, 'update_planned_workout', { id: push.id, kind: 'rest', rest: { note: 'Sleep in' } });
    expect(rested.planned_workout).toMatchObject({ kind: 'rest', name: 'Rest', doc: { v: 1, note: 'Sleep in' }, start_time: null, remind_before_min: null });
    expect(rested.warnings).toEqual([]);

    const other = isoDate(5);
    const { planned_workout: legs } = await callJson<Written>(client, 'create_planned_workout', { date: other, name: 'Legs', doc: planDoc(ex.squat, 3), rationale: 'r' });
    await callJson(client, 'update_planned_workout', { id: legs.id, status: 'skipped' });
    const rest = await callJson<Written>(client, 'create_planned_workout', { date: other, kind: 'rest', rationale: 'r' });
    expect(rest.planned_workout.kind).toBe('rest');
    // Back to planned would break the rule.
    expect(await callError(client, 'update_planned_workout', { id: legs.id, status: 'planned' })).toMatch(/^rest_conflict: /);
  });
});

describe('update_planned_workout by kind', () => {
  it('replaces a run description and keeps the default name in step with the type', async () => {
    const { client } = await setup();
    const { planned_workout: r } = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(2), kind: 'run', run: { type: 'easy', distance_km: 8 }, rationale: 'r',
    });
    const u = await callJson<Written>(client, 'update_planned_workout', { id: r.id, run: { type: 'tempo', duration_min: 40, hr_zone: 4 } });
    expect(u.kind).toBe('run');
    expect(u.planned_workout).toMatchObject({ name: 'Tempo run', doc: { v: 1, type: 'tempo', duration_min: 40, hr_zone: 4 } });
    expect(u.planned_workout.doc).not.toHaveProperty('distance_km');
    const renamed = await callJson<Written>(client, 'update_planned_workout', { id: r.id, name: 'Threshold' });
    expect(renamed.planned_workout.name).toBe('Threshold');
    expect((await callJson<Written>(client, 'update_planned_workout', { id: r.id, run: { type: 'long', distance_km: 20 } })).planned_workout.name).toBe('Threshold');
    expect(await callError(client, 'update_planned_workout', { id: r.id, doc: { v: 1, blocks: [] } })).toMatch(/Input validation error|cannot take doc/);
    expect(await callError(client, 'update_planned_workout', { id: r.id, kind: 'strength', doc: planDoc('nope', 1) })).toMatch(/name/);
  });
});

describe('matched runs on get_planned_workouts (spec 4)', () => {
  it('matches a new run plan to a run already imported that day and reports actual', async () => {
    const { client, userId } = await setup();
    const date = '2026-10-01';
    const a = uuidv7();
    await insertActivity(userId, {
      id: a, type: 'run', started_at: `${date}T06:40:00.000Z`, ended_at: `${date}T07:21:00.000Z`, distance_m: 8200, hr_avg: 150.4,
    });
    const created = await callJson<Written>(client, 'create_planned_workout', {
      date, kind: 'run', run: { type: 'easy', distance_km: 8, duration_min: 45 }, start_time: '06:30', rationale: 'r',
    });
    expect(created.planned_workout).toMatchObject({ status: 'done', activity_id: a, match_locked: false });
    const { planned_workouts: [plan] } = await callJson<{ planned_workouts: Plan[] }>(client, 'get_planned_workouts', { from: date, to: date });
    expect(plan!.actual).toEqual({ activity_id: a, distance_km: 8.2, duration_min: 41, pace: '5:00', pace_min_per_km: 5, hr_avg: 150 });
    // Matched runs are done, so they are locked.
    expect(await callError(client, 'update_planned_workout', { id: plan!.id, run: { type: 'easy', distance_km: 10 } })).toMatch(/already done/);
  });

  it('matches an existing run plan when it is moved onto the run\'s date', async () => {
    const { client, userId } = await setup();
    const a = uuidv7();
    await insertActivity(userId, { id: a, type: 'run', started_at: '2026-10-02T18:00:00.000Z', ended_at: '2026-10-02T18:30:00.000Z', distance_m: 5000 });
    const { planned_workout: r } = await callJson<Written>(client, 'create_planned_workout', {
      date: '2026-10-01', kind: 'run', run: { type: 'easy', distance_km: 5 }, rationale: 'r',
    });
    expect(r.activity_id).toBeNull();
    const moved = await callJson<Written>(client, 'update_planned_workout', { id: r.id, date: '2026-10-02' });
    expect(moved.planned_workout).toMatchObject({ status: 'done', activity_id: a });
  });

  it('gives actual pace as "m:ss" per km, rounded to the second', async () => {
    const { client, userId } = await setup();
    const date = '2026-10-01';
    // 8.2 km in 43:30 is 318.3 s/km; 5 km in 29:58 is 359.6 s/km, which rounds up to 6:00.
    const runs: [string, number, string, string, number][] = [
      [uuidv7(), 8200, `${date}T06:40:00.000Z`, `${date}T07:23:30.000Z`, 5.3],
      [uuidv7(), 5000, `${date}T17:00:00.000Z`, `${date}T17:29:58.000Z`, 5.99],
    ];
    for (const [id, distance_m, started_at, ended_at] of runs) {
      await insertActivity(userId, { id, type: 'run', started_at, ended_at, distance_m });
    }
    for (const start_time of ['06:30', '17:00']) {
      await callJson<Written>(client, 'create_planned_workout', { date, kind: 'run', run: { type: 'easy', distance_km: 5 }, start_time, rationale: 'r' });
    }
    const { planned_workouts } = await callJson<{ planned_workouts: Plan[] }>(client, 'get_planned_workouts', { from: date, to: date });
    expect(planned_workouts.map((p) => [p.actual?.pace, p.actual?.pace_min_per_km])).toEqual([['5:18', 5.3], ['6:00', 5.99]]);
  });

  it('describes the units of actual pace on get_planned_workouts', async () => {
    const { client } = await setup();
    const { tools } = await client.listTools();
    const description = tools.find((t) => t.name === 'get_planned_workouts')!.description!;
    expect(description).toMatch(/pace \("m:ss" per km/);
    expect(description).toMatch(/pace_min_per_km \(decimal minutes per km/);
  });

  it('refuses a run or rest plan as a logged workout\'s plan', async () => {
    const { client, ex } = await setup();
    const { planned_workout: r } = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(-1), kind: 'run', run: { type: 'easy', distance_km: 5 }, rationale: 'r',
    });
    const at = new Date(Date.now() - 2 * 3_600_000).toISOString();
    expect(await callError(client, 'log_workout', {
      started_at: at, ended_at: new Date(Date.now() - 3_600_000).toISOString(), planned_workout_id: r.id,
      exercises: [{ exercise_id: ex.bench, sets: [{ reps: 5, weight_kg: 60 }] }],
    })).toMatch(/is a run: runs are not logged as workouts/);
  });
});

describe('get_training_state.upcoming (spec 4)', () => {
  it('lists the next 7 days of plans by date and start time, with each kind', async () => {
    const { client, ex } = await setup();
    await callJson(client, 'create_planned_workout', { date: isoDate(2), kind: 'run', run: { type: 'easy', distance_km: 8 }, start_time: '18:00', rationale: 'r' });
    await callJson(client, 'create_planned_workout', { date: isoDate(2), name: 'Push', doc: planDoc(ex.bench, 3), start_time: '07:00', rationale: 'r' });
    await callJson(client, 'create_planned_workout', { date: isoDate(1), kind: 'rest', rest: { note: 'Walk' }, rationale: 'r' });
    await callJson(client, 'create_planned_workout', { date: isoDate(9), kind: 'rest', rationale: 'r' });
    const state = await callJson<{ upcoming: { date: string; kind: string; name: string; start_time: string | null; run?: unknown; note?: string }[] }>(client, 'get_training_state');
    expect(state.upcoming.map((u) => [u.date, u.kind, u.name])).toEqual([
      [isoDate(1), 'rest', 'Rest'],
      [isoDate(2), 'strength', 'Push'],
      [isoDate(2), 'run', 'Easy run'],
    ]);
    expect(state.upcoming[0]).toMatchObject({ note: 'Walk' });
    expect(state.upcoming[2]).toMatchObject({ run: { v: 1, type: 'easy', distance_km: 8 }, activity_id: null });
  });
});

describe('run_leg_spacing on plans (spec 3.4)', () => {
  const codes = (w: Warning[]) => w.map((x) => x.code);

  it('warns a hard run 23 h after a planned heavy leg session, not 25 h, and not an easy run', async () => {
    const { client, ex } = await setup();
    const d = isoDate(3);
    await callJson(client, 'create_planned_workout', { date: d, name: 'Legs', doc: heavyLegs(ex.squat), start_time: '07:00', rationale: 'r' });
    const near = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(4), kind: 'run', run: { type: 'intervals', description: '6 x 800 m' }, start_time: '06:00', rationale: 'r',
    });
    expect(near.warnings).toEqual([{ code: 'run_leg_spacing', message: expect.stringContaining('23.0 h from the heavy leg session in plan'), projected_at: '06:00', time_source: 'start_time' }]);
    expect(near.planned_workout.engine_warnings.map((w) => w.code)).toEqual(['run_leg_spacing']);
    const far = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(4), kind: 'run', run: { type: 'tempo', duration_min: 30 }, start_time: '08:00', rationale: 'r',
    });
    expect(far.warnings).toEqual([]);
    const easy = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(4), kind: 'run', run: { type: 'easy', distance_km: 6 }, start_time: '06:00', rationale: 'r',
    });
    expect(easy.warnings).toEqual([]);
  });

  it('places untimed plans at preferred_training_time', async () => {
    const { client, ex } = await setup('09:00');
    await callJson(client, 'create_planned_workout', { date: isoDate(3), name: 'Legs', doc: heavyLegs(ex.squat), rationale: 'r' });
    // 09:00 → next day 08:00: 23 h.
    const timed = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(4), kind: 'run', run: { type: 'long', distance_km: 20 }, start_time: '08:00', rationale: 'r',
    });
    expect(timed.warnings[0]!.message).toContain('23.0 h');
    // Both untimed: 09:00 to 09:00 is 24 h, which is not within 24 h.
    const untimed = await callJson<Written>(client, 'create_planned_workout', {
      date: isoDate(4), kind: 'run', run: { type: 'race', distance_km: 10 }, rationale: 'r',
    });
    expect(codes(untimed.warnings)).toEqual([]);
  });

  it('warns a heavy leg session written after a hard run, on the strength plan', async () => {
    const { client, ex } = await setup();
    await callJson(client, 'create_planned_workout', {
      date: isoDate(4), kind: 'run', run: { type: 'tempo', duration_min: 40 }, start_time: '06:00', rationale: 'r',
    });
    const legs = await callJson<Written>(client, 'create_planned_workout', { date: isoDate(3), name: 'Legs', doc: heavyLegs(ex.squat), start_time: '07:00', rationale: 'r' });
    expect(legs.warnings).toContainEqual({ code: 'run_leg_spacing', message: expect.stringContaining('tempo run (plan'), projected_at: '07:00', time_source: 'start_time' });
    const light = await callJson<Written>(client, 'create_planned_workout', { date: isoDate(3), name: 'Legs light', doc: planDoc(ex.squat, 3), start_time: '07:00', rationale: 'r' });
    expect(codes(light.warnings)).not.toContain('run_leg_spacing');
  });

  it('warns a hard run planned soon after heavy legs that were already logged', async () => {
    const { client, userId, ex } = await setup();
    await insertWorkout(userId, {
      startedAt: new Date(Date.now() - 3 * 3_600_000).toISOString(), exerciseId: ex.squat,
      sets: Array.from({ length: 8 }, () => ({ reps: 5, rir: 2, weightKg: 100 })),
    });
    const at = new Date(Date.now() + 12 * 3_600_000);
    const r = await callJson<Written>(client, 'create_planned_workout', {
      date: at.toISOString().slice(0, 10), kind: 'run', run: { type: 'intervals', description: '8 x 400 m' },
      start_time: at.toISOString().slice(11, 16), rationale: 'r',
    });
    expect(r.warnings).toEqual([{
      code: 'run_leg_spacing', message: expect.stringContaining('the heavy leg session logged at'),
      projected_at: at.toISOString().slice(11, 16), time_source: 'start_time',
    }]);
  });
});

describe('instructions for rest days and runs (spec 4)', () => {
  it('tell Claude to write rest days, plan runs by kind, check run_leg_spacing and review planned vs actual runs', () => {
    for (const text of [SERVER_INSTRUCTIONS, buildMorningPlanPrompt('2026-10-08', '2026-10-14', true)]) {
      expect(text).toMatch(/Write (a )?rest days? explicitly/);
      expect(text).toMatch(/never leave a day empty/);
      expect(text).toMatch(/kind:? "run"/);
      expect(text).toContain('run_leg_spacing');
      expect(text).toContain('rest_conflict');
      expect(text).toMatch(/actual/);
    }
  });
});
