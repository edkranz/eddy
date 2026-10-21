import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { HistoryExercise, HistorySet, HistoryWorkout } from '../src/workouts/history';
import { omitNulls, summarizeHistory } from '../src/workouts/history-summary';
import { createTestUser } from './helpers';
import { callJson, connectDirect } from './mcp-harness';
import { insertWorkout, seedTestExercises, setUserSettings } from './m4-fixtures';

let n = 0;
const set = (p: Partial<HistorySet> = {}): HistorySet => ({
  id: `s${++n}`, type: 'normal', side: null, weight_kg: null, added_kg: null, assist_kg: null, reps: null, hold_s: null,
  duration_s: null, distance_m: null, rir: null, rir_estimated: false, completed_at: '2026-10-14T06:03:00.000Z', ...p,
});
const exercise = (sets: HistorySet[], p: Partial<HistoryExercise> = {}): HistoryExercise => ({
  workout_exercise_id: `we${++n}`, exercise_id: 'ex_bench', name: 'Bench Press', superset: null, notes: null, plan_notes: null,
  excluded: false, sets, ...p,
});
const workout = (exercises: HistoryExercise[], p: Partial<HistoryWorkout> = {}): HistoryWorkout => ({
  id: `w${++n}`, name: 'Push', started_at: '2026-10-14T06:00:00.000Z', ended_at: '2026-10-14T07:00:00.000Z', source: 'app',
  routine_id: null, planned_workout_id: null, equipment_profile_id: null, notes: null, exercises, ...p,
});
const setsOf = (sets: HistorySet[]) => summarizeHistory([workout([exercise(sets)])], new Map(), 'UTC')[0]!.exercises[0]!.sets;

