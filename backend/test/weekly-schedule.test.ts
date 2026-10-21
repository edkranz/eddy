import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { getWeeklySchedule, setWeeklySchedule } from '../src/coach/schedule';
import { loadGtgEngineData } from '../src/gtg/repo';
import { ApiError } from '../src/lib/errors';
import { addDays, isoWeekday } from '../src/lib/zoned';
import type { WeeklySchedule } from '../src/shared/coach';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertWorkout, planDoc, seedTestExercises, setUserSettings } from './m4-fixtures';

type Warning = {
  code: string; message: string; muscle_id?: string; projected_at?: string; time_source?: string;
};
type Written = { planned_workout: { id: string; start_time: string | null }; warnings: Warning[]; start_time_suggestion?: string };

const NOW = () => Date.now();

/** The first date at least `minDays` ahead (UTC, the tests' timezone) whose ISO weekday is `weekday`. */
function futureWeekday(weekday: number, minDays = 8): string {
  let date = new Date(Date.now() + minDays * 86_400_000).toISOString().slice(0, 10);
  while (isoWeekday(date) !== weekday) date = addDays(date, 1);
  return date;
}

async function setup(preferredTrainingTime = '07:00', timezone = 'UTC') {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  await setUserSettings(u.userId, { timezone, preferredTrainingTime });
  return { ...u, ex, client: await connectDirect(u.userId) };
}

const week = (days: WeeklySchedule['days']): WeeklySchedule => ({ days });
const rowCount = async (userId: string) =>
  (await env.DB.prepare('SELECT COUNT(*) AS n FROM weekly_schedule_slots WHERE user_id = ?').bind(userId).first<{ n: number }>())!.n;

