import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { loadEngineInput } from '../src/engine/load';
import { computeTrainingState } from '../src/engine/state';
import { getExerciseProgress } from '../src/exercises/progress-service';
import { setTrendExclusion } from '../src/workouts/trends';
import { getWorkoutHistory } from '../src/workouts/history';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertWorkout, seedTestExercises, setUserSettings } from './m4-fixtures';

const NOW = Date.parse('2026-10-14T12:00:00.000Z');
const iso = (daysAgo: number, hour = 6) => new Date(Date.UTC(2026, 9, 14 - daysAgo, hour)).toISOString();

async function setup() {
  const { userId } = await createTestUser(env);
  const ex = await seedTestExercises(userId);
  await setUserSettings(userId, { timezone: 'UTC' });
  return { userId, ex };
}

async function wexOf(workoutId: string): Promise<string> {
  return (await env.DB.prepare('SELECT id FROM workout_exercises WHERE workout_id = ?').bind(workoutId).first<{ id: string }>())!.id;
}
const flag = async (wexId: string) =>
  (await env.DB.prepare('SELECT exclude_from_trends AS x FROM workout_exercises WHERE id = ?').bind(wexId).first<{ x: number }>())!.x;

const sets = (weightKg: number, reps: number) => [0, 1, 2].map(() => ({ reps, rir: 2, weightKg }));

