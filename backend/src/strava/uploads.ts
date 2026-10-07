import type { Env } from '../env';
import { uuidv7 } from '../lib/ids';
import { nowIso } from '../lib/time';
import { buildWorkoutActivity, UPLOAD_SOURCE } from './activity';
import { createActivity, StravaHttpError } from './api';
import { autoUploadEnabled, loadConnection, markNeedsReconnect } from './connection';
import { accessToken, clearTokenCache, gatewayConfig, GatewayError, type GatewayConfig } from './gateway';

/**
 * The Strava upload outbox. A sync push that finishes an app workout queues one `strava_uploads` row (workout_id is
 * unique, so a workout is pushed at most once); the row is sent right after the response (waitUntil), and the
 * 15-minute cron retries whatever is still pending, with backoff.
 *
 * Claims are leases: a worker moves next_attempt_at forward before sending, so two workers never send the same row.
 */

export const LEASE_MS = 2 * 60_000;
/** Counted failures (network, 5xx, unexpected) before a row is marked failed. */
export const MAX_ATTEMPTS = 8;
/** A row still pending this long after it was queued (Strava down for days) is marked failed. */
export const MAX_AGE_MS = 3 * 86_400_000;
/** Without working sets the workout's sets may still be on their way (a push split in batches): wait, then give up. */
const EMPTY_RETRY_MS = 5 * 60_000;
const EMPTY_MAX_ATTEMPTS = 3;
const MAX_BACKOFF_MS = 6 * 3_600_000;
const DEFAULT_RETRY_AFTER_S = 60;
const CRON_BATCH = 25;

/** 1 min, 2, 4, … capped at 6 h. */
export function backoffMs(attempts: number): number {
  return Math.min(MAX_BACKOFF_MS, 60_000 * 2 ** Math.max(0, attempts - 1));
}

/** Strava's limits are per app, so a Strava 429 pauses every send in this isolate until its window resets. */
let rateLimitedUntil = 0;
export function resetUploadStateForTests(): void {
  rateLimitedUntil = 0;
  clearTokenCache();
}

/**
 * After a sync push: queues the pushed workouts that are finished, live and logged in the app, if the user is
 * connected to Strava and the workout ended after they connected (no backfill). With auto-upload off the workout is
 * recorded as skipped, so turning it on later does not upload it. Returns the workout ids newly queued.
 */
export async function enqueueFinishedWorkouts(
  db: D1Database, userId: string, workoutIds: readonly string[], opts: { now?: number; delayMs?: number } = {},
): Promise<string[]> {
  if (workoutIds.length === 0) return [];
  const conn = await loadConnection(db, userId);
  if (!conn) return [];
  const connectedAt = Date.parse(conn.connected_at);
  const eligible: string[] = [];
  const ids = [...new Set(workoutIds)];
  for (let i = 0; i < ids.length; i += 90) {
    const chunk = ids.slice(i, i + 90);
    const { results } = await db.prepare(
      `SELECT w.id, w.ended_at FROM workouts w LEFT JOIN strava_uploads su ON su.workout_id = w.id
       WHERE w.user_id = ? AND w.source = '${UPLOAD_SOURCE}' AND w.deleted_at IS NULL AND w.ended_at IS NOT NULL
         AND su.workout_id IS NULL AND w.id IN (${chunk.map(() => '?').join(', ')})`,
    ).bind(userId, ...chunk).all<{ id: string; ended_at: string }>();
    for (const r of results) if (Date.parse(r.ended_at) >= connectedAt) eligible.push(r.id);
  }
  if (eligible.length === 0) return [];
  const auto = await autoUploadEnabled(db, userId);
  const now = opts.now ?? Date.now();
  const at = nowIso();
  const insert = db.prepare(
    `INSERT INTO strava_uploads (id, user_id, workout_id, status, attempts, next_attempt_at, last_error, created_at, updated_at)
     VALUES (?, ?, ?, ?, 0, ?, ?, ?, ?) ON CONFLICT(workout_id) DO NOTHING`,
  );
  const results = await db.batch(eligible.map((id) => (auto
    ? insert.bind(uuidv7(), userId, id, 'pending', now + (opts.delayMs ?? 0), null, at, at)
    : insert.bind(uuidv7(), userId, id, 'skipped', null, 'auto_upload_off', at, at))));
  return auto ? eligible.filter((_, i) => (results[i]?.meta.changes ?? 0) > 0) : [];
}

