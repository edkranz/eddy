import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { seedExercise, seedWorkout, setTimezone } from './fixtures/history';
import { createTestUser } from './helpers';
import { api } from './http';

describe('GET /v1/export/workouts.csv', () => {
  it("exports only the caller's live workouts, newest first, in their timezone", async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    await setTimezone(env, a.userId, 'Australia/Sydney');
    const exId = uuidv7();
    await seedExercise(env, { id: exId, user_id: a.userId, name: 'Bench, Paused', tracking_type: 'weight_reps' });
    await seedWorkout(env, a.userId, {
      id: uuidv7(), name: 'Older', started_at: '2026-09-01T22:00:00.000Z', ended_at: '2026-09-01T23:00:00.000Z',
      exercises: [{ id: uuidv7(), exercise_id: exId, sets: [
        { id: uuidv7(), weight_kg: 100, reps: 5, rir: 2 },
        { id: uuidv7(), weight_kg: 999, reps: 1, rir: 0, deleted_at: '2026-09-02T00:00:00.000Z' },
      ] }],
    });
    await seedWorkout(env, a.userId, {
      id: uuidv7(), name: 'Newer', started_at: '2026-09-08T22:00:00.000Z', ended_at: '2026-09-08T23:00:00.000Z',
      exercises: [{ id: uuidv7(), exercise_id: exId, sets: [{ id: uuidv7(), weight_kg: 105, reps: 3, rir: 3 }] }],
    });
    await seedWorkout(env, a.userId, {
      id: uuidv7(), name: 'Deleted', started_at: '2026-09-10T22:00:00.000Z', deleted_at: '2026-09-11T00:00:00.000Z',
      exercises: [{ id: uuidv7(), exercise_id: exId, sets: [{ id: uuidv7(), weight_kg: 1, reps: 1 }] }],
    });
    await seedWorkout(env, b.userId, {
      id: uuidv7(), name: 'Not mine', started_at: '2026-09-09T22:00:00.000Z',
      exercises: [{ id: uuidv7(), exercise_id: exId, sets: [{ id: uuidv7(), weight_kg: 50, reps: 5 }] }],
    });

    const res = await api(a.accessToken, '/v1/export/workouts.csv');
    expect(res.status).toBe(200);
    expect(res.headers.get('content-type')).toBe('text/csv; charset=utf-8');
    expect(res.headers.get('content-disposition')).toMatch(/^attachment; filename="eddy-workouts-\d{4}-\d{2}-\d{2}\.csv"$/);
    const lines = (await res.text()).trimEnd().split('\n');
    expect(lines).toHaveLength(3);
    expect(lines[1]).toMatch(/^"Newer","9 Sep 2026, 08:00","9 Sep 2026, 09:00","","Bench, Paused","","",0,"normal",105,3,/);
    expect(lines[2]).toMatch(/^"Older","2 Sep 2026, 08:00",.*,0,"normal",100,5,/);
    expect(lines.join('\n')).not.toContain('Not mine');
    expect(lines.join('\n')).not.toContain('999');
  });

  it('requires authentication', async () => {
    const res = await api(null, '/v1/export/workouts.csv');
    expect(res.status).toBe(401);
    await res.arrayBuffer();
  });
});
