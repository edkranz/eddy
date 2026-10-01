import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { seedBodyweight, seedExercise, seedWorkout } from './fixtures/history';
import { createTestUser } from './helpers';
import { api } from './http';

interface ProgressBody {
  exercise_id: string;
  tracking_type: string;
  e1rm: { at: string; value: number; approximate: boolean }[];
  best_sets: { set_id: string }[];
  prs: { kind: string; value: number; set_id: string }[];
  volume: { week: string; kg: number }[];
}

const DAY1 = '2026-09-01T22:00:00.000Z';
const DAY2 = '2026-09-08T22:00:00.000Z';

describe('GET /v1/exercises/:id/progress', () => {
  it('uses the logged body weight for a custom bodyweight exercise', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const exId = uuidv7();
    await seedExercise(env, { id: exId, user_id: userId, name: 'Weighted Pull-up', tracking_type: 'bodyweight_reps', bw_factor: 1 });
    await seedBodyweight(env, userId, uuidv7(), 80, '2026-08-01T00:00:00.000Z');
    await seedBodyweight(env, userId, uuidv7(), 50, '2026-08-15T00:00:00.000Z', '2026-08-16T00:00:00.000Z'); // deleted: ignored
    await seedWorkout(env, userId, {
      id: uuidv7(), name: 'Pull', started_at: DAY1,
      exercises: [{ id: uuidv7(), exercise_id: exId, sets: [{ id: uuidv7(), reps: 5, added_kg: 10, rir: 1 }] }],
    });

    const res = await api(accessToken, `/v1/exercises/${exId}/progress`);
    expect(res.status).toBe(200);
    const body = await res.json<ProgressBody>();
    expect(body.exercise_id).toBe(exId);
    expect(body.tracking_type).toBe('bodyweight_reps');
    expect(body.e1rm).toEqual([{ at: DAY1, value: 108, approximate: false }]);
    expect(body.prs.find((p) => p.kind === 'best_e1rm')?.value).toBe(108);
    expect(body.volume).toEqual([{ week: '2026-08-31', kg: 450 }]);
  });

  it('ignores deleted workouts, workout exercises and sets', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const exId = uuidv7();
    await seedExercise(env, { id: exId, user_id: userId, name: 'Bench', tracking_type: 'weight_reps' });
    const liveSet = uuidv7();
    await seedWorkout(env, userId, {
      id: uuidv7(), name: 'Live', started_at: DAY1,
      exercises: [
        { id: uuidv7(), exercise_id: exId, sets: [
          { id: liveSet, weight_kg: 100, reps: 5, rir: 2 },
          { id: uuidv7(), weight_kg: 300, reps: 5, rir: 2, deleted_at: DAY1 },
        ] },
        { id: uuidv7(), exercise_id: exId, deleted_at: DAY1, sets: [{ id: uuidv7(), weight_kg: 250, reps: 5, rir: 2 }] },
      ],
    });
    await seedWorkout(env, userId, {
      id: uuidv7(), name: 'Deleted', started_at: DAY2, deleted_at: DAY2,
      exercises: [{ id: uuidv7(), exercise_id: exId, sets: [{ id: uuidv7(), weight_kg: 200, reps: 5, rir: 2 }] }],
    });

    const body = await (await api(accessToken, `/v1/exercises/${exId}/progress`)).json<ProgressBody>();
    expect(body.prs.find((p) => p.kind === 'heaviest_weight')).toMatchObject({ value: 100, set_id: liveSet });
    expect(body.e1rm).toHaveLength(1);
  });

  it("never includes another user's sets for a shared reference exercise", async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    await seedExercise(env, { id: 'test-global-bench', user_id: null, name: 'Test Global Bench', tracking_type: 'weight_reps' });
    for (const [user, kg] of [[a, 100], [b, 200]] as const) {
      await seedWorkout(env, user.userId, {
        id: uuidv7(), name: 'Push', started_at: DAY1,
        exercises: [{ id: uuidv7(), exercise_id: 'test-global-bench', sets: [{ id: uuidv7(), weight_kg: kg, reps: 5, rir: 2 }] }],
      });
    }
    const body = await (await api(a.accessToken, '/v1/exercises/test-global-bench/progress')).json<ProgressBody>();
    expect(body.prs.find((p) => p.kind === 'best_e1rm')?.value).toBe(123.3);
  });

  it("returns 404 for another user's custom exercise", async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    const exId = uuidv7();
    await seedExercise(env, { id: exId, user_id: a.userId, name: 'Secret Lift', tracking_type: 'weight_reps' });
    const res = await api(b.accessToken, `/v1/exercises/${exId}/progress`);
    expect(res.status).toBe(404);
    await res.arrayBuffer();
  });

  it('returns 404 with closest-name suggestions for an unknown id', async () => {
    const { accessToken } = await createTestUser(env);
    await seedExercise(env, { id: 'test-global-bench', user_id: null, name: 'Test Global Bench', tracking_type: 'weight_reps' });
    const res = await api(accessToken, '/v1/exercises/test-global-bnch/progress');
    expect(res.status).toBe(404);
    const body = await res.json<{ error: { code: string; details: { suggestions: { exercise_id: string }[] } } }>();
    expect(body.error.code).toBe('not_found');
    expect(body.error.details.suggestions[0]?.exercise_id).toBe('test-global-bench');
    expect(body.error.details.suggestions.length).toBeLessThanOrEqual(3);
  });

  it('requires authentication', async () => {
    const res = await api(null, '/v1/exercises/anything/progress');
    expect(res.status).toBe(401);
    await res.arrayBuffer();
  });
});