describe('the weekly schedule', () => {
  it('replaces the week and reads it back', async () => {
    const { userId, client } = await setup();
    expect(await getWeeklySchedule(env.DB, userId)).toEqual({ days: [] });

    const first = week([
      { weekday: 2, sessions: [{ kind: 'strength', start_time: '18:00', note: 'Heavy day' }, { kind: 'run', run: { type: 'easy', distance_km: 5 }, start_time: '06:30' }] },
      { weekday: 1, sessions: [{ kind: 'run', run: { type: 'long', duration_min: 90 } }] },
      { weekday: 7, sessions: [{ kind: 'rest', note: 'Walk' }] },
    ]);
    const stored = await setWeeklySchedule(env.DB, userId, first, NOW());
    // Weekdays come back in order; a weekday keeps its sessions in the order given; v is added to a run.
    expect(stored).toEqual({
      days: [
        { weekday: 1, sessions: [{ kind: 'run', run: { v: 1, type: 'long', duration_min: 90 } }] },
        { weekday: 2, sessions: [
          { kind: 'strength', start_time: '18:00', note: 'Heavy day' },
          { kind: 'run', run: { v: 1, type: 'easy', distance_km: 5 }, start_time: '06:30' },
        ] },
        { weekday: 7, sessions: [{ kind: 'rest', note: 'Walk' }] },
      ],
    });
    expect(await getWeeklySchedule(env.DB, userId)).toEqual(stored);
    expect(await rowCount(userId)).toBe(4);

    // A second call replaces the whole week; an empty one clears it.
    const second = await setWeeklySchedule(env.DB, userId, week([{ weekday: 3, sessions: [{ kind: 'strength', start_time: '12:15' }] }]), NOW());
    expect(second).toEqual({ days: [{ weekday: 3, sessions: [{ kind: 'strength', start_time: '12:15' }] }] });
    expect(await rowCount(userId)).toBe(1);
    expect(await setWeeklySchedule(env.DB, userId, week([]), NOW())).toEqual({ days: [] });
    expect(await rowCount(userId)).toBe(0);
  });

  it('keeps one account from seeing or replacing another one\'s week', async () => {
    const a = await setup();
    const b = await setup();
    await setWeeklySchedule(env.DB, a.userId, week([{ weekday: 1, sessions: [{ kind: 'strength', start_time: '07:00' }] }]), NOW());
    await setWeeklySchedule(env.DB, b.userId, week([{ weekday: 2, sessions: [{ kind: 'strength', start_time: '08:00' }] }]), NOW());
    expect((await getWeeklySchedule(env.DB, a.userId)).days.map((d) => d.weekday)).toEqual([1]);
    expect((await getWeeklySchedule(env.DB, b.userId)).days.map((d) => d.weekday)).toEqual([2]);
  });

  it('accepts a routine of the account and shows it on the slot', async () => {
    const { userId, client, ex } = await setup();
    const routine = await callJson<{ id: string }>(client, 'create_routine', { name: 'Upper A', doc: planDoc(ex.bench, 3) });
    const { weekly_schedule: res } = await callJson<{ weekly_schedule: WeeklySchedule }>(client, 'set_weekly_schedule', {
      days: [{ weekday: 4, sessions: [{ kind: 'strength', routine_id: routine.id, start_time: '17:00' }] }],
    });
    expect(res.days[0]!.sessions[0]).toEqual({ kind: 'strength', routine_id: routine.id, start_time: '17:00' });
    expect(await getWeeklySchedule(env.DB, userId)).toEqual(res);
  });

  it('rejects rest with another session on the same weekday', async () => {
    const { userId, client } = await setup();
    const bad = week([{ weekday: 5, sessions: [{ kind: 'rest' }, { kind: 'strength' }] }]);
    const err = await setWeeklySchedule(env.DB, userId, bad, NOW()).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(ApiError);
    expect(err).toMatchObject({ status: 400, code: 'rest_conflict' });
    expect(await rowCount(userId)).toBe(0);
    expect(await callError(client, 'set_weekly_schedule', bad)).toMatch(/^rest_conflict: .*weekday 5/);
  });

  it('rejects an unknown routine_id, and leaves the stored week alone', async () => {
    const { userId, client } = await setup();
    await setWeeklySchedule(env.DB, userId, week([{ weekday: 1, sessions: [{ kind: 'strength' }] }]), NOW());
    const bad = week([{ weekday: 2, sessions: [{ kind: 'strength', routine_id: 'no-such-routine' }] }]);
    const err = await setWeeklySchedule(env.DB, userId, bad, NOW()).catch((e: unknown) => e);
    expect(err).toMatchObject({ status: 400, code: 'bad_request' });
    expect((err as Error).message).toMatch(/routine 'no-such-routine' not found; list_routines/);
    expect(await callError(client, 'set_weekly_schedule', bad)).toMatch(/routine 'no-such-routine' not found/);
    expect((await getWeeklySchedule(env.DB, userId)).days.map((d) => d.weekday)).toEqual([1]);
  });

  it('rejects a repeated weekday, a bad time and a run without a target', async () => {
    const { client } = await setup();
    const twice = { days: [{ weekday: 1, sessions: [{ kind: 'strength' }] }, { weekday: 1, sessions: [{ kind: 'run', run: { type: 'easy', distance_km: 5 } }] }] };
    expect(await callError(client, 'set_weekly_schedule', twice)).toMatch(/weekday 1 appears twice/);
    expect(await callError(client, 'set_weekly_schedule', { days: [{ weekday: 1, sessions: [{ kind: 'strength', start_time: '25:00' }] }] })).toMatch(/HH:MM/);
    expect(await callError(client, 'set_weekly_schedule', { days: [{ weekday: 1, sessions: [{ kind: 'run', run: { type: 'easy' } }] }] })).toMatch(/needs a target/);
  });
});

