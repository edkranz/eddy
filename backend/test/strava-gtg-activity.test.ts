import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { buildGtgDayActivity, gtgExternalId } from '../src/strava/gtg-activity';
import { createTestUser } from './helpers';
import { insertExercise, insertGtgProgram, insertGtgSets } from './strava-helpers';

const hour = (base: string, h: number) => new Date(Date.parse(base) + h * 3_600_000).toISOString();

async function sydneyUser(): Promise<string> {
  const { userId } = await createTestUser(env);
  await env.DB.prepare("UPDATE user_settings SET timezone = 'Australia/Sydney' WHERE id = ?").bind(userId).run();
  await insertExercise(userId, 'gtg-pull-up', { name: 'Pull-up', category: 'calisthenics', tracking: 'bodyweight_reps' });
  await insertExercise(userId, 'gtg-push-up', { name: 'Push-up', category: 'calisthenics', tracking: 'bodyweight_reps' });
  await insertGtgProgram(userId, { id: 'pull', exerciseId: 'gtg-pull-up' });
  await insertGtgProgram(userId, { id: 'push', exerciseId: 'gtg-push-up' });
  return userId;
}

describe('buildGtgDayActivity', () => {
  it('builds one activity for the local day: every done set with reps, by exercise in first-set order, 60 s per set', async () => {
    const userId = await sydneyUser();
    // Mon 19 Oct in Sydney (AEDT, +11): pull-ups 09:00–14:00, push-ups 10:30–13:30.
    await insertGtgSets(userId, 'pull', 'gtg-pull-up', [
      ...[0, 1, 2, 3, 4, 5].map((h) => ({ at: hour('2026-10-18T22:00:00Z', h) })),
      { at: hour('2026-10-18T22:00:00Z', 6), status: 'skipped' as const, reps: 0 },
      { at: hour('2026-10-18T22:00:00Z', 7), reps: 0 },
      { at: hour('2026-10-18T22:00:00Z', 8), deleted: true },
      { at: '2026-10-18T12:59:00Z' },   // 23:59 on the 18th
      { at: '2026-10-19T13:00:00Z' },   // 00:00 on the 20th
    ]);
    await insertGtgSets(userId, 'push', 'gtg-push-up', [0, 1, 2, 3].map((h) => ({ at: hour('2026-10-18T23:30:00Z', h), reps: 10 })));
    const prepared = await buildGtgDayActivity(env.DB, userId, '2026-10-19');
    expect(prepared?.activity).toEqual({
      name: 'Grease the Groove: Pull-up 6×5, Push-up 4×10', sport_type: 'WeightTraining', start_date_local: '2026-10-19T09:00:00Z',
      elapsed_time: 600, description: 'Pull-up 6×5\nPush-up 4×10\n\nLogged with Eddy', trainer: true,
    });
    expect(prepared?.startedAtMs).toBe(Date.parse('2026-10-18T22:00:00Z'));
    expect(prepared?.file).toMatchObject({ start_time: '2026-10-18T22:00:00Z', utc_offset: 39600, elapsed_time: 600 });
    expect(prepared?.file?.sets.map((s) => s.repetitions)).toEqual([5, 5, 5, 5, 5, 5, 10, 10, 10, 10]);
    expect(gtgExternalId('2026-10-19')).toBe('eddy-gtg-2026-10-19');
  });

  it('null for a day without a done set with reps', async () => {
    const userId = await sydneyUser();
    await insertGtgSets(userId, 'pull', 'gtg-pull-up', [
      { at: '2026-10-21T22:00:00Z', status: 'skipped', reps: 0 },
      { at: '2026-10-21T23:00:00Z', reps: 0 },
    ]);
    expect(await buildGtgDayActivity(env.DB, userId, '2026-10-22')).toBeNull();
  });
});