interface Claimed { id: string; user_id: string; workout_id: string; attempts: number; created_at: string }
const CLAIM_COLUMNS = 'id, user_id, workout_id, attempts, created_at';

async function claim(db: D1Database, now: number, scope: { userId: string; workoutIds: string[] } | { limit: number }): Promise<Claimed[]> {
  const lease = now + LEASE_MS;
  const at = nowIso();
  if ('userId' in scope) {
    const ids = scope.workoutIds.slice(0, 90);
    if (ids.length === 0) return [];
    const { results } = await db.prepare(
      `UPDATE strava_uploads SET next_attempt_at = ?, attempts = attempts + 1, updated_at = ?
       WHERE user_id = ? AND status = 'pending' AND next_attempt_at <= ? AND workout_id IN (${ids.map(() => '?').join(', ')})
       RETURNING ${CLAIM_COLUMNS}`,
    ).bind(lease, at, scope.userId, now, ...ids).all<Claimed>();
    return results;
  }
  const { results } = await db.prepare(
    `UPDATE strava_uploads SET next_attempt_at = ?, attempts = attempts + 1, updated_at = ?
     WHERE id IN (SELECT id FROM strava_uploads WHERE status = 'pending' AND next_attempt_at <= ? ORDER BY next_attempt_at LIMIT ?)
       AND status = 'pending' AND next_attempt_at <= ?
     RETURNING ${CLAIM_COLUMNS}`,
  ).bind(lease, at, now, scope.limit, now).all<Claimed>();
  return results;
}

async function finish(db: D1Database, row: Claimed, status: 'done' | 'failed' | 'skipped', fields: { activityId?: string; error?: string }): Promise<void> {
  await db.prepare(
    `UPDATE strava_uploads SET status = ?, strava_activity_id = COALESCE(?, strava_activity_id), last_error = ?,
       next_attempt_at = NULL, updated_at = ? WHERE id = ?`,
  ).bind(status, fields.activityId ?? null, fields.error?.slice(0, 300) ?? null, nowIso(), row.id).run();
}

/**
 * Puts a row back in the queue. `counted: false` (Strava or the gateway asked us to wait) gives the attempt back, so
 * a long outage does not exhaust MAX_ATTEMPTS; MAX_AGE_MS still ends it.
 */
async function retryLater(db: D1Database, row: Claimed, next: number, error: string, counted: boolean, now: number): Promise<'retry' | 'failed'> {
  const attempts = counted ? row.attempts : row.attempts - 1;
  if ((counted && attempts >= MAX_ATTEMPTS) || now - Date.parse(row.created_at) > MAX_AGE_MS) {
    await finish(db, row, 'failed', { error });
    return 'failed';
  }
  await db.prepare('UPDATE strava_uploads SET next_attempt_at = ?, attempts = ?, last_error = ?, updated_at = ? WHERE id = ? AND status = ?')
    .bind(next, attempts, error.slice(0, 300), nowIso(), row.id, 'pending').run();
  return 'retry';
}

export interface UploadReport { uploaded: number; skipped: number; failed: number; deferred: number }

type Outcome = keyof UploadReport | 'stop';