describe('recovery projections use the weekly schedule', () => {
  /** A heavy Monday-evening leg session, then an untimed Tuesday one: the Tuesday plan's time decides the warning. */
  async function monday(client: Awaited<ReturnType<typeof connectDirect>>, squat: string, tuesday: string) {
    await callJson(client, 'create_planned_workout', {
      date: addDays(tuesday, -1), name: 'Legs Monday', doc: planDoc(squat, 8), start_time: '20:00', rationale: 'r',
    });
  }
  const underRecovered = (w: Warning[]) => w.find((x) => x.code === 'under_recovered' && x.muscle_id === 'quads');

  it('an untimed Tuesday plan is projected at the schedule\'s 18:00, not 07:00', async () => {
    const { client, userId, ex } = await setup();
    const tuesday = futureWeekday(2);
    await monday(client, ex.squat, tuesday);

    const before = await callJson<Written>(client, 'create_planned_workout', { date: tuesday, name: 'Legs Tuesday', doc: planDoc(ex.squat, 8), rationale: 'r' });
    expect(underRecovered(before.warnings)).toMatchObject({ projected_at: '07:00', time_source: 'preferred_training_time' });
    const pct = (w: Warning) => Number(/projected (\d+)% recovered/.exec(w.message)![1]);

    await setWeeklySchedule(env.DB, userId, week([{ weekday: 2, sessions: [{ kind: 'strength', start_time: '18:00' }] }]), NOW());
    const after = await callJson<Written>(client, 'create_planned_workout', { date: tuesday, name: 'Legs Tuesday B', doc: planDoc(ex.squat, 8), rationale: 'r' });
    const warning = underRecovered(after.warnings)!;
    expect(warning).toMatchObject({ projected_at: '18:00', time_source: 'weekly_schedule' });
    expect(warning.message).toContain('18:00 (weekly schedule)');
    // 22 h after Monday's session recovers more than 11 h does.
    expect(pct(warning)).toBeGreaterThan(pct(underRecovered(before.warnings)!));

    // The same plan on a weekday without a slot still uses preferred_training_time.
    const wednesday = addDays(tuesday, 1);
    const other = await callJson<Written>(client, 'create_planned_workout', { date: wednesday, name: 'Legs Wednesday', doc: planDoc(ex.squat, 8), rationale: 'r' });
    expect(underRecovered(other.warnings)).toMatchObject({ time_source: 'preferred_training_time' });
  });

  it('a plan with start_time ignores the schedule', async () => {
    const { client, userId, ex } = await setup();
    const tuesday = futureWeekday(2);
    await monday(client, ex.squat, tuesday);
    await setWeeklySchedule(env.DB, userId, week([{ weekday: 2, sessions: [{ kind: 'strength', start_time: '18:00' }] }]), NOW());
    const timed = await callJson<Written>(client, 'create_planned_workout', {
      date: tuesday, name: 'Legs Tuesday', doc: planDoc(ex.squat, 8), start_time: '08:00', rationale: 'r',
    });
    const warning = underRecovered(timed.warnings)!;
    expect(warning).toMatchObject({ projected_at: '08:00', time_source: 'start_time' });
    expect(warning.message).toContain('08:00 (plan start_time)');
  });

  it('places other untimed strength plans and runs at their weekday\'s slot', async () => {
    const { client, userId, ex } = await setup();
    const monday1 = futureWeekday(1);
    const tuesday = addDays(monday1, 1);
    await setWeeklySchedule(env.DB, userId, week([
      { weekday: 1, sessions: [{ kind: 'strength', start_time: '19:00' }] },
      { weekday: 2, sessions: [{ kind: 'run', run: { type: 'tempo', duration_min: 40 }, start_time: '06:00' }] },
    ]), NOW());
    // Untimed legs Monday sit at 19:00; an untimed tempo run Tuesday sits at 06:00: 11 h apart.
    await callJson(client, 'create_planned_workout', { date: monday1, name: 'Legs Monday', doc: planDoc(ex.squat, 8), rationale: 'r' });
    const run = await callJson<Written>(client, 'create_planned_workout', {
      date: tuesday, kind: 'run', run: { type: 'tempo', duration_min: 40 }, rationale: 'r',
    });
    const warning = run.warnings.find((w) => w.code === 'run_leg_spacing')!;
    expect(warning).toMatchObject({ projected_at: '06:00', time_source: 'weekly_schedule' });
    expect(warning.message).toContain('11.0 h from the heavy leg session in plan');
    expect(warning.message).toContain('06:00 (weekly schedule)');
  });

  it('warnings carry projected_at and time_source', async () => {
    const { client, userId, ex } = await setup('09:00');
    const monday1 = futureWeekday(1);
    const tuesday = addDays(monday1, 1);
    // Legs on Monday at 10:00, then a hard run on Tuesday: first untimed (09:00, 23 h later), then with the schedule, then timed.
    await callJson(client, 'create_planned_workout', { date: monday1, name: 'Legs', doc: planDoc(ex.squat, 8), start_time: '10:00', rationale: 'r' });
    const run = (args: Record<string, unknown>) => callJson<Written>(client, 'create_planned_workout', {
      date: tuesday, kind: 'run', run: { type: 'intervals', description: '6 x 800 m' }, rationale: 'r', ...args,
    });
    const preferred = (await run({})).warnings.find((w) => w.code === 'run_leg_spacing')!;
    expect(preferred).toMatchObject({ projected_at: '09:00', time_source: 'preferred_training_time' });
    expect(preferred.message).toContain('09:00 (preferred_training_time)');

    await setWeeklySchedule(env.DB, userId, week([{ weekday: 2, sessions: [{ kind: 'run', run: { type: 'intervals', description: 'x' }, start_time: '07:30' }] }]), NOW());
    const scheduled = (await run({})).warnings.find((w) => w.code === 'run_leg_spacing')!;
    expect(scheduled).toMatchObject({ projected_at: '07:30', time_source: 'weekly_schedule' });

    const timed = (await run({ start_time: '06:45' })).warnings.find((w) => w.code === 'run_leg_spacing')!;
    expect(timed).toMatchObject({ projected_at: '06:45', time_source: 'start_time' });

    // The leg session written after the run is warned about too, with its own time.
    const legs = await callJson<Written>(client, 'create_planned_workout', { date: monday1, name: 'Legs B', doc: planDoc(ex.squat, 8), start_time: '10:00', rationale: 'r' });
    expect(legs.warnings.find((w) => w.code === 'run_leg_spacing')).toMatchObject({ projected_at: '10:00', time_source: 'start_time' });
    // The stored warnings carry the fields too.
    const stored = await callJson<{ planned_workouts: { engine_warnings: Warning[] }[] }>(client, 'get_planned_workouts', { from: monday1, to: monday1 });
    expect(stored.planned_workouts.flatMap((p) => p.engine_warnings).some((w) => w.time_source !== undefined)).toBe(true);
  });
});

