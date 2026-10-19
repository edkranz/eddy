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

/** The snapshot queue (wrangler.jsonc `queues`; scripts/deploy.sh creates it). */
export const SNAPSHOT_QUEUE = 'eddy-snapshots';
/** A snapshot that failed is retried this much later (the consumer's own retry_delay matches). */
export const SNAPSHOT_RETRY_DELAY_S = 300;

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
 * The queue consumer: one user's snapshot per invocation, so the engine's CPU (about 5 ms a user) and D1 queries stay
 * inside Workers Free's 10 ms and 50 per invocation. wrangler.jsonc delivers one message at a time (max_batch_size 1);
 * any extra message in a batch goes straight back. A malformed body is acked (retrying would not fix it); a failure is
 * retried after SNAPSHOT_RETRY_DELAY_S.
 */
export async function consumeSnapshotBatch(batch: MessageBatch<unknown>, env: Env): Promise<{ ran: number }> {
  const [first, ...rest] = batch.messages;
  for (const m of rest) m.retry({ delaySeconds: 0 });
  if (!first) return { ran: 0 };
  if (!isSnapshotMessage(first.body)) {
    console.warn(JSON.stringify({ msg: 'snapshot message malformed', id: first.id }));
    first.ack();
    return { ran: 0 };
  }
  try {
    await writeRecoverySnapshot(env.DB, first.body);
    first.ack();
    return { ran: 1 };
  } catch (err) {
    console.error(JSON.stringify({ msg: 'recovery snapshot failed', user_id: first.body.user_id, error: String(err) }));
    first.retry({ delaySeconds: SNAPSHOT_RETRY_DELAY_S });
    return { ran: 0 };
  }
}

/** Messages per sendBatch call (Queues' limit is 100 messages or 256 KB). */
export const SNAPSHOT_SEND_BATCH = 100;

/**
 * Nightly cron (17:00 UTC = 03:00 AEST, 04:00 AEDT): queues one message per user, all with the night's slot time (the
 * cron's scheduledTime), so the consumer runs one user per invocation (#1 - Cloudflare free tier). One D1 query and no
 * engine run here. A retried cron queues the same slot again; the consumer's check and INSERT OR IGNORE on
 * (user_id, at) make the second copy a no-op.
 */
export async function enqueueRecoverySnapshots(env: Env, scheduledTime: number): Promise<{ enqueued: number }> {
  const at = new Date(scheduledTime).toISOString();
  const { results: users } = await env.DB.prepare('SELECT id FROM users ORDER BY id').all<{ id: string }>();
  for (let i = 0; i < users.length; i += SNAPSHOT_SEND_BATCH) {
    await env.SNAPSHOT_QUEUE.sendBatch(users.slice(i, i + SNAPSHOT_SEND_BATCH).map(({ id }) => ({ body: { user_id: id, at } })));
  }
  console.log(JSON.stringify({ msg: 'recovery snapshots queued', at, users: users.length }));
  return { enqueued: users.length };
}
