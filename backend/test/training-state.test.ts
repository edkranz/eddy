import { SELF, env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { TrainingState } from '../src/shared/training-state';
import { createTestUser } from './helpers';
import { hoursAgo, insertExercise, insertOverride, insertWorkout } from './recovery-fixtures';

const URL = 'https://api.eddy.au/v1/training-state';
const get = (token: string) => SELF.fetch(URL, { headers: { authorization: `Bearer ${token}` } });

async function userWithBench(): Promise<{ userId: string; accessToken: string }> {
  const user = await createTestUser(env);
  // Pin chest params so the expected numbers don't depend on the seed values.
  await insertOverride(user.userId, 'chest', { tau_h: 30, capacity_c: 8, weekly_target_min: 12, weekly_target_max: 18 });
  // Pin the plate grid: 1.25 kg plates (or no settings row → default 2.5 kg step). Both give 102.5.
  await env.DB.prepare(`UPDATE user_settings SET plates = '[{"kg":1.25,"count":2}]', training_status = 'trained'
                        WHERE id = ?`).bind(user.userId).run();
  await insertExercise(user.userId, 'm3-api-press', [{ muscle_id: 'chest', role: 'primary' }]);
  const done = hoursAgo(24);
  await insertWorkout(user.userId, { startedAt: hoursAgo(24.2), exerciseId: 'm3-api-press', sets: [
    { type: 'warmup', weightKg: 60, reps: 8, rir: 4, completedAt: done },
    { weightKg: 100, reps: 10, rir: 2, completedAt: done },
    { weightKg: 100, reps: 10, rir: 2, completedAt: done },
    { weightKg: 100, reps: 10, rir: 2, completedAt: done },
  ] });
  return user;
}

describe('GET /v1/training-state', () => {
  it('401 without a token', async () => {
    const res = await SELF.fetch(URL);
    expect(res.status).toBe(401);
  });

  it("computes the state from the user's logged sets", async () => {
    const { accessToken } = await userWithBench();
    const res = await get(accessToken);
    expect(res.status).toBe(200);
    expect(res.headers.get('cache-control')).toBe('no-store');
    const body = TrainingState.parse(await res.json());

    // Same arithmetic as engine/__fixtures__/state.json (new exercise → pool B):
    // A = 2.4·e^(−24/25.5) = 0.936405, B = 0.72·e^(−24/60) = 0.482630 → 100·(1 − 1.419035/8) = 82.3
    const chest = body.muscles.find((m) => m.id === 'chest')!;
    expect(chest.recovery_pct).toBeCloseTo(82.3, 1);
    expect(chest.weekly_hard_sets).toBe(3);
    expect(chest.target_min).toBe(12);
    expect(chest.target_max).toBe(18);
    expect(chest.ready_at).not.toBeNull();
    expect(body.muscles.length).toBeGreaterThanOrEqual(22);
    expect(body.exercises_next[0]).toMatchObject({
      exercise_id: 'm3-api-press',
      e1rm_trend: null,
      next_target: { action: 'increase_load', weight_kg: 102.5, reps: [6, 6, 6] },
    });
    expect(body).toMatchObject({ skills: [], activities_7d: { run_km: 0, run_min: 0, last_hard_run_at: null }, protein: { today_g: 0, target_g: null, avg_7d_g: 0 }, gtg: [], equipment_profile_today: null });
  });

  it("a new user gets every muscle at 100% and no exercises", async () => {
    const { accessToken } = await createTestUser(env);
    const body = TrainingState.parse(await (await get(accessToken)).json());
    expect(body.muscles.every((m) => m.recovery_pct === 100 && m.ready_at === null && m.weekly_hard_sets === 0)).toBe(true);
    expect(body.exercises_next).toEqual([]);
  });

  it("another user's training does not leak in", async () => {
    await userWithBench();
    const { accessToken } = await createTestUser(env);
    const body = TrainingState.parse(await (await get(accessToken)).json());
    expect(body.muscles.find((m) => m.id === 'chest')?.recovery_pct).toBe(100);
    expect(body.exercises_next).toEqual([]);
  });
});

describe('equipment_profile_today', () => {
  const ts = '2026-09-01T00:00:00.000Z';
  async function addProfile(userId: string, name: string, weekdays: number[], sort: number, deleted = false): Promise<string> {
    const id = crypto.randomUUID();
    await env.DB.prepare(`INSERT INTO equipment_profiles (id, name, equipment, default_weekdays, sort, user_id, created_at, updated_at, deleted_at)
                          VALUES (?, ?, '[]', ?, ?, ?, ?, ?, ?)`)
      .bind(id, name, JSON.stringify(weekdays), sort, userId, ts, ts, deleted ? ts : null).run();
    return id;
  }
  /** ISO weekday (1 = Monday) of today in Australia/Sydney, the default user_settings timezone. */
  function todaySydney(): number {
    const name = new Intl.DateTimeFormat('en-US', { timeZone: 'Australia/Sydney', weekday: 'short' }).format(new Date());
    return ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'].indexOf(name) + 1;
  }

  it("is the first live profile whose default_weekdays include today's local weekday", async () => {
    const { userId, accessToken } = await createTestUser(env);
    const today = todaySydney();
    const others = [1, 2, 3, 4, 5, 6, 7].filter((d) => d !== today);
    await addProfile(userId, 'Deleted', [today], 0, true);
    await addProfile(userId, 'Elsewhere', others, 1);
    const home = await addProfile(userId, 'Home', [today], 2);
    await addProfile(userId, 'Also today', [today], 3);
    const body = TrainingState.parse(await (await get(accessToken)).json());
    expect(body.equipment_profile_today).toBe(home);
  });

  /** Today's local date in Australia/Sydney. */
  function todaySydneyDate(): string {
    return new Intl.DateTimeFormat('en-CA', { timeZone: 'Australia/Sydney' }).format(new Date());
  }
  const setTodayProfile = (userId: string, value: unknown) =>
    env.DB.prepare('UPDATE user_settings SET today_profile = ? WHERE id = ?').bind(value === null ? null : JSON.stringify(value), userId).run();

  it("prefers user_settings.today_profile when its date is today's local date", async () => {
    const { userId, accessToken } = await createTestUser(env);
    await addProfile(userId, 'Home', [todaySydney()], 0);
    const gym = await addProfile(userId, 'Gym', [], 1);
    await setTodayProfile(userId, { date: todaySydneyDate(), profile_id: gym });
    const body = TrainingState.parse(await (await get(accessToken)).json());
    expect(body.equipment_profile_today).toBe(gym);
  });

  it('falls back to the weekday rule when today_profile is stale, deleted or malformed', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const home = await addProfile(userId, 'Home', [todaySydney()], 0);
    const gym = await addProfile(userId, 'Gym', [], 1);
    const gone = await addProfile(userId, 'Gone', [], 2, true);
    for (const value of [
      { date: '2020-01-01', profile_id: gym },
      { date: todaySydneyDate(), profile_id: gone },
      { date: todaySydneyDate() },
      'not json',
    ]) {
      if (value === 'not json') {
        await env.DB.prepare("UPDATE user_settings SET today_profile = 'not json' WHERE id = ?").bind(userId).run();
      } else {
        await setTodayProfile(userId, value);
      }
      const body = TrainingState.parse(await (await get(accessToken)).json());
      expect(body.equipment_profile_today).toBe(home);
    }
  });

  it('is null when no profile defaults to today', async () => {
    const { userId, accessToken } = await createTestUser(env);
    await addProfile(userId, 'Elsewhere', [1, 2, 3, 4, 5, 6, 7].filter((d) => d !== todaySydney()), 0);
    const body = TrainingState.parse(await (await get(accessToken)).json());
    expect(body.equipment_profile_today).toBeNull();
  });
});