/** Sends one claimed row. Returns what happened; 'stop' means Strava rate-limited the app (the caller defers the rest). */
async function sendOne(env: Env, config: GatewayConfig, row: Claimed, now: number): Promise<Outcome> {
  const db = env.DB;
  const conn = await loadConnection(db, row.user_id);
  if (!conn) {
    await finish(db, row, 'skipped', { error: 'not_connected' });
    return 'skipped';
  }
  if (!(await autoUploadEnabled(db, row.user_id))) {
    await finish(db, row, 'skipped', { error: 'auto_upload_off' });
    return 'skipped';
  }
  const activity = await buildWorkoutActivity(db, row.user_id, row.workout_id);
  if (!activity) {
    if (row.attempts >= EMPTY_MAX_ATTEMPTS) {
      await finish(db, row, 'skipped', { error: 'nothing_to_upload' });
      return 'skipped';
    }
    await retryLater(db, row, now + EMPTY_RETRY_MS, 'no working sets yet', true, now);
    return 'deferred';
  }

  let token: string;
  try {
    token = (await accessToken(config, row.user_id, now)).access_token;
  } catch (err) {
    if (!(err instanceof GatewayError)) throw err;
    switch (err.code) {
      case 'not_connected':
      case 'insufficient_scope':
        await finish(db, row, 'skipped', { error: err.code });
        await markNeedsReconnect(db, row.user_id, err.code);
        return 'skipped';
      case 'strava_unavailable':
      case 'rate_limited': {
        const wait = (err.retryAfterS ?? DEFAULT_RETRY_AFTER_S) * 1000;
        return (await retryLater(db, row, now + wait, err.code, false, now)) === 'failed' ? 'failed' : 'deferred';
      }
      default:
        return (await retryLater(db, row, now + backoffMs(row.attempts), err.code, true, now)) === 'failed' ? 'failed' : 'deferred';
    }
  }

  try {
    const activityId = await createActivity(token, activity, now);
    await finish(db, row, 'done', { activityId });
    return 'uploaded';
  } catch (err) {
    if (!(err instanceof StravaHttpError)) throw err;
    if (err.status === 429) {
      rateLimitedUntil = err.retryAt ?? now + 15 * 60_000;
      await retryLater(db, row, rateLimitedUntil, 'strava_rate_limited', false, now);
      return 'stop';
    }
    if (err.status === 401) clearTokenCache(row.user_id); // revoked since the gateway handed it out: ask again next time
    // 4xx other than 401/429 will not fix itself (Strava refused the activity). Network errors and 5xx back off.
    const permanent = err.status >= 400 && err.status < 500 && err.status !== 401;
    if (permanent) {
      await finish(db, row, 'failed', { error: err.message });
      return 'failed';
    }
    return (await retryLater(db, row, now + backoffMs(row.attempts), err.message, true, now)) === 'failed' ? 'failed' : 'deferred';
  }
}

/**
 * Claims due rows (the given workouts of one user, or the oldest due rows of anyone) and sends them. Never throws:
 * every failure is recorded on its row. Without the gateway key it does nothing.
 */
export async function processUploads(
  env: Env, scope: { userId: string; workoutIds: string[] } | { limit?: number } = {}, now = Date.now(),
): Promise<UploadReport> {
  const report: UploadReport = { uploaded: 0, skipped: 0, failed: 0, deferred: 0 };
  const config = gatewayConfig(env);
  if (!config || now < rateLimitedUntil) return report;
  const rows = await claim(env.DB, now, 'userId' in scope ? scope : { limit: scope.limit ?? CRON_BATCH });
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i]!;
    let outcome: Outcome;
    try {
      outcome = await sendOne(env, config, row, now);
    } catch (err) {
      console.error(JSON.stringify({ msg: 'strava upload failed', workout_id: row.workout_id, error: String(err) }));
      await retryLater(env.DB, row, now + backoffMs(row.attempts), 'internal error', true, now).catch(() => undefined);
      outcome = 'deferred';
    }
    if (outcome === 'stop') {
      for (const rest of rows.slice(i + 1)) await retryLater(env.DB, rest, rateLimitedUntil, 'strava_rate_limited', false, now);
      report.deferred += rows.length - i;
      console.warn(JSON.stringify({ msg: 'strava rate limited', until: new Date(rateLimitedUntil).toISOString() }));
      break;
    }
    report[outcome] += 1;
  }
  return report;
}

/** The 15-minute cron: retries due uploads. */
export async function runStravaCron(env: Env, now = Date.now()): Promise<UploadReport> {
  const report = await processUploads(env, {}, now);
  if (report.uploaded + report.skipped + report.failed + report.deferred > 0) console.log(JSON.stringify({ msg: 'strava cron', ...report }));
  return report;
}