describe('setTrendExclusion', () => {
  it('flags and unflags entries by id, bumping the sync cursor', async () => {
    const { userId, ex } = await setup();
    const w = await insertWorkout(userId, { startedAt: iso(3), exerciseId: ex.bench, sets: sets(80, 8) });
    const wex = await wexOf(w);
    const before = await env.DB.prepare('SELECT server_seq, updated_at FROM workout_exercises WHERE id = ?').bind(wex).first<{ server_seq: number; updated_at: string }>();

    expect(await setTrendExclusion(env.DB, userId, { workout_exercise_ids: [wex], exclude: true }, NOW)).toEqual({ updated: 1 });
    expect(await flag(wex)).toBe(1);
    const after = await env.DB.prepare('SELECT server_seq, updated_at FROM workout_exercises WHERE id = ?').bind(wex).first<{ server_seq: number; updated_at: string }>();
    expect(after!.server_seq).toBeGreaterThan(before!.server_seq);
    expect(after!.updated_at > before!.updated_at).toBe(true);

    // Already excluded: nothing changes, nothing to sync.
    expect(await setTrendExclusion(env.DB, userId, { workout_exercise_ids: [wex], exclude: true }, NOW)).toEqual({ updated: 0 });
    expect(await setTrendExclusion(env.DB, userId, { workout_exercise_ids: [wex], exclude: false }, NOW)).toEqual({ updated: 1 });
    expect(await flag(wex)).toBe(0);
  });

  it('exclude by exercise and date range updates only those rows', async () => {
    const { userId, ex } = await setup();
    const [a, b, c, other] = [
      await insertWorkout(userId, { startedAt: iso(20), exerciseId: ex.bench, sets: sets(80, 8) }),
      await insertWorkout(userId, { startedAt: iso(10), exerciseId: ex.bench, sets: sets(80, 8) }),
      await insertWorkout(userId, { startedAt: iso(5), exerciseId: ex.bench, sets: sets(80, 8) }),
      await insertWorkout(userId, { startedAt: iso(10), exerciseId: ex.squat, sets: sets(100, 5) }),
    ];
    // 2026-10-04 is 10 days before the 14th; the range is inclusive on both ends.
    const result = await setTrendExclusion(env.DB, userId, { exercise_id: ex.bench, from: '2026-10-04', to: '2026-10-09', exclude: true }, NOW);
    expect(result).toEqual({ updated: 2 });
    expect([await flag(await wexOf(a!)), await flag(await wexOf(b!)), await flag(await wexOf(c!)), await flag(await wexOf(other!))]).toEqual([0, 1, 1, 0]);

    // No range = every logged entry of the exercise.
    expect(await setTrendExclusion(env.DB, userId, { exercise_id: ex.bench, exclude: true }, NOW)).toEqual({ updated: 1 });
    expect(await flag(await wexOf(a!))).toBe(1);
    expect(await flag(await wexOf(other!))).toBe(0);
  });

  it('uses the local date for the range', async () => {
    const { userId, ex } = await setup();
    await setUserSettings(userId, { timezone: 'Australia/Sydney' });
    // 23:30 on 3 Oct in Sydney is 13:30Z, 3 Oct.
    const late = await insertWorkout(userId, { startedAt: '2026-10-03T13:30:00.000Z', exerciseId: ex.bench, sets: sets(80, 8) });
    // 01:00 on 4 Oct in Sydney is 15:00Z on 3 Oct: same UTC day, next local day.
    const next = await insertWorkout(userId, { startedAt: '2026-10-03T15:00:00.000Z', exerciseId: ex.bench, sets: sets(80, 8) });
    await setTrendExclusion(env.DB, userId, { exercise_id: ex.bench, from: '2026-10-04', to: '2026-10-04', exclude: true }, NOW);
    expect([await flag(await wexOf(late)), await flag(await wexOf(next))]).toEqual([0, 1]);
  });

  it("never touches another user's entry, and rejects ids it cannot find", async () => {
    const mine = await setup();
    const theirs = await setup();
    const w = await insertWorkout(theirs.userId, { startedAt: iso(3), exerciseId: theirs.ex.bench, sets: sets(80, 8) });
    const wex = await wexOf(w);
    await expect(setTrendExclusion(env.DB, mine.userId, { workout_exercise_ids: [wex], exclude: true }, NOW)).rejects.toThrow(/not found/);
    expect(await flag(wex)).toBe(0);
  });

  it('needs ids or an exercise, and not both; a reversed range fails', async () => {
    const { userId, ex } = await setup();
    await expect(setTrendExclusion(env.DB, userId, { exclude: true }, NOW)).rejects.toThrow(/workout_exercise_ids or exercise_id/);
    await expect(setTrendExclusion(env.DB, userId, { workout_exercise_ids: ['x'], exercise_id: ex.bench, exclude: true }, NOW)).rejects.toThrow(/either/);
    await expect(setTrendExclusion(env.DB, userId, { workout_exercise_ids: ['x'], from: '2026-10-01', exclude: true }, NOW)).rejects.toThrow(/exercise_id/);
    await expect(setTrendExclusion(env.DB, userId, { exercise_id: ex.bench, from: '2026-10-09', to: '2026-10-04', exclude: true }, NOW)).rejects.toThrow(/before/);
    await expect(setTrendExclusion(env.DB, userId, { exercise_id: 'nope', exclude: true }, NOW)).rejects.toThrow(/not found|unknown/i);
  });
});

