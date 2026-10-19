import { loadEngineInput } from '../engine/load';
import { computeTrainingState } from '../engine/state';
import type { Env } from '../env';
import { uuidv7 } from '../lib/ids';

/** One user's nightly snapshot, as a queue message: `at` is the night's slot time (the cron's scheduledTime, ISO). */
export interface SnapshotMessage { user_id: string; at: string }

export function isSnapshotMessage(body: unknown): body is SnapshotMessage {
  if (body === null || typeof body !== 'object') return false;
  const m = body as Record<string, unknown>;
  return typeof m.user_id === 'string' && m.user_id.length > 0 && typeof m.at === 'string' && Number.isFinite(Date.parse(m.at));
}

/** D1 queries one snapshot may spend: the check, the engine's load (about 17) and the insert, under Free's 50. */
export const SNAPSHOT_QUERY_BUDGET = 40;

/**
 * One user's snapshot for one night (#1 - Cloudflare free tier): the engine runs at the slot time, so a message
 * delivered late or twice writes the same row, and INSERT OR IGNORE on (user_id, at) keeps one. A user deleted since
 * the message was queued is skipped.
 */
export async function writeRecoverySnapshot(db: D1Database, msg: SnapshotMessage): Promise<'written' | 'exists' | 'no_user'> {
  const seen = await db
    .prepare('SELECT (SELECT 1 FROM users WHERE id = ?1) AS user, (SELECT 1 FROM recovery_snapshots WHERE user_id = ?1 AND at = ?2) AS done')
    .bind(msg.user_id, msg.at)
    .first<{ user: number | null; done: number | null }>();
  if (!seen?.user) return 'no_user';
  if (seen.done) return 'exists';
  const state = computeTrainingState(await loadEngineInput(db, msg.user_id, Date.parse(msg.at)));
  await db
    .prepare(`INSERT OR IGNORE INTO recovery_snapshots (id, user_id, at, params_version, state) VALUES (?, ?, ?, ?, ?)`)
    .bind(uuidv7(), msg.user_id, msg.at, state.params_version, JSON.stringify(state))
    .run();
  return 'written';
}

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
