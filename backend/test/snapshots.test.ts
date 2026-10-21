import { createExecutionContext, createMessageBatch, createScheduledController, env, getQueueResult, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { ENGINE_PARAMS_VERSION } from '../src/engine/params';
import worker from '../src/index';
import { TrainingState } from '../src/shared/training-state';
import {
  isSnapshotMessage, SNAPSHOT_QUERY_BUDGET, SNAPSHOT_QUEUE, SNAPSHOT_RETRY_DELAY_S, SNAPSHOT_SEND_BATCH, writeRecoverySnapshot,
  type SnapshotMessage,
} from '../src/cron/snapshots';
import type { Env } from '../src/env';
import config from '../wrangler.jsonc?raw';
import { countQueries } from '../src/lib/query-count';
import { createTestUser } from './helpers';
import { hoursAgo, insertExercise, insertPlan, insertWorkout } from './recovery-fixtures';

async function runCron(scheduledTime: number, e: Env): Promise<void> {
  const ctrl = createScheduledController({ scheduledTime: new Date(scheduledTime), cron: '0 17 * * *' });
  const ctx = createExecutionContext();
  await worker.scheduled(ctrl, e, ctx);
  await waitOnExecutionContext(ctx);
}

/** A recording producer: no test sends on the real binding (Miniflare would deliver it in the background). */
function fakeQueue() {
  const sent: SnapshotMessage[] = [];
  const calls: number[] = [];
  const queue = {
    send: async (b: SnapshotMessage) => { sent.push(b); },
    sendBatch: async (ms: { body: SnapshotMessage }[]) => { calls.push(ms.length); sent.push(...ms.map((m) => m.body)); },
  } as unknown as Queue<SnapshotMessage>;
  return { sent, calls, queue };
}

const deliver = async (m: SnapshotMessage) => {
  const batch = createMessageBatch(SNAPSHOT_QUEUE, [{ id: crypto.randomUUID(), timestamp: new Date(), attempts: 1, body: m }]);
  const ctx = createExecutionContext();
  await worker.queue(batch, env, ctx);
  await getQueueResult(batch, ctx);
};

describe('nightly recovery snapshot cron (#1 - Cloudflare free tier)', () => {
  it("enqueues one message per user, all with the night's slot time, in one D1 query and no engine run", async () => {
    for (let i = 0; i < 3; i++) await createTestUser(env);
    const t = Date.now() + 7 * 86_400_000;   // a night no other test uses
    const fake = fakeQueue();
    const counted = countQueries(env.DB);
    await runCron(t, { ...env, DB: counted.db, SNAPSHOT_QUEUE: fake.queue });
    expect(counted.queries).toBe(1);
    expect(new Set(fake.sent.map((m) => m.at))).toEqual(new Set([new Date(t).toISOString()]));
    const users = await env.DB.prepare('SELECT COUNT(*) AS n FROM users').first<{ n: number }>();
    expect(fake.sent).toHaveLength(users!.n);
    for (const n of fake.calls) expect(n).toBeLessThanOrEqual(SNAPSHOT_SEND_BATCH);
    const rows = await env.DB.prepare('SELECT COUNT(*) AS n FROM recovery_snapshots WHERE at = ?').bind(new Date(t).toISOString()).first<{ n: number }>();
    expect(rows!.n).toBe(0);
  });

  it('each enqueued message, delivered and redelivered, leaves one row per user', async () => {
    const { userId } = await createTestUser(env);
    await insertExercise(userId, 'm3-cron-press', [{ muscle_id: 'chest', role: 'primary' }]);
    await insertWorkout(userId, { startedAt: hoursAgo(10, Date.now()), exerciseId: 'm3-cron-press', sets: [{ weightKg: 100, reps: 8, rir: 1 }] });
    const t = Date.now();
    const fake = fakeQueue();
    await runCron(t, { ...env, SNAPSHOT_QUEUE: fake.queue });
    const mine = fake.sent.filter((m) => m.user_id === userId);
    expect(mine).toHaveLength(1);
    await deliver(mine[0]!);
    await deliver(mine[0]!);
    const { results } = await env.DB.prepare('SELECT at, state FROM recovery_snapshots WHERE user_id = ?').bind(userId).all<{ at: string; state: string }>();
    expect(results).toHaveLength(1);
    expect(results[0]!.at).toBe(new Date(t).toISOString());
    expect(TrainingState.parse(JSON.parse(results[0]!.state)).muscles.find((m) => m.id === 'chest')!.recovery_pct).toBeLessThan(100);
  });

  it('a later night adds a second row', async () => {
    const { userId } = await createTestUser(env);
    const t = Date.now();
    for (const night of [t, t + 86_400_000]) {
      const fake = fakeQueue();
      await runCron(night, { ...env, SNAPSHOT_QUEUE: fake.queue });
      await deliver(fake.sent.find((m) => m.user_id === userId)!);
    }
    const row = await env.DB.prepare('SELECT COUNT(*) AS n FROM recovery_snapshots WHERE user_id = ?').bind(userId).first<{ n: number }>();
    expect(row?.n).toBe(2);
  });
});

describe('writeRecoverySnapshot (#1 - Cloudflare free tier)', () => {
  const rows = (userId: string, at: string) => env.DB
    .prepare('SELECT at, params_version, state FROM recovery_snapshots WHERE user_id = ? AND at = ?')
    .bind(userId, at).all<{ at: string; params_version: number; state: string }>();

  it("uses the message's slot time, not the time it runs", async () => {
    const { userId } = await createTestUser(env);
    await insertExercise(userId, 'j2-press', [{ muscle_id: 'chest', role: 'primary' }]);
    await insertWorkout(userId, { startedAt: hoursAgo(10, Date.now()), exerciseId: 'j2-press', sets: [{ weightKg: 100, reps: 8, rir: 1 }] });
    const at = new Date(Date.now() - 3 * 3_600_000).toISOString();
    expect(await writeRecoverySnapshot(env.DB, { user_id: userId, at })).toBe('written');
    const { results } = await rows(userId, at);
    expect(results).toHaveLength(1);
    expect(TrainingState.parse(JSON.parse(results[0]!.state)).as_of).toBe(at);
    expect(results[0]!.params_version).toBe(ENGINE_PARAMS_VERSION);
  });

  it('a redelivered message is a no-op that runs no engine', async () => {
    const { userId } = await createTestUser(env);
    const at = new Date(Date.now() - 3_600_000).toISOString();
    await writeRecoverySnapshot(env.DB, { user_id: userId, at });
    const counted = countQueries(env.DB);
    expect(await writeRecoverySnapshot(counted.db, { user_id: userId, at })).toBe('exists');
    expect(counted.queries).toBe(1);
    expect((await rows(userId, at)).results).toHaveLength(1);
  });

  it('a deleted user is skipped, not retried', async () => {
    const at = new Date().toISOString();
    const gone = crypto.randomUUID();
    expect(await writeRecoverySnapshot(env.DB, { user_id: gone, at })).toBe('no_user');
    expect((await rows(gone, at)).results).toHaveLength(0);
  });

  it('fits the D1 budget of one invocation', async () => {
    const { userId } = await createTestUser(env);
    await insertExercise(userId, 'j2-budget', [{ muscle_id: 'chest', role: 'primary' }]);
    // A workout that came from a strength plan, so the plan-docs query (the template targets) is counted too.
    const planId = crypto.randomUUID();
    await insertPlan(userId, planId, { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'j2-budget', sets: [{ type: 'normal', reps_min: 6, reps_max: 10 }] }] }] });
    await insertWorkout(userId, {
      startedAt: hoursAgo(10, Date.now()), exerciseId: 'j2-budget', plannedWorkoutId: planId, sets: [{ weightKg: 80, reps: 8, rir: 2 }],
    });
    const counted = countQueries(env.DB);
    await writeRecoverySnapshot(counted.db, { user_id: userId, at: new Date().toISOString() });
    expect(counted.queries).toBeLessThanOrEqual(SNAPSHOT_QUERY_BUDGET);
    expect(SNAPSHOT_QUERY_BUDGET).toBeLessThan(50);
  });

  it('rejects malformed bodies', () => {
    expect(isSnapshotMessage({ user_id: 'u', at: 'nope' })).toBe(false);
    expect(isSnapshotMessage(null)).toBe(false);
    expect(isSnapshotMessage({ user_id: 'u', at: '2026-10-19T17:00:00.000Z' })).toBe(true);
  });
});