describe('what an excluded entry still does', () => {
  it('progress skips excluded entries', async () => {
    const { userId, ex } = await setup();
    await insertWorkout(userId, { startedAt: iso(9), exerciseId: ex.bench, sets: sets(80, 8) });
    const heavy = await insertWorkout(userId, { startedAt: iso(6), exerciseId: ex.bench, sets: sets(120, 8) });
    await insertWorkout(userId, { startedAt: iso(3), exerciseId: ex.bench, sets: sets(82.5, 8) });
    expect((await getExerciseProgress(env.DB, userId, ex.bench)).best_sets).toHaveLength(3);

    await setTrendExclusion(env.DB, userId, { workout_exercise_ids: [await wexOf(heavy)], exclude: true }, NOW);
    const progress = await getExerciseProgress(env.DB, userId, ex.bench);
    expect(progress.best_sets.map((b) => b.weight_kg)).toEqual([80, 82.5]);
    expect(progress.e1rm).toHaveLength(2);
    expect(progress.prs.every((p) => p.weight_kg !== 120)).toBe(true);
    expect(progress.volume.reduce((t, v) => t + v.kg, 0)).toBeCloseTo(3 * 8 * 80 + 3 * 8 * 82.5, 5);
  });

  it('an excluded session does not move next_target; its sets still count toward weekly_hard_sets', async () => {
    const { userId, ex } = await setup();
    await insertWorkout(userId, { startedAt: iso(9), exerciseId: ex.bench, sets: sets(80, 8) });
    await insertWorkout(userId, { startedAt: iso(6), exerciseId: ex.bench, sets: sets(82.5, 8) });
    const light = await insertWorkout(userId, { startedAt: iso(1), exerciseId: ex.bench, sets: sets(40, 12) });
    const stateOf = async () => computeTrainingState(await loadEngineInput(env.DB, userId, NOW));
    const bench = (s: Awaited<ReturnType<typeof stateOf>>) => s.exercises_next.find((e) => e.exercise_id === ex.bench)!;

    const counted = await stateOf();
    await setTrendExclusion(env.DB, userId, { workout_exercise_ids: [await wexOf(light)], exclude: true }, NOW);
    const excluded = await stateOf();

    // The athlete still did the session: it moves last_performed_at, only not the trend.
    expect(bench(counted).last_performed_at).toBe(new Date(Date.parse(iso(1)) + 3 * 180_000).toISOString());
    expect(bench(excluded).last_performed_at).toBe(bench(counted).last_performed_at);
    expect(bench(excluded).next_target).not.toEqual(bench(counted).next_target);
    const chest = (s: Awaited<ReturnType<typeof stateOf>>) => s.muscles.find((m) => m.id === 'chest')!;
    expect(chest(excluded)).toEqual(chest(counted));
    expect(chest(excluded).weekly_hard_sets).toBeGreaterThan(0);
  });

  it('an exercise whose only session is excluded still appears, with last_performed_at and no trend or target', async () => {
    const { userId, ex } = await setup();
    const only = await insertWorkout(userId, { startedAt: iso(2), exerciseId: ex.bench, sets: sets(80, 8) });
    await setTrendExclusion(env.DB, userId, { workout_exercise_ids: [await wexOf(only)], exclude: true }, NOW);
    const state = computeTrainingState(await loadEngineInput(env.DB, userId, NOW));
    expect(state.exercises_next.find((e) => e.exercise_id === ex.bench)).toEqual({
      exercise_id: ex.bench,
      last_performed_at: new Date(Date.parse(iso(2)) + 3 * 180_000).toISOString(),
      e1rm_trend: null,
      next_target: null,
    });
  });

  it('history shows excluded: true', async () => {
    const { userId, ex } = await setup();
    const a = await insertWorkout(userId, { startedAt: iso(2), exerciseId: ex.bench, sets: sets(80, 8) });
    await setTrendExclusion(env.DB, userId, { workout_exercise_ids: [await wexOf(a)], exclude: true }, NOW);
    const b = await insertWorkout(userId, { startedAt: iso(1), exerciseId: ex.bench, sets: sets(80, 8) });
    const { workouts } = await getWorkoutHistory(env.DB, userId, { from: '2026-10-11', to: '2026-10-14' });
    const byId = new Map(workouts.map((w) => [w.id, w.exercises[0]!]));
    expect(byId.get(a)!.excluded).toBe(true);
    expect(byId.get(b)!.excluded).toBe(false);
  });
});

describe('set_trend_exclusion tool', () => {
  it('flags entries and reports the count', async () => {
    const { userId, ex } = await setup();
    const w = await insertWorkout(userId, { startedAt: iso(2), exerciseId: ex.bench, sets: sets(80, 8) });
    const wex = await wexOf(w);
    const client = await connectDirect(userId);
    expect(await callJson<{ updated: number }>(client, 'set_trend_exclusion', { workout_exercise_ids: [wex], exclude: true })).toEqual({ updated: 1 });
    expect(await flag(wex)).toBe(1);
    expect(await callJson<{ updated: number }>(client, 'set_trend_exclusion', { exercise_id: ex.bench, exclude: false })).toEqual({ updated: 1 });
    expect(await flag(wex)).toBe(0);
    expect(await callError(client, 'set_trend_exclusion', { exclude: true })).toMatch(/workout_exercise_ids or exercise_id/);
  });
});
