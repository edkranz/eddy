import type { Env } from '../env';
import { uuidv7 } from '../lib/ids';
import { nowIso } from '../lib/time';
import { buildWorkoutActivity, UPLOAD_SOURCES } from './activity';
import { createActivity, findActivity, READ_SCOPES, StravaHttpError } from './api';
import { autoUploadEnabled, loadConnection, markNeedsReconnect } from './connection';
import { accessToken, clearTokenCache, gatewayConfig, GatewayError, type GatewayConfig, type GatewayToken } from './gateway';

/**
 * The Strava upload outbox. A sync push (or Claude's log_workout) that finishes a workout queues one `strava_uploads`
 * row (workout_id is unique, so a workout is queued once); the row is sent right after the response (waitUntil), and
 * the 15-minute cron retries whatever is still pending, with backoff.
 *
 * Claims are leases: a worker moves next_attempt_at forward and stamps claim_id. The write just before each create is
 * conditional on that claim_id (and refreshes the lease), so a worker whose lease ran out never sends a row another
 * worker has since claimed.
 *
 * Strava's createActivity takes no idempotency key. That same write sets sent_at; it is cleared only when Strava
 * definitely refused the create. A row that comes back with sent_at set (a network error, a timeout, a 5xx, a 2xx
 * without an id, or a worker cut off mid-send) first looks for the activity on Strava (GET /athlete/activities, which
 * needs activity:read) and is marked done with the activity it finds. Without that scope it is sent again, as before,
 * and dedupe_check records 'no_read_scope'.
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
/** Calls that leave the Worker for one row, at most: the gateway token, the duplicate check and the create. */
const EXTERNAL_CALLS_PER_ROW = 3;
/** External subrequests one invocation may spend: the Workers free plan allows 50, and D1 calls have their own 1,000. */
export const SUBREQUEST_BUDGET = 45;
/** Rows one cron sweep sends: every row may cost EXTERNAL_CALLS_PER_ROW calls (a token per user, a check, a create). */
export const CRON_BATCH = Math.floor(SUBREQUEST_BUDGET / EXTERNAL_CALLS_PER_ROW);
/**
 * Rows the send right after a sync push or log_workout handles. waitUntil gets 30 s after the response, so this stays
 * small; the cron sends the rest (they are due at once).
 */
