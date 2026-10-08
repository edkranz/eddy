import type { Context } from 'hono';
import type { AppEnv, Env } from '../env';
import { MAX_PUSH, type Rejection, type SyncChange } from '../sync/protocol';
import { gatewayConfig } from './gateway';
import { enqueueFinishedWorkouts, processUploads } from './uploads';

/**
 * A full push may be one of several batches, with the workout's sets still to come: its uploads wait for the cron
 * (the first sweep after this delay) instead of going out with half the sets.
 */
export const SPLIT_PUSH_DELAY_MS = 5 * 60_000;

/** Workout ids among the pushed rows the server accepted. */
export function pushedWorkoutIds(changes: readonly SyncChange[], rejected: readonly Rejection[]): string[] {
  const refused = new Set(rejected.filter((r) => r.table === 'workouts').map((r) => r.id));
  const ids = changes
    .filter((ch) => ch.table === 'workouts' && typeof ch.row.id === 'string' && !refused.has(ch.row.id))
    .map((ch) => ch.row.id as string);
  return [...new Set(ids)];
}

/**
 * After a sync push is applied: queues finished workouts for Strava (in the request, a couple of D1 reads), then
 * sends them after the response. Never throws and never delays the sync beyond the enqueue; the cron retries.
 */
export async function afterSyncPush(c: Context<AppEnv>, userId: string, changes: readonly SyncChange[], rejected: readonly Rejection[]): Promise<void> {
  if (!gatewayConfig(c.env)) return;
  const workoutIds = pushedWorkoutIds(changes, rejected);
  if (workoutIds.length === 0) return;
  const split = changes.length >= MAX_PUSH;
  let queued: string[];
  try {
    queued = await enqueueFinishedWorkouts(c.env.DB, userId, workoutIds, { delayMs: split ? SPLIT_PUSH_DELAY_MS : 0 });
  } catch (err) {
    console.error(JSON.stringify({ msg: 'strava enqueue failed', user_id: userId, error: String(err) }));
    return;
  }
  if (queued.length === 0 || split) return;
  runAfterResponse(c, () => processUploads(c.env, { userId, workoutIds: queued }));
}

/**
 * After Claude logs a workout (MCP log_workout): queues it like a pushed app workout, and sends it after the response
 * when `waitUntil` is there (the cron otherwise). Never throws: the tool's answer does not depend on Strava.
 */
export async function afterWorkoutLogged(
  env: Env, userId: string, workoutId: string, waitUntil?: (promise: Promise<unknown>) => void,
): Promise<void> {
  if (!gatewayConfig(env)) return;
  let queued: string[];
  try {
    queued = await enqueueFinishedWorkouts(env.DB, userId, [workoutId]);
  } catch (err) {
    console.error(JSON.stringify({ msg: 'strava enqueue failed', user_id: userId, error: String(err) }));
    return;
  }
  if (queued.length === 0 || !waitUntil) return;
  waitUntil(processUploads(env, { userId, workoutIds: queued })
    .catch((err: unknown) => console.error(JSON.stringify({ msg: 'strava background work failed', error: String(err) }))));
}

/** Runs `work` after the response when the request has an ExecutionContext (always in production). */
export function runAfterResponse(c: Context<AppEnv>, work: () => Promise<unknown>): void {
  let ctx: { waitUntil(promise: Promise<unknown>): void };
  try {
    ctx = c.executionCtx;
  } catch {
    return; // an in-process test call without a context: the cron sends it
  }
  ctx.waitUntil(work().catch((err: unknown) => console.error(JSON.stringify({ msg: 'strava background work failed', error: String(err) }))));
}