describe('each fallback site takes its own slot (#34 - Training time per weekday)', () => {
  const pctOf = (w: Warning | undefined) => (w ? Number(/projected (\d+)% recovered/.exec(w.message)![1]) : 100);

  it('places an untimed hard run at its run slot, not the strength slot or preferred_training_time', async () => {
    // Strength 19:00 and preferred 12:00 on the run's weekday would put it 36 h or 29 h from Monday 07:00 legs; its run slot (06:00) is 23 h.
    const { client, userId, ex } = await setup('12:00');
    const monday1 = futureWeekday(1);
    const tuesday = addDays(monday1, 1);
    await setWeeklySchedule(env.DB, userId, week([{ weekday: 2, sessions: [
      { kind: 'strength', start_time: '19:00' },
      { kind: 'run', run: { type: 'tempo', duration_min: 40 }, start_time: '06:00' },
    ] }]), NOW());
    await callJson(client, 'create_planned_workout', { date: tuesday, kind: 'run', run: { type: 'tempo', duration_min: 40 }, rationale: 'r' });
    const legs = await callJson<Written>(client, 'create_planned_workout', {
      date: monday1, name: 'Legs', doc: planDoc(ex.squat, 8), start_time: '07:00', rationale: 'r',
    });
    const warning = legs.warnings.find((w) => w.code === 'run_leg_spacing')!;
    expect(warning).toBeDefined();
    expect(warning.message).toMatch(/tempo run \(plan .*\) at .*06:00 is 23\.0 h from this heavy leg session/);
    expect(warning).toMatchObject({ projected_at: '07:00', time_source: 'start_time' });
  });

  it('places an untimed earlier strength plan at its weekday slot, which changes the candidate\'s recovery', async () => {
    const scenario = async (scheduled: boolean) => {
      const { client, userId, ex } = await setup('07:00');
      const monday1 = futureWeekday(1);
      const tuesday = addDays(monday1, 1);
      if (scheduled) await setWeeklySchedule(env.DB, userId, week([{ weekday: 1, sessions: [{ kind: 'strength', start_time: '19:00' }] }]), NOW());
      // Monday's legs are untimed: 19:00 with the schedule (12 h before the candidate), else 07:00 (24 h before it).
      await callJson(client, 'create_planned_workout', { date: monday1, name: 'Legs Monday', doc: planDoc(ex.squat, 8), rationale: 'r' });
      const candidate = await callJson<Written>(client, 'create_planned_workout', {
        date: tuesday, name: 'Legs Tuesday', doc: planDoc(ex.squat, 8), start_time: '07:00', rationale: 'r',
      });
      return pctOf(candidate.warnings.find((w) => w.code === 'under_recovered' && w.muscle_id === 'quads'));
    };
    const withSchedule = await scenario(true);
    const withoutSchedule = await scenario(false);
    expect(withSchedule).toBeLessThan(85);
    expect(withSchedule).toBeLessThan(withoutSchedule);
  });
});