export const HOOK_BATCH = 3;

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
 * After a sync push or a Claude log: queues the given workouts that are finished, live and logged in the app or by
 * Claude, if the user is connected to Strava and the workout ended after they connected (no backfill). With
 * auto-upload off the workout is recorded as skipped, so turning it on later does not upload it. Returns the workout
 * ids newly queued.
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
  const sources = UPLOAD_SOURCES.map(() => '?').join(', ');
  for (let i = 0; i < ids.length; i += 80) {
    const chunk = ids.slice(i, i + 80);
    const { results } = await db.prepare(
      `SELECT w.id, w.ended_at FROM workouts w LEFT JOIN strava_uploads su ON su.workout_id = w.id
       WHERE w.user_id = ? AND w.source IN (${sources}) AND w.deleted_at IS NULL AND w.ended_at IS NOT NULL
         AND su.workout_id IS NULL AND w.id IN (${chunk.map(() => '?').join(', ')})`,
    ).bind(userId, ...UPLOAD_SOURCES, ...chunk).all<{ id: string; ended_at: string }>();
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

interface Claimed {
  id: string; user_id: string; workout_id: string; attempts: number; created_at: string; sent_at: number | null; claim_id: string;
}
const CLAIM_COLUMNS = 'id, user_id, workout_id, attempts, created_at, sent_at, claim_id';

type Scope = { userId: string; workoutIds: string[]; limit?: number } | { limit?: number };

async function claim(db: D1Database, now: number, claimId: string, scope: Scope): Promise<Claimed[]> {
  const lease = now + LEASE_MS;
  const at = nowIso();
  const set = 'SET next_attempt_at = ?, attempts = attempts + 1, claim_id = ?, updated_at = ?';
  if ('userId' in scope) {
    const ids = scope.workoutIds.slice(0, 80);
    if (ids.length === 0) return [];
    const { results } = await db.prepare(
      `UPDATE strava_uploads ${set}
       WHERE id IN (SELECT id FROM strava_uploads WHERE user_id = ? AND status = 'pending' AND next_attempt_at <= ?
                      AND workout_id IN (${ids.map(() => '?').join(', ')}) ORDER BY next_attempt_at LIMIT ?)
         AND status = 'pending' AND next_attempt_at <= ?
       RETURNING ${CLAIM_COLUMNS}`,
    ).bind(lease, claimId, at, scope.userId, now, ...ids, scope.limit ?? HOOK_BATCH, now).all<Claimed>();
    return results;
  }
  const { results } = await db.prepare(
    `UPDATE strava_uploads ${set}
     WHERE id IN (SELECT id FROM strava_uploads WHERE status = 'pending' AND next_attempt_at <= ? ORDER BY next_attempt_at LIMIT ?)
       AND status = 'pending' AND next_attempt_at <= ?
     RETURNING ${CLAIM_COLUMNS}`,
  ).bind(lease, claimId, at, now, scope.limit ?? CRON_BATCH, now).all<Claimed>();
  return results;
}

/**
 * Records the row's outcome. 'done' always lands (it is the truth, whoever holds the lease); 'failed' and 'skipped'
 * only while this worker still holds the row.
 */
async function finish(
  db: D1Database, row: Claimed, status: 'done' | 'failed' | 'skipped', fields: { activityId?: string; error?: string; dedupe?: string | null },
): Promise<void> {
  await db.prepare(
    `UPDATE strava_uploads SET status = ?, strava_activity_id = COALESCE(?, strava_activity_id), last_error = ?,
       dedupe_check = COALESCE(?, dedupe_check), next_attempt_at = NULL, updated_at = ?
     WHERE id = ? AND (? = 'done' OR (status = 'pending' AND claim_id = ?))`,
  ).bind(status, fields.activityId ?? null, fields.error?.slice(0, 300) ?? null, fields.dedupe ?? null, nowIso(), row.id, status, row.claim_id)
    .run();
}

/**
 * Puts a row back in the queue, if this worker still holds it. `counted: false` (Strava or the gateway asked us to
 * wait) gives the attempt back, so a long outage does not exhaust MAX_ATTEMPTS; MAX_AGE_MS still ends it.
 * `refused: true` means Strava definitely did not create the activity, so the next attempt needs no duplicate check.
 */
async function retryLater(
  db: D1Database, row: Claimed, next: number, error: string, counted: boolean, now: number, refused = false,
): Promise<'retry' | 'failed'> {
  const attempts = counted ? row.attempts : row.attempts - 1;
  if ((counted && attempts >= MAX_ATTEMPTS) || now - Date.parse(row.created_at) > MAX_AGE_MS) {
    await finish(db, row, 'failed', { error });
    return 'failed';
  }
  await db.prepare(
    `UPDATE strava_uploads SET next_attempt_at = ?, attempts = ?, last_error = ?, sent_at = CASE WHEN ? THEN NULL ELSE sent_at END,
       updated_at = ?
     WHERE id = ? AND status = 'pending' AND claim_id = ?`,
  ).bind(next, attempts, error.slice(0, 300), refused ? 1 : 0, nowIso(), row.id, row.claim_id).run();
  return 'retry';
}

/**
 * The write before a create: fenced on this worker's claim, it refreshes the lease and records that a create may now
 * reach Strava. False when another worker has taken the row (or it is no longer pending): do not send.
 */
async function markSent(db: D1Database, row: Claimed, at: number, dedupe: string | null): Promise<boolean> {
  const res = await db.prepare(
    `UPDATE strava_uploads SET sent_at = ?, next_attempt_at = ?, dedupe_check = ?, updated_at = ?
     WHERE id = ? AND status = 'pending' AND claim_id = ?`,
  ).bind(at, at + LEASE_MS, dedupe, nowIso(), row.id, row.claim_id).run();
  return (res.meta.changes ?? 0) > 0;
}

export interface UploadReport { uploaded: number; skipped: number; failed: number; deferred: number }

type Outcome = keyof UploadReport | 'stop';

const deferredOr = (r: 'retry' | 'failed'): Outcome => (r === 'failed' ? 'failed' : 'deferred');

function rateLimited(err: StravaHttpError, now: number): number {
  rateLimitedUntil = err.retryAt ?? now + 15 * 60_000;
  return rateLimitedUntil;
}

/** Sends one claimed row. Returns what happened; 'stop' means Strava rate-limited the app (the caller defers the rest). */
async function sendOne(env: Env, config: GatewayConfig, row: Claimed, now: number, clock: () => number): Promise<Outcome> {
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
  const prepared = await buildWorkoutActivity(db, row.user_id, row.workout_id);
  if (!prepared) {
    if (row.attempts >= EMPTY_MAX_ATTEMPTS) {
      await finish(db, row, 'skipped', { error: 'nothing_to_upload' });
      return 'skipped';
    }
    await retryLater(db, row, now + EMPTY_RETRY_MS, 'no working sets yet', true, now);
    return 'deferred';
  }
  const { activity, startedAtMs } = prepared;

  let token: GatewayToken;
  try {
    token = await accessToken(config, row.user_id, now);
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
        return deferredOr(await retryLater(db, row, now + wait, err.code, false, now));
      }
      default:
        return deferredOr(await retryLater(db, row, now + backoffMs(row.attempts), err.code, true, now));
    }
  }

  // An earlier create may have reached Strava: look for it before sending again.
  let dedupe: string | null = null;
  if (row.sent_at !== null) {
    if (!token.scopes.some((s) => READ_SCOPES.includes(s))) {
      dedupe = 'no_read_scope';
    } else {
      try {
        const existing = await findActivity(token.access_token, activity, startedAtMs, now);
        if (existing !== null) {
          await finish(db, row, 'done', { activityId: existing, dedupe: 'matched' });
          return 'uploaded';
        }
        dedupe = 'not_found';
      } catch (err) {
        if (!(err instanceof StravaHttpError)) throw err;
        if (err.status === 429) {
          await retryLater(db, row, rateLimited(err, now), 'strava_rate_limited', false, now);
          return 'stop';
        }
        if (err.status === 401) clearTokenCache(row.user_id);
        // Strava or the network is failing: wait rather than send blind.
        if (err.status === 0 || err.status === 401 || err.status >= 500) {
          return deferredOr(await retryLater(db, row, now + backoffMs(row.attempts), err.message, true, now));
        }
        dedupe = 'unavailable'; // Strava refuses this read (a 403, say): send as before
      }
    }
    if (dedupe === 'no_read_scope' || dedupe === 'unavailable') {
      console.warn(JSON.stringify({ msg: 'strava duplicate check skipped', reason: dedupe, workout_id: row.workout_id }));
    }
  }

  if (!(await markSent(db, row, clock(), dedupe))) return 'deferred'; // another worker holds the row now
  try {
    const activityId = await createActivity(token.access_token, activity, now);
    await finish(db, row, 'done', { activityId, dedupe });
    return 'uploaded';
  } catch (err) {
    if (!(err instanceof StravaHttpError)) throw err;
    if (err.status === 429) {
      await retryLater(db, row, rateLimited(err, now), 'strava_rate_limited', false, now, true);
      return 'stop';
    }
    // Strava may have created it: keep sent_at, so the next attempt looks first.
    if (err.ambiguous) return deferredOr(await retryLater(db, row, now + backoffMs(row.attempts), err.message, true, now));
    if (err.status === 401) {
      clearTokenCache(row.user_id); // revoked since the gateway handed it out: ask again next time
      return deferredOr(await retryLater(db, row, now + backoffMs(row.attempts), err.message, true, now, true));
    }
    // Any other 4xx will not fix itself (Strava refused the activity).
    await finish(db, row, 'failed', { error: err.message });
    return 'failed';
  }
}

/**
 * Claims due rows (some of the given workouts of one user, or the oldest due rows of anyone) and sends them. Never
 * throws: every failure is recorded on its row. Without the gateway key it does nothing.
 */
export async function processUploads(env: Env, scope: Scope = {}, now = Date.now()): Promise<UploadReport> {
  const report: UploadReport = { uploaded: 0, skipped: 0, failed: 0, deferred: 0 };
  const config = gatewayConfig(env);
  if (!config || now < rateLimitedUntil) return report;
  const started = Date.now();
  const clock = () => now + (Date.now() - started);
  const rows = await claim(env.DB, now, crypto.randomUUID(), scope);
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i]!;
    let outcome: Outcome;
    try {
      outcome = await sendOne(env, config, row, now, clock);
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