describe('summarizeHistory', () => {
  it('formats each tracking type', () => {
    expect(setsOf([set({ weight_kg: 30, reps: 10 })])).toBe('30x10');
    expect(setsOf([set({ weight_kg: 22.5, reps: 8 })])).toBe('22.5x8');
    expect(setsOf([set({ reps: 10 })])).toBe('10');
    expect(setsOf([set({ added_kg: 10, reps: 5 })])).toBe('+10x5');
    expect(setsOf([set({ assist_kg: 20, reps: 5 })])).toBe('-20x5');
    expect(setsOf([set({ hold_s: 45 })])).toBe('45s');
    expect(setsOf([set({ weight_kg: 16, hold_s: 40 })])).toBe('16kg 40s');
    expect(setsOf([set({ side: 'left', reps: 10 }), set({ side: 'right', reps: 9 })])).toBe('L 10 / R 9');
    expect(setsOf([set({ side: 'left', hold_s: 30 }), set({ side: 'right', hold_s: 28 })])).toBe('L 30s / R 28s');
    expect(setsOf([set({ distance_m: 400, duration_s: 150 })])).toBe('400m 2:30');
    expect(setsOf([set({ weight_kg: 20, distance_m: 40, duration_s: 30 })])).toBe('20kg 40m 0:30');
    expect(setsOf([set({ weight_kg: 30, reps: 10, rir: 2 })])).toBe('30x10 @2');
    expect(setsOf([set({ weight_kg: 30, reps: 10, rir: 2 }), set({ weight_kg: 30, reps: 9, rir: 1 })])).toBe('30x10 @2, 30x9 @1');
  });

  it('appends a non-normal set type after the RIR', () => {
    expect(setsOf([set({ weight_kg: 30, reps: 10, rir: 0, type: 'failure' })])).toBe('30x10 @0 failure');
    expect(setsOf([set({ weight_kg: 30, reps: 8, type: 'drop' }), set({ weight_kg: 20, reps: 8, type: 'negative' })])).toBe('30x8 drop, 20x8 negative');
  });

  it('shows both sides when their RIR or type differ, one suffix when they agree', () => {
    const lr = (l: Partial<HistorySet>, r: Partial<HistorySet>) => setsOf([set({ side: 'left', reps: 10, ...l }), set({ side: 'right', reps: 9, ...r })]);
    expect(lr({ rir: 1 }, { rir: 2 })).toBe('L 10 @1 / R 9 @2');
    expect(lr({ rir: 2 }, { rir: 2 })).toBe('L 10 / R 9 @2');
    expect(lr({ rir: 1 }, {})).toBe('L 10 @1 / R 9');
    expect(lr({ type: 'failure' }, {})).toBe('L 10 failure / R 9');
  });

  it('never prints :60 for fractional seconds', () => {
    expect(setsOf([set({ distance_m: 400, duration_s: 119.6 })])).toBe('400m 2:00');
    expect(setsOf([set({ distance_m: 400, duration_s: 59.5 })])).toBe('400m 1:00');
  });

  it('compresses identical sets', () => {
    const a = () => set({ weight_kg: 30, reps: 10, rir: 2 });
    expect(setsOf([a(), a(), a()])).toBe('3×30x10 @2');
    expect(setsOf([a(), a(), set({ weight_kg: 30, reps: 9, rir: 2 }), a()])).toBe('2×30x10 @2, 30x9 @2, 30x10 @2');
    const pair = () => [set({ side: 'left', reps: 10 }), set({ side: 'right', reps: 9 })];
    expect(setsOf([...pair(), ...pair()])).toBe('2×L 10 / R 9');
  });

  it('leaves warm-ups out and counts them', () => {
    const [w] = summarizeHistory([workout([exercise([
      set({ type: 'warmup', weight_kg: 20, reps: 10 }), set({ type: 'warmup', weight_kg: 40, reps: 5 }), set({ weight_kg: 60, reps: 8, rir: 3 }),
    ])])], new Map(), 'UTC');
    expect(w!.exercises[0]).toMatchObject({ sets: '60x8 @3', warmups: 2 });
    const [w2] = summarizeHistory([workout([exercise([set({ weight_kg: 60, reps: 8 })])])], new Map(), 'UTC');
    expect(w2!.exercises[0]).not.toHaveProperty('warmups');
  });

  it("drops notes equal to the linked plan item's notes", () => {
    const plan = new Map([['p1', new Map([['ex_bench', 'Pause 1s on the chest']])]]);
    const w = workout([exercise([set({ reps: 5 })], { notes: ' Pause 1s on the chest ' })], { planned_workout_id: 'p1' });
    expect(summarizeHistory([w], plan, 'UTC')[0]!.exercises[0]).not.toHaveProperty('notes');
    // A row with plan_notes keeps notes athlete-only: the same words typed by the athlete are theirs, never dropped.
    const modern = workout([exercise([set({ reps: 5 })], { notes: 'Pause 1s on the chest', plan_notes: 'Pause 1s on the chest' })], { planned_workout_id: 'p1' });
    expect(summarizeHistory([modern], plan, 'UTC')[0]!.exercises[0]!.notes).toBe('Pause 1s on the chest');
    // plan_notes (the column) is never echoed either
    const w2 = workout([exercise([set({ reps: 5 })], { plan_notes: 'Pause 1s on the chest' })]);
    expect(summarizeHistory([w2], new Map(), 'UTC')[0]!.exercises[0]).not.toHaveProperty('plan_notes');
  });

  it('keeps athlete notes', () => {
    const plan = new Map([['p1', new Map([['ex_bench', 'Pause 1s on the chest']])]]);
    const w = workout([
      exercise([set({ reps: 5 })], { notes: 'left shoulder twinge' }),
      exercise([set({ reps: 5 })], { exercise_id: 'ex_other', notes: 'Pause 1s on the chest' }),
    ], { planned_workout_id: 'p1', notes: 'felt tired' });
    const [s] = summarizeHistory([w], plan, 'UTC');
    expect(s!.notes).toBe('felt tired');
    expect(s!.exercises[0]!.notes).toBe('left shoulder twinge');
    expect(s!.exercises[1]!.notes).toBe('Pause 1s on the chest'); // a different exercise's cue is not this one's
  });

  it('gives the local date, source and the excluded flag', () => {
    const w = workout([exercise([set({ reps: 5 })], { excluded: true })], { started_at: '2026-09-30T15:30:00.000Z' });
    const [s] = summarizeHistory([w], new Map(), 'Australia/Sydney');
    expect(s).toMatchObject({ id: w.id, date: '2026-10-01', name: 'Push', source: 'app' });
    expect(s!.exercises[0]).toMatchObject({ workout_exercise_id: expect.any(String), exercise_id: 'ex_bench', name: 'Bench Press', excluded: true });
    expect(summarizeHistory([w], new Map(), 'Australia/Sydney')[0]).not.toHaveProperty('notes');
    expect(summarizeHistory([w], new Map(), 'UTC')[0]!.date).toBe('2026-09-30');
    expect(summarizeHistory([workout([exercise([set({ reps: 5 })])])], new Map(), 'UTC')[0]!.exercises[0]).not.toHaveProperty('excluded');
  });

  it('nine workouts over 14 days summarise under 12000 characters', () => {
    const plan = new Map<string, Map<string, string>>();
    const workouts: HistoryWorkout[] = [];
    for (let d = 0; d < 9; d++) {
      const notes = new Map<string, string>();
      const exs = Array.from({ length: 6 }, (_, i) => {
        const cue = `Cue for exercise ${i}: keep the elbows tucked, control the lowering for three seconds, and stop two reps short of failure.`;
        notes.set(`ex_${i}`, cue);
        return exercise([0, 1, 2, 3].map((k) => set({ weight_kg: 40 + i * 5, reps: 10 - (k > 2 ? 1 : 0), rir: 2 })),
          { exercise_id: `ex_${i}`, name: `Exercise number ${i} with a long name`, notes: cue, plan_notes: null }); // legacy row: the cue sits in notes
      });
      plan.set(`p${d}`, notes);
      workouts.push(workout(exs, { planned_workout_id: `p${d}`, started_at: `2026-10-${String(1 + d).padStart(2, '0')}T06:00:00.000Z` }));
    }
    const text = JSON.stringify(summarizeHistory(workouts, plan, 'UTC'));
    expect(text.length).toBeLessThan(12_000);
    expect(text).not.toContain('Cue for exercise');
  });
});