describe('a time that is clamped to now', () => {
  it('names no source and carries no projected_at when the plan\'s time has already passed', async () => {
    const { client, userId, ex } = await setup();
    const today = new Date().toISOString().slice(0, 10);
    await insertWorkout(userId, {
      startedAt: new Date(Date.now() - 2 * 3_600_000).toISOString(), exerciseId: ex.squat,
      sets: Array.from({ length: 8 }, () => ({ reps: 5, rir: 2, weightKg: 100 })),
    });
    await setWeeklySchedule(env.DB, userId, week([{ weekday: isoWeekday(today), sessions: [{ kind: 'strength', start_time: '00:00' }] }]), NOW());
    const check = async (args: Record<string, unknown>) => {
      const res = await callJson<Written>(client, 'create_planned_workout', { date: today, name: 'Legs', doc: planDoc(ex.squat, 8), rationale: 'r', ...args });
      const warning = res.warnings.find((w) => w.code === 'under_recovered' && w.muscle_id === 'quads')!;
      expect(warning).toBeDefined();
      expect(warning).not.toHaveProperty('time_source');
      expect(warning).not.toHaveProperty('projected_at');
      expect(warning.message).not.toMatch(/weekly schedule|plan start_time|preferred_training_time/);
    };
    await check({}); // the schedule's 00:00 has passed
    await check({ start_time: '00:00' }); // so has the plan's own
  });
});

describe('a zoned user', () => {
  it('projects at local HH:MM in the user\'s timezone', async () => {
    const { client, userId, ex } = await setup('07:00', 'Australia/Sydney');
    const tuesday = futureWeekday(2);
    await callJson(client, 'create_planned_workout', {
      date: addDays(tuesday, -1), name: 'Legs Monday', doc: planDoc(ex.squat, 8), start_time: '20:00', rationale: 'r',
    });
    const quads = (w: Warning[]) => w.find((x) => x.code === 'under_recovered' && x.muscle_id === 'quads');
    const preferred = await callJson<Written>(client, 'create_planned_workout', { date: tuesday, name: 'Legs A', doc: planDoc(ex.squat, 8), rationale: 'r' });
    expect(quads(preferred.warnings)).toMatchObject({ projected_at: '07:00', time_source: 'preferred_training_time' });
    await setWeeklySchedule(env.DB, userId, week([{ weekday: 2, sessions: [{ kind: 'strength', start_time: '18:00' }] }]), NOW());
    const scheduled = await callJson<Written>(client, 'create_planned_workout', { date: tuesday, name: 'Legs B', doc: planDoc(ex.squat, 8), rationale: 'r' });
    expect(quads(scheduled.warnings)).toMatchObject({ projected_at: '18:00', time_source: 'weekly_schedule' });
    expect(quads(scheduled.warnings)!.message).toContain('18:00 (weekly schedule)');
    const timed = await callJson<Written>(client, 'create_planned_workout', { date: tuesday, name: 'Legs C', doc: planDoc(ex.squat, 8), start_time: '09:30', rationale: 'r' });
    expect(quads(timed.warnings)).toMatchObject({ projected_at: '09:30', time_source: 'start_time' });
  });
});

describe('the other places an untimed plan is placed', () => {
  it('holds GTG prompts for an untimed strength plan at the schedule\'s time', async () => {
    const { client, userId, ex } = await setup();
    const target = addDays(new Date().toISOString().slice(0, 10), 1); // within GTG's two local days
    await callJson(client, 'create_planned_workout', { date: target, name: 'Push', doc: planDoc(ex.bench, 3), rationale: 'r' });
    const at = async () => (await loadGtgEngineData(env.DB, userId, Date.now(), 'UTC', '07:00')).plannedSessions.map((p) => new Date(p.at).toISOString());
    expect(await at()).toEqual([`${target}T07:00:00.000Z`]);
    await setWeeklySchedule(env.DB, userId, week([{ weekday: isoWeekday(target), sessions: [{ kind: 'strength', start_time: '18:30' }] }]), NOW());
    expect(await at()).toEqual([`${target}T18:30:00.000Z`]);
  });
});

