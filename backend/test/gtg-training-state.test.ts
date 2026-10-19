import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { PROGRAM_ID, authedFetch, syncRows, wireGtgSet, wireProgram } from './gtg-helpers';

interface State {
  gtg: {
    program_id: string; exercise_id: string; sets_today: number; reps_today: number; sets_planned: number; sets_still_fit: number;
    max_test_due: boolean; max_tested_at: string | null; warning: string | null;
  }[];
  muscles: { id: string; recovery_pct: number; weekly_hard_sets: number }[];
}

describe('GET /v1/training-state with GTG', () => {
  it("reports today's GTG sets and adds GTG fatigue without volume (exercise never logged in a workout)", async () => {
    const { accessToken } = await createTestUser(env);
    const at = new Date(Date.now() - 1000).toISOString();
    const sets = [0, 1, 2, 3, 4].map((i) => ({
      table: 'gtg_sets',
      row: wireGtgSet({ id: `01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8e0${i}`, at, created_at: at, updated_at: at }),
    }));
    sets.push({
      table: 'gtg_sets',
      row: wireGtgSet({ id: '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8e09', status: 'skipped', reps: 0, at, created_at: at, updated_at: at }),
    });
    const sync = await syncRows(accessToken, [
      { table: 'gtg_programs', row: wireProgram({ weekdays: [1, 2, 3, 4, 5, 6, 7], created_at: at, updated_at: at }) },
      ...sets,
    ]);
    expect(sync.rejected).toEqual([]);

    const res = await authedFetch(accessToken, '/v1/training-state');
    expect(res.status).toBe(200);
    const state = (await res.json()) as State;
    expect(state.gtg).toEqual([
      { program_id: PROGRAM_ID, exercise_id: 'pullups', sets_today: 5, reps_today: 25, sets_planned: expect.any(Number),
        sets_still_fit: expect.any(Number), max_test_due: expect.any(Boolean), max_tested_at: expect.any(String), warning: null },
    ]);
    const lats = state.muscles.find((m) => m.id === 'lats');
    expect(lats?.recovery_pct).toBeLessThan(100);
    expect(lats?.weekly_hard_sets).toBe(0);
  });

  it('omits deleted and inactive programs', async () => {
    const { accessToken } = await createTestUser(env);
    const at = new Date().toISOString();
    await syncRows(accessToken, [
      { table: 'gtg_programs', row: wireProgram({ active: false, created_at: at, updated_at: at }) },
      { table: 'gtg_programs', row: wireProgram({ id: '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8d03', deleted_at: at, created_at: at, updated_at: at }) },
    ]);
    const res = await authedFetch(accessToken, '/v1/training-state');
    expect(((await res.json()) as State).gtg).toEqual([]);
  });
});