describe('omitNulls', () => {
  it('drops null and undefined keys recursively and keeps falsy values', () => {
    expect(omitNulls({ a: null, b: undefined, c: 0, d: false, e: '', f: [{ g: null, h: 1 }], i: { j: null } }))
      .toEqual({ c: 0, d: false, e: '', f: [{ h: 1 }], i: {} });
  });
});

describe('get_workout_history format', () => {
  async function setup() {
    const { userId } = await createTestUser(env);
    const ex = await seedTestExercises(userId);
    await setUserSettings(userId, { timezone: 'UTC' });
    await insertWorkout(userId, { startedAt: '2026-09-29T06:00:00.000Z', exerciseId: ex.bench, sets: [{ reps: 8, rir: 2, weightKg: 80 }, { reps: 8, rir: 2, weightKg: 80 }] });
    return { userId, ex, client: await connectDirect(userId) };
  }

  it('default format is summary, dated in the user\'s zone', async () => {
    const { userId, client, ex } = await setup();
    await setUserSettings(userId, { timezone: 'Australia/Sydney' });
    // 06:00 UTC on 29 Sep is 16:00 on 29 Sep in Sydney; add a session that crosses local midnight.
    await insertWorkout(userId, { startedAt: '2026-09-29T15:30:00.000Z', exerciseId: ex.squat, sets: [{ reps: 5, rir: 2, weightKg: 100 }] });
    const zoned = await callJson<{ timezone: string; workouts: { date: string; exercises: { exercise_id: string }[] }[] }>(
      client, 'get_workout_history', { from: '2026-09-29', to: '2026-09-30' });
    expect(zoned.timezone).toBe('Australia/Sydney');
    expect(zoned.workouts.map((w) => [w.date, w.exercises[0]!.exercise_id])).toEqual([['2026-09-29', ex.bench], ['2026-09-30', ex.squat]]);
    await setUserSettings(userId, { timezone: 'UTC' });
    const res = await callJson<{ workouts: { date: string; exercises: { exercise_id: string; sets: string }[] }[] }>(
      client, 'get_workout_history', { from: '2026-09-29', to: '2026-09-29' });
    expect(res.workouts[0]!.date).toBe('2026-09-29');
    expect(res.workouts[0]!.exercises[0]).toMatchObject({ exercise_id: ex.bench, sets: '2×80x8 @2' });
  });

  it('full mode omits nulls', async () => {
    const { client } = await setup();
    const res = await callJson<{ workouts: { exercises: { sets: Record<string, unknown>[] }[] }[] }>(
      client, 'get_workout_history', { from: '2026-09-29', to: '2026-09-29', format: 'full' });
    const w = res.workouts[0]! as unknown as Record<string, unknown>;
    expect(w).not.toHaveProperty('routine_id');
    expect(w).not.toHaveProperty('notes');
    const s = res.workouts[0]!.exercises[0]!.sets[0]!;
    expect(s).toMatchObject({ type: 'normal', reps: 8, weight_kg: 80, rir: 2, rir_estimated: false });
    expect(s).not.toHaveProperty('hold_s');
    expect(JSON.stringify(res)).not.toContain('null');
  });

  it('drops a legacy note that echoes the linked plan item, in both formats, and keeps one on a row with plan_notes', async () => {
    const { userId, ex, client } = await setup();
    const now = new Date().toISOString();
    const doc = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: ex.bench, notes: 'Pause on chest', sets: [{ type: 'normal', reps_min: 6, reps_max: 10 }] }] }] };
    await env.DB.prepare(`INSERT INTO planned_workouts (id, date, name, status, created_by, doc, user_id, created_at, updated_at, server_seq)
                          VALUES ('plan-1', '2026-09-29', 'Push', 'done', 'claude', ?, ?, ?, ?, 1)`).bind(JSON.stringify(doc), userId, now, now).run();
    await env.DB.prepare(`UPDATE workouts SET planned_workout_id = 'plan-1' WHERE user_id = ?`).bind(userId).run();
    const read = async (format?: string) => (await callJson<{ workouts: { exercises: Record<string, unknown>[] }[] }>(
      client, 'get_workout_history', { from: '2026-09-29', to: '2026-09-29', ...(format ? { format } : {}) })).workouts[0]!.exercises[0]!;

    // Legacy row: the cue was copied into notes and there is no plan_notes.
    await env.DB.prepare(`UPDATE workout_exercises SET notes = 'Pause on chest', plan_notes = NULL WHERE user_id = ?`).bind(userId).run();
    expect(await read()).not.toHaveProperty('notes');
    expect(await read('full')).not.toHaveProperty('notes');

    // Modern row: plan_notes holds the cue, so identical words in notes are the athlete's own.
    await env.DB.prepare(`UPDATE workout_exercises SET plan_notes = 'Pause on chest' WHERE user_id = ?`).bind(userId).run();
    expect(await read()).toMatchObject({ notes: 'Pause on chest' });
    expect(await read('full')).toMatchObject({ notes: 'Pause on chest', plan_notes: 'Pause on chest' });
  });
});
