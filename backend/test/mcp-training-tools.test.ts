import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertWorkout, seedTestExercises, setUserSettings } from './m4-fixtures';

async function setup() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  await setUserSettings(u.userId, { timezone: 'UTC' });
  return { ...u, ex, client: await connectDirect(u.userId) };
}

describe('training and exercise tools', () => {
  it('lists the tools as read-only', async () => {
    const { client } = await setup();
    const { tools } = await client.listTools();
    for (const name of ['get_training_state', 'search_exercises', 'get_exercise_progress']) {
      const tool = tools.find((t) => t.name === name);
      expect(tool, name).toBeDefined();
      expect(tool?.annotations?.readOnlyHint).toBe(true);
    }
  });

  it('get_training_state returns engine output that reflects logged sets', async () => {
    const { client, userId, ex } = await setup();
    await insertWorkout(userId, { startedAt: new Date(Date.now() - 2 * 3_600_000).toISOString(), exerciseId: ex.bench, sets: [{ reps: 8, rir: 0 }, { reps: 8, rir: 0 }, { reps: 8, rir: 0 }] });
    const state = await callJson<{ as_of: string; muscles: { id: string; recovery_pct: number; weekly_hard_sets: number }[] }>(client, 'get_training_state');
    expect(typeof state.as_of).toBe('string');
    const chest = state.muscles.find((m) => m.id === 'chest');
    expect(chest?.recovery_pct).toBeLessThan(100);
    expect(chest?.weekly_hard_sets).toBeGreaterThanOrEqual(3);
  });

  it('search_exercises filters and explains bad filters', async () => {
    const { client, ex } = await setup();
    const byText = await callJson<{ results: { exercise_id: string }[] }>(client, 'search_exercises', { q: 'test cable fly' });
    expect(byText.results.map((r) => r.exercise_id)).toContain(ex.fly);
    const byMuscle = await callJson<{ results: { exercise_id: string }[] }>(client, 'search_exercises', { muscle: 'quads', q: 'test barbell squat' });
    expect(byMuscle.results.map((r) => r.exercise_id)).toEqual([ex.squat]);
    expect(await callError(client, 'search_exercises', { muscle: 'pecs' })).toMatch(/unknown muscle 'pecs'; valid muscles: .*chest/);
  });

  it('get_exercise_progress returns progress, or suggestions for a typo', async () => {
    const { client, userId, ex } = await setup();
    await insertWorkout(userId, { startedAt: '2026-09-28T06:00:00.000Z', exerciseId: ex.bench, sets: [{ reps: 5, rir: 2, weightKg: 100 }] });
    const progress = await callJson<{ exercise_id: string; name: string; e1rm: unknown[] }>(client, 'get_exercise_progress', { exercise_id: ex.bench });
    expect(progress.exercise_id).toBe(ex.bench);
    expect(Array.isArray(progress.e1rm)).toBe(true);
    expect(await callError(client, 'get_exercise_progress', { exercise_id: `${ex.bench}x` })).toMatch(/not found; did you mean/);
  });
});