describe('start_time_suggestion', () => {
  it('create returns start_time_suggestion when the schedule has a time', async () => {
    const { client, userId, ex } = await setup();
    const tuesday = futureWeekday(2);
    await setWeeklySchedule(env.DB, userId, week([
      { weekday: 2, sessions: [{ kind: 'strength', start_time: '18:00' }, { kind: 'run', run: { type: 'easy', distance_km: 5 }, start_time: '06:30' }] },
      { weekday: 3, sessions: [{ kind: 'strength' }] },
    ]), NOW());

    const untimed = await callJson<Written>(client, 'create_planned_workout', { date: tuesday, name: 'Push', doc: planDoc(ex.bench, 3), rationale: 'r' });
    expect(untimed.start_time_suggestion).toBe('18:00');
    // The suggestion is never applied.
    expect(untimed.planned_workout.start_time).toBeNull();

    const run = await callJson<Written>(client, 'create_planned_workout', { date: tuesday, kind: 'run', run: { type: 'easy', distance_km: 5 }, rationale: 'r' });
    expect(run.start_time_suggestion).toBe('06:30');

    // No suggestion: the plan has a time, the slot has none, no slot, or a rest day.
    const timed = await callJson<Written>(client, 'create_planned_workout', { date: tuesday, name: 'Pull', doc: planDoc(ex.bench, 3), start_time: '12:00', rationale: 'r' });
    expect(timed.start_time_suggestion).toBeUndefined();
    const noTime = await callJson<Written>(client, 'create_planned_workout', { date: addDays(tuesday, 1), name: 'Legs', doc: planDoc(ex.bench, 3), rationale: 'r' });
    expect(noTime.start_time_suggestion).toBeUndefined();
    const noSlot = await callJson<Written>(client, 'create_planned_workout', { date: addDays(tuesday, 2), name: 'Legs', doc: planDoc(ex.bench, 3), rationale: 'r' });
    expect(noSlot.start_time_suggestion).toBeUndefined();
    const rest = await callJson<Written>(client, 'create_planned_workout', { date: addDays(tuesday, 3), kind: 'rest', rationale: 'r' });
    expect(rest.start_time_suggestion).toBeUndefined();
  });

  it('update returns it for a plan that is still untimed', async () => {
    const { client, userId, ex } = await setup();
    const tuesday = futureWeekday(2);
    const plan = await callJson<Written>(client, 'create_planned_workout', { date: tuesday, name: 'Push', doc: planDoc(ex.bench, 3), rationale: 'r' });
    expect(plan.start_time_suggestion).toBeUndefined();
    await setWeeklySchedule(env.DB, userId, week([{ weekday: 2, sessions: [{ kind: 'strength', start_time: '18:00' }] }]), NOW());
    const renamed = await callJson<Written>(client, 'update_planned_workout', { id: plan.planned_workout.id, name: 'Push B' });
    expect(renamed.start_time_suggestion).toBe('18:00');
    const timed = await callJson<Written>(client, 'update_planned_workout', { id: plan.planned_workout.id, start_time: '18:00' });
    expect(timed.start_time_suggestion).toBeUndefined();
  });
});

describe('reading the schedule', () => {
  it('get_training_state returns weekly_schedule', async () => {
    const { client, userId } = await setup();
    expect((await callJson<{ weekly_schedule: WeeklySchedule }>(client, 'get_training_state')).weekly_schedule).toEqual({ days: [] });
    const set = await setWeeklySchedule(env.DB, userId, week([{ weekday: 2, sessions: [{ kind: 'strength', start_time: '18:00' }] }]), NOW());
    expect((await callJson<{ weekly_schedule: WeeklySchedule }>(client, 'get_training_state')).weekly_schedule).toEqual(set);
  });

  it('get_settings returns weekly_schedule too', async () => {
    const { client, userId } = await setup();
    const set = await setWeeklySchedule(env.DB, userId, week([{ weekday: 6, sessions: [{ kind: 'run', run: { type: 'long', distance_km: 18 }, start_time: '07:00' }] }]), NOW());
    expect((await callJson<{ weekly_schedule: WeeklySchedule }>(client, 'get_settings')).weekly_schedule).toEqual(set);
  });

  it('lists set_weekly_schedule as an idempotent write', async () => {
    const { client } = await setup();
    const tool = (await client.listTools()).tools.find((t) => t.name === 'set_weekly_schedule');
    expect(tool).toBeDefined();
    expect(tool?.annotations?.idempotentHint).toBe(true);
    expect(tool?.description).toMatch(/replaces the whole week/);
  });
});
