import { createExecutionContext, createScheduledController, env, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { ENGINE_PARAMS_VERSION } from '../src/engine/params';
import worker from '../src/index';
import { TrainingState } from '../src/shared/training-state';
import { createTestUser } from './helpers';
import { hoursAgo, insertExercise, insertWorkout } from './recovery-fixtures';

async function runCron(scheduledTime: number): Promise<void> {
  const ctrl = createScheduledController({ scheduledTime: new Date(scheduledTime), cron: '0 17 * * *' });
  const ctx = createExecutionContext();
  await worker.scheduled(ctrl, env, ctx);
  await waitOnExecutionContext(ctx);
}

describe('nightly recovery snapshot cron', () => {
  it('writes one snapshot per user at the scheduled time, and a retry is a no-op', async () => {
    const { userId } = await createTestUser(env);
    const scheduledTime = Date.now();
    await insertExercise(userId, 'm3-cron-press', [{ muscle_id: 'chest', role: 'primary' }]);
    await insertWorkout(userId, { startedAt: hoursAgo(10, scheduledTime), exerciseId: 'm3-cron-press',
      sets: [{ weightKg: 100, reps: 8, rir: 1 }] });

    await runCron(scheduledTime);
    await runCron(scheduledTime); // cron retry with the same scheduledTime

    const { results } = await env.DB
      .prepare('SELECT at, params_version, state FROM recovery_snapshots WHERE user_id = ?')
      .bind(userId).all<{ at: string; params_version: number; state: string }>();
    expect(results).toHaveLength(1);
    expect(results[0]!.at).toBe(new Date(scheduledTime).toISOString());
    expect(results[0]!.params_version).toBe(ENGINE_PARAMS_VERSION);
    const state = TrainingState.parse(JSON.parse(results[0]!.state));
    expect(state.as_of).toBe(results[0]!.at);
    expect(state.muscles.find((m) => m.id === 'chest')!.recovery_pct).toBeLessThan(100);
  });

  it('a later night adds a second row', async () => {
    const { userId } = await createTestUser(env);
    const t = Date.now();
    await runCron(t);
    await runCron(t + 86_400_000);
    const row = await env.DB.prepare('SELECT COUNT(*) AS n FROM recovery_snapshots WHERE user_id = ?')
      .bind(userId).first<{ n: number }>();
    expect(row?.n).toBe(2);
  });
});