describe('snapshot queue consumer (#1 - Cloudflare free tier)', () => {
  const msg = (id: string, body: unknown) => ({ id, timestamp: new Date(), attempts: 1, body });
  const consume = async (messages: ReturnType<typeof msg>[], e: Env = env) => {
    const batch = createMessageBatch(SNAPSHOT_QUEUE, messages);
    const ctx = createExecutionContext();
    await worker.queue(batch, e, ctx);
    return getQueueResult(batch, ctx);
  };

  it('runs one user per invocation and retries the rest', async () => {
    const [a, b, c] = [await createTestUser(env), await createTestUser(env), await createTestUser(env)];
    const at = new Date(Date.now() - 60_000).toISOString();
    const r = await consume([msg('a', { user_id: a.userId, at }), msg('b', { user_id: b.userId, at }), msg('c', { user_id: c.userId, at })]);
    expect(r.explicitAcks).toEqual(['a']);
    // The pool's queue result records which messages were retried, not their delay.
    expect(r.retryMessages.map((m: { msgId: string }) => m.msgId)).toEqual(['b', 'c']);
    const n = await env.DB.prepare('SELECT COUNT(*) AS n FROM recovery_snapshots WHERE at = ? AND user_id IN (?, ?, ?)')
      .bind(at, a.userId, b.userId, c.userId).first<{ n: number }>();
    expect(n!.n).toBe(1);
  });

  it('a failure is retried later and does not ack', async () => {
    const { userId } = await createTestUser(env);
    const failingDb = { prepare: () => { throw new Error('D1 down'); } } as unknown as D1Database;
    const r = await consume([msg('a', { user_id: userId, at: new Date().toISOString() })], { ...env, DB: failingDb });
    expect(r.retryMessages.map((m: { msgId: string }) => m.msgId)).toEqual(['a']);
    expect(SNAPSHOT_RETRY_DELAY_S).toBe(300);
    expect(r.explicitAcks).toEqual([]);
  });

  it('acks a malformed message without running', async () => {
    const r = await consume([msg('a', { nope: 1 })]);
    expect(r.explicitAcks).toEqual(['a']);
    expect(r.retryMessages).toEqual([]);
  });

  it('the consumer takes one message at a time', () => {
    expect(config).toMatch(/"max_batch_size":\s*1\b/);
    expect(config).toMatch(/"binding":\s*"SNAPSHOT_QUEUE"/);
  });
});
