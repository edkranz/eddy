import { loadEngineInput } from '../engine/load';
import { computeTrainingState } from '../engine/state';
import type { Env } from '../env';
import { uuidv7 } from '../lib/ids';

/**
 * Nightly cron (17:00 UTC = 03:00 AEST, 04:00 AEDT): one recovery_snapshots row per user, `at` = the cron's
 * scheduledTime. INSERT OR IGNORE on (user_id, at) makes a retried cron run a no-op.
 * One user's failure is logged and does not stop the others.
 */
export async function writeRecoverySnapshots(env: Env, scheduledTime: number): Promise<{ written: number; failed: number }> {
  const at = new Date(scheduledTime).toISOString();
  const { results: users } = await env.DB.prepare('SELECT id FROM users ORDER BY id').all<{ id: string }>();
  let written = 0;
  let failed = 0;
  for (const { id } of users) {
    try {
      const state = computeTrainingState(await loadEngineInput(env.DB, id, scheduledTime));
      const res = await env.DB
        .prepare(`INSERT OR IGNORE INTO recovery_snapshots (id, user_id, at, params_version, state)
                  VALUES (?, ?, ?, ?, ?)`)
        .bind(uuidv7(), id, at, state.params_version, JSON.stringify(state))
        .run();
      written += res.meta.changes ?? 0;
    } catch (err) {
      failed += 1;
      console.error(JSON.stringify({ msg: 'recovery snapshot failed', user_id: id, error: String(err) }));
    }
  }
  console.log(JSON.stringify({ msg: 'recovery snapshots', at, written, failed }));
  return { written, failed };
}
