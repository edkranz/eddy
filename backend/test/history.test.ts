import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { getWorkoutHistory } from '../src/workouts/history';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertWorkout, seedTestExercises, setUserSettings } from './m4-fixtures';

describe('getWorkoutHistory', () => {
  it("assigns a late-night session to the user's local date", async () => {
    const { userId } = await createTestUser(env);
    const ex = await seedTestExercises(userId);
    await setUserSettings(userId, { timezone: 'Australia/Sydney' });
    // 23:30 on 30 Sep in Sydney (AEST, UTC+10)
    await insertWorkout(userId, { startedAt: '2026-09-30T13:30:00.000Z', exerciseId: ex.bench, sets: [{ reps: 8, rir: 2 }] });
    expect((await getWorkoutHistory(env.DB, userId, { from: '2026-09-30', to: '2026-09-30' })).workouts).toHaveLength(1);
    expect((await getWorkoutHistory(env.DB, userId, { from: '2026-10-01', to: '2026-10-01' })).workouts).toHaveLength(0);
  });

  it('nests exercises and sets with names', async () => {
    const { userId } = await createTestUser(env);
    const ex = await seedTestExercises(userId);
    await setUserSettings(userId, { timezone: 'UTC' });
    await insertWorkout(userId, { startedAt: '2026-09-29T06:00:00.000Z', exerciseId: ex.bench, sets: [{ reps: 8, rir: 2, weightKg: 80 }, { reps: 7, rir: 1, weightKg: 80 }] });
    const { workouts, timezone } = await getWorkoutHistory(env.DB, userId, { from: '2026-09-29', to: '2026-09-29' });
    expect(timezone).toBe('UTC');
    expect(workouts[0]!.exercises[0]!).toMatchObject({ exercise_id: ex.bench, name: expect.stringContaining('Test Barbell Bench Press') });
    expect(workouts[0]!.exercises[0]!.sets.map((s) => [s.reps, s.weight_kg, s.rir])).toEqual([[8, 80, 2], [7, 80, 1]]);
    expect(workouts[0]!.exercises[0]!.sets[0]!.rir_estimated).toBe(false);
  });
});

describe('getWorkoutHistory scoping', () => {
  it("never shows another user's sets attached to this user's workout", async () => {
    const victim = await createTestUser(env);
    const attacker = await createTestUser(env);
    const ex = await seedTestExercises(victim.userId);
    await setUserSettings(victim.userId, { timezone: 'UTC' });
    await insertWorkout(victim.userId, { startedAt: '2026-09-29T06:00:00.000Z', exerciseId: ex.bench, sets: [{ reps: 8, rir: 2 }] });
    const wex = await env.DB.prepare('SELECT id FROM workout_exercises WHERE user_id = ?').bind(victim.userId).first<{ id: string }>();
    const now = new Date().toISOString();
    await env.DB.prepare(`INSERT INTO sets (id, workout_exercise_id, sort, type, reps, rir, rir_estimated, completed_at, is_max_test,
                            user_id, created_at, updated_at, server_seq) VALUES (?, ?, 9, 'normal', 99, 0, 0, ?, 0, ?, ?, ?, 1)`)
      .bind(crypto.randomUUID(), wex!.id, now, attacker.userId, now, now).run();
    const { workouts } = await getWorkoutHistory(env.DB, victim.userId, { from: '2026-09-29', to: '2026-09-29' });
    expect(workouts[0]!.exercises[0]!.sets.map((s) => s.reps)).toEqual([8]);
  });
});

describe('get_workout_history tool', () => {
  it('filters by exercise and rejects bad ranges', async () => {
    const { userId } = await createTestUser(env);
    const ex = await seedTestExercises(userId);
    await setUserSettings(userId, { timezone: 'UTC' });
    await insertWorkout(userId, { startedAt: '2026-09-28T06:00:00.000Z', exerciseId: ex.bench, sets: [{ reps: 8, rir: 2 }] });
    await insertWorkout(userId, { startedAt: '2026-09-29T06:00:00.000Z', exerciseId: ex.squat, sets: [{ reps: 5, rir: 2 }] });
    const client = await connectDirect(userId);
    const all = await callJson<{ workouts: unknown[] }>(client, 'get_workout_history', { from: '2026-09-27', to: '2026-09-30' });
    expect(all.workouts).toHaveLength(2);
    const squat = await callJson<{ workouts: { exercises: { exercise_id: string }[] }[] }>(client, 'get_workout_history', { from: '2026-09-27', to: '2026-09-30', exercise_id: ex.squat });
    expect(squat.workouts).toHaveLength(1);
    expect(squat.workouts[0]!.exercises.map((e) => e.exercise_id)).toEqual([ex.squat]);
    expect(await callError(client, 'get_workout_history', { from: '2026-09-30', to: '2026-09-01' })).toMatch(/is before/);
    expect(await callError(client, 'get_workout_history', { from: '2026-01-01', to: '2026-09-30' })).toMatch(/at most 92 days/);
    expect(await callError(client, 'get_workout_history', { from: '2026-09-31', to: '2026-10-01' })).toMatch(/YYYY-MM-DD/);
  });
});
