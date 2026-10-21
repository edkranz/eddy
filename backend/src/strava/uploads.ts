import type { Env } from '../env';
import { uuidv7 } from '../lib/ids';
import { nowIso } from '../lib/time';
import { buildWorkoutActivity, type PreparedWorkout, type StrengthFile, UPLOAD_SOURCES } from './activity';
import { buildGtgDayActivity, gtgExternalId } from './gtg-activity';
import { enqueueEndedGtgDays, GTG_ENQUEUE_QUERIES } from './gtg-days';
import {
  createActivity, findActivity, getUpload, hideActivity, isProcessing, READ_SCOPES, StravaHttpError, uploadActivity, type UploadStatus,
} from './api';
import { loadConnection, loadConnectionAndPreferences, markNeedsReconnect, uploadSettings, uploadSettingsOf } from './connection';
import { accessToken, clearTokenCache, gatewayConfig, GatewayError, type GatewayConfig, type GatewayToken } from './gateway';
import { WORKOUT_KINDS } from './visibility';

/**
 * The Strava upload outbox. A sync push (or Claude's log_workout) that finishes a workout queues one `strava_uploads`
 * row (workout_id is unique, so a workout is queued once); the row is sent right after the response (waitUntil), and
 * the 15-minute cron retries whatever is still pending, with backoff.
 *
 * GTG days share it (#25 - GTG days on Strava): the cron queues each ended GTG day in `strava_gtg_uploads` (one row
 * per user and local day, gtg-days.ts) and sends it through the same code, as one WeightTraining activity
 * (gtg-activity.ts). The `Outbox` below names the table, key, builder and external id of each kind.
 *
 * A workout goes as a JSON strength file (POST /uploads), so Strava shows each set and its muscle map. Strava
 * processes a file asynchronously: the row stores the upload id as soon as the POST answers, then polls GET
 * /uploads/:id a couple of times. A file still processing leaves the row pending for the next run (soon, and not
 * counted as a failed attempt), which polls the stored id instead of uploading again. A processing error that names an
 * activity ("duplicate of activity N") means the workout is already on Strava: done, with that activity. When Strava
 * refuses the file itself (a 4xx on the POST, or another processing error, such as an exercise_type it does not know)
 * the row falls back, once and for good, to a manual activity (POST /activities, the description only): sent_as
 * becomes 'manual' and file_error says why. A 401, a 429, a 5xx or an ambiguous POST never falls back.
 *
 * A pending row is in one of these states:
 *   - nothing sent (sent_at NULL): the next attempt sends, as a file or (sent_as 'manual') as a manual activity;
 *   - sent, outcome unknown (sent_at set, no upload id): the next attempt looks for the activity first (below);
 *   - processing (strava_upload_id set; a done row keeps it): the next attempt polls the upload, and only that;
 *   - hide left (strava_activity_id set): the activity is on Strava and only its hide from the feed is left (below).
 * It ends 'done' (strava_activity_id, sent_as 'file' or 'manual'), 'failed' or 'skipped'.
 *
 * Claims are leases: a worker moves next_attempt_at forward and stamps claim_id. Every write before a send, and every
 * write of intermediate state (the upload id, the switch to a manual activity), is conditional on that claim_id (the
 * one before a send also refreshes the lease), so a worker whose lease ran out never sends a row another worker has
 * since claimed. 'done' always lands: it is the truth, whoever holds the lease.
 *
 * Visibility per kind (#27 - Strava visibility per type, visibility.ts): strength, mobility, max_test (a workout whose
 * every working set is a max test) and gtg. A kind set to 'off' is skipped when it comes up to be sent
 * ('<kind>_off'; a workout queued while every workout kind is off is recorded skipped at once, 'visibility_off'). One
 * set to 'hidden' is sent with hide_from_home = 1 on its row (the write before the send, with sent_at), so whichever
 * run learns the activity hides it from the stored decision without reading the preferences again. Create and upload
 * take no visibility: once the activity exists, a PUT /activities/:id hides it from followers' home feeds just before
 * the row is marked done, and `hidden` records 'done'. Eddy hides only an activity it made: not the one Strava names as
 * a duplicate of the file (it may be the athlete's own recording; `hidden` stays NULL), and not a lookup match whose
 * external_id is not Eddy's (a manual activity carries none): that row ends done with `hidden` 'failed' and last_error
 * "hide failed: match not Eddy's". A hide that fails never sends the workout again. The row keeps its activity id
 * (strava_activity_id) and stays pending, and the next attempt only hides: backed off and counted like any retry (a
 * 429 waits for Strava's window and is not counted). A 401, 403 or 404, a token the gateway no longer gives, or
 * running out of attempts or time ends the row 'done' with `hidden` 'failed' and last_error saying why ("hide failed:
 * …"): the workout is on Strava, so it is never 'failed' for this.
 *
 * Neither send has an idempotency key Eddy can rely on (createActivity takes none; an upload's external_id helps only
 * when Strava's duplicate check catches it). The write before each send sets sent_at; it is cleared only when Strava
 * definitely refused the send. A row that comes back with sent_at set and no upload id (a network error, a timeout, a
 * 5xx, a 2xx without an id, or a worker cut off mid-send) first looks for the activity on Strava (GET
 * /athlete/activities, which needs activity:read) and is marked done with the activity it finds. Without that scope
 * it is sent again, as before, and dedupe_check records 'no_read_scope'; a re-sent file then usually comes back as
 * Strava's duplicate of the first.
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
/** A file still processing after the polls is polled again this soon (in practice, by the next cron sweep). */
export const PROCESSING_RETRY_MS = 60_000;
/**
 * Status polls right after an upload. Strava processes a file in under 2 s on average and asks for at most one poll a
 * second: the polls wait POLL_INTERVAL_MS, then twice that, about 3 s per row in all. A row resumed by a later run
 * polls once, without waiting.
 */
export const POLLS_AFTER_UPLOAD = 2;
export const POLL_INTERVAL_MS = 1_000;
/**
 * Calls that leave the Worker for one row, at most: the gateway token, the duplicate check, the upload, its polls, the
 * manual activity a refused file falls back to and the PUT that hides the activity.
 */
export const EXTERNAL_CALLS_PER_ROW = 5 + POLLS_AFTER_UPLOAD;
/**
 * External subrequests (fetch) one invocation may spend: the Workers free plan allows 50. D1 queries have a limit of
 * their own (also 50 per invocation on Free), budgeted below.
 */
export const SUBREQUEST_BUDGET = 45;
/**
 * D1 queries one row may make, at most, as src/lib/query-count.ts counts them. The costliest path (a file Strava
 * refuses after the polls, then the manual activity) reads three times (the connection with the preferences, the workout's
 * batch and its PR history) and writes five (the mark before the upload, the upload id, the switch to a manual
 * activity, the mark before the create, the outcome). The hide adds none: hide_from_home rides on the mark before the
 * send, and `hidden` (or the hide's retry) on the outcome. test/strava-uploads.test.ts measures every path against it.
 */
export const D1_QUERIES_PER_ROW = 8;
/**
 * D1 queries one cron sweep may make: the 15-minute run (src/cron.ts) has QUARTER_HOUR_QUERY_BUDGET = 48 for all its
 * jobs, and the deletion purges that run after the sweep need 1 + PURGES_PER_CRON = 4 (test/strava-uploads.test.ts
 * checks the sum; importing either constant here would make an import cycle).
 */
export const CRON_QUERY_BUDGET = 44;
/** A cron sweep's claims: workouts first, then GTG days (strava_gtg_uploads) with the slots left. */
export const CLAIM_QUERIES = 2;
/**
 * Rows one cron sweep claims and sends: every row may cost EXTERNAL_CALLS_PER_ROW calls (a token per user, a check, …)
 * and D1_QUERIES_PER_ROW queries, after the GTG enqueue (GTG_ENQUEUE_QUERIES) and the claims. The claims' LIMIT is
 * this, so no claimed row waits unsent. A GTG row costs at most 7 (it has no PR history to read).
 */
export const CRON_BATCH = Math.min(
  Math.floor(SUBREQUEST_BUDGET / EXTERNAL_CALLS_PER_ROW),
  Math.floor((CRON_QUERY_BUDGET - CLAIM_QUERIES - GTG_ENQUEUE_QUERIES) / D1_QUERIES_PER_ROW),
);
/**
 * D1 queries the send right after a sync push may make. It runs in the push's invocation (50 queries on Free), after
 * the push itself (26 for a one-batch push) and the enqueue (4); test/strava-uploads.test.ts measures the whole request.
 */
export const HOOK_QUERY_BUDGET = 20;
/**
 * Rows the send right after a sync push or log_workout handles: what HOOK_QUERY_BUDGET allows after the claim, and at
 * most 3 because waitUntil gets 30 s after the response and a row takes a few seconds (four calls and the poll waits).
 * The cron sends the rest (they are due at once). A row cut off mid-send keeps its sent_at or upload id, and the next
 * run resumes it.
 */
export const HOOK_BATCH = Math.min(3, Math.floor((HOOK_QUERY_BUDGET - 1) / D1_QUERIES_PER_ROW));

/** 1 min, 2, 4, … capped at 6 h. */
export function backoffMs(attempts: number): number {
  return Math.min(MAX_BACKOFF_MS, 60_000 * 2 ** Math.max(0, attempts - 1));
}

/** Strava's limits are per app, so a Strava 429 pauses every send in this isolate until its window resets. */
let rateLimitedUntil = 0;
/** The wait before the first poll after an upload (then twice that). Tests set it to 0. */
let pollIntervalMs = POLL_INTERVAL_MS;
export function resetUploadStateForTests(pollInterval = 0): void {
  rateLimitedUntil = 0;
  pollIntervalMs = pollInterval;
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
  const settings = await uploadSettings(db, userId);
  // A workout's kind (strength, mobility or max test) is known once its sets are read, at send time; with every workout
  // kind off nothing of a workout can go, so it is recorded as skipped here.
  const skip = !settings.auto ? 'auto_upload_off' : WORKOUT_KINDS.every((k) => settings.visibility(k) === 'off') ? 'visibility_off' : null;
  const auto = skip === null;
  const now = opts.now ?? Date.now();
  const at = nowIso();
  const insert = db.prepare(
    `INSERT INTO strava_uploads (id, user_id, workout_id, status, attempts, next_attempt_at, last_error, created_at, updated_at)
     VALUES (?, ?, ?, ?, 0, ?, ?, ?, ?) ON CONFLICT(workout_id) DO NOTHING`,
  );
  const results = await db.batch(eligible.map((id) => (auto
    ? insert.bind(uuidv7(), userId, id, 'pending', now + (opts.delayMs ?? 0), null, at, at)
    : insert.bind(uuidv7(), userId, id, 'skipped', null, skip, at, at))));
  return auto ? eligible.filter((_, i) => (results[i]?.meta.changes ?? 0) > 0) : [];
}

/**
 * What goes to Strava, and its outbox table: a finished workout (strava_uploads, keyed by workout_id) or a GTG day
 * (strava_gtg_uploads, keyed by the local day: #25 - GTG days on Strava). Both tables have the same columns and go
 * through the same claim, send and retry code.
 */
export interface Outbox {
  table: 'strava_uploads' | 'strava_gtg_uploads';
  key: 'workout_id' | 'gtg_day';
  build(db: D1Database, userId: string, key: string): Promise<PreparedWorkout | null>;
  externalId(key: string): string;
}
export const WORKOUT_OUTBOX: Outbox = {
  table: 'strava_uploads', key: 'workout_id', build: buildWorkoutActivity, externalId: (id) => externalId(id),
};
export const GTG_OUTBOX: Outbox = {
  table: 'strava_gtg_uploads', key: 'gtg_day', build: buildGtgDayActivity, externalId: gtgExternalId,
};

interface ClaimedRow {
  id: string; user_id: string; key: string; attempts: number; created_at: string; sent_at: number | null; claim_id: string;
  strava_upload_id: string | null; sent_as: 'file' | 'manual' | null;
  /** Set while the activity exists on Strava but its hide is still to be done. */
  strava_activity_id: string | null;
  /** 1 when the row was sent to be hidden from the feed (written with sent_at). */
  hide_from_home: number;
}
interface Claimed extends ClaimedRow { outbox: Outbox }
const claimColumns = (o: Outbox) =>
  `id, user_id, ${o.key} AS key, attempts, created_at, sent_at, claim_id, strava_upload_id, sent_as, strava_activity_id, hide_from_home`;

type Scope = { userId: string; workoutIds: string[]; limit?: number } | { limit?: number };

async function claim(db: D1Database, now: number, claimId: string, scope: Scope, o: Outbox = WORKOUT_OUTBOX): Promise<Claimed[]> {
  const lease = now + LEASE_MS;
  const at = nowIso();
  const set = 'SET next_attempt_at = ?, attempts = attempts + 1, claim_id = ?, updated_at = ?';
  const withOutbox = (rows: ClaimedRow[]): Claimed[] => rows.map((r) => ({ ...r, outbox: o }));
  if ('userId' in scope) {
    const ids = scope.workoutIds.slice(0, 80);
    if (ids.length === 0) return [];
    const { results } = await db.prepare(
      `UPDATE ${o.table} ${set}
       WHERE id IN (SELECT id FROM ${o.table} WHERE user_id = ? AND status = 'pending' AND next_attempt_at <= ?
                      AND ${o.key} IN (${ids.map(() => '?').join(', ')}) ORDER BY next_attempt_at LIMIT ?)
         AND status = 'pending' AND next_attempt_at <= ?
       RETURNING ${claimColumns(o)}`,
    ).bind(lease, claimId, at, scope.userId, now, ...ids, scope.limit ?? HOOK_BATCH, now).all<ClaimedRow>();
    return withOutbox(results);
  }
  const { results } = await db.prepare(
    `UPDATE ${o.table} ${set}
     WHERE id IN (SELECT id FROM ${o.table} WHERE status = 'pending' AND next_attempt_at <= ? ORDER BY next_attempt_at LIMIT ?)
       AND status = 'pending' AND next_attempt_at <= ?
     RETURNING ${claimColumns(o)}`,
  ).bind(lease, claimId, at, now, scope.limit ?? CRON_BATCH, now).all<ClaimedRow>();
  return withOutbox(results);
}

/**
 * Records the row's outcome. 'done' always lands (it is the truth, whoever holds the lease); 'failed' and 'skipped'
 * only while this worker still holds the row.
 */
async function finish(
  db: D1Database, row: Claimed, status: 'done' | 'failed' | 'skipped',
  fields: { activityId?: string | null; error?: string; dedupe?: string | null; sentAs?: 'file' | 'manual'; hidden?: 'done' | 'failed' },
): Promise<void> {
  await db.prepare(
    `UPDATE ${row.outbox.table} SET status = ?, strava_activity_id = COALESCE(?, strava_activity_id), last_error = ?,
       dedupe_check = COALESCE(?, dedupe_check), sent_as = COALESCE(?, sent_as), hidden = COALESCE(?, hidden),
       next_attempt_at = NULL, updated_at = ?
     WHERE id = ? AND (? = 'done' OR (status = 'pending' AND claim_id = ?))`,
  ).bind(
    status, fields.activityId ?? null, fields.error?.slice(0, 300) ?? null, fields.dedupe ?? null, fields.sentAs ?? null,
    fields.hidden ?? null, nowIso(), row.id, status, row.claim_id,
  ).run();
}

/**
 * Ends a row whose activity is on Strava but whose hide could not be done (see the visibility note at the top): done,
 * `hidden` 'failed', last_error saying why. 'done' lands whoever holds the row.
 */
async function hideGivenUp(db: D1Database, row: Claimed, reason: string): Promise<'uploaded'> {
  await finish(db, row, 'done', { activityId: row.strava_activity_id, sentAs: row.sent_as ?? undefined, hidden: 'failed', error: `hide failed: ${reason}` });
  return 'uploaded';
}

/**
 * Puts a row back in the queue, if this worker still holds it. `counted: false` (Strava or the gateway asked us to
 * wait, or Strava is still processing the file) gives the attempt back, so a long outage does not exhaust
 * MAX_ATTEMPTS; MAX_AGE_MS still ends it. `refused` means Strava definitely did not take the send, so the next attempt
 * needs no duplicate check. `forgetUpload` drops an upload id Strava no longer knows: the next attempt looks for the
 * activity (sent_at stays), then sends again. A row with only its hide left never fails: out of attempts or time, it
 * ends done with the hide failed ('done').
 */
async function retryLater(
  db: D1Database, row: Claimed, next: number, error: string, counted: boolean, now: number,
  opts: { refused?: boolean; forgetUpload?: boolean } = {},
): Promise<'retry' | 'failed' | 'done'> {
  const attempts = counted ? row.attempts : row.attempts - 1;
  if ((counted && attempts >= MAX_ATTEMPTS) || now - Date.parse(row.created_at) > MAX_AGE_MS) {
    if (row.strava_activity_id !== null) {
      await hideGivenUp(db, row, error);
      return 'done';
    }
    await finish(db, row, 'failed', { error });
    return 'failed';
  }
  await db.prepare(
    `UPDATE ${row.outbox.table} SET next_attempt_at = ?, attempts = ?, last_error = ?, sent_at = CASE WHEN ? THEN NULL ELSE sent_at END,
       strava_upload_id = CASE WHEN ? THEN NULL ELSE strava_upload_id END, updated_at = ?
     WHERE id = ? AND status = 'pending' AND claim_id = ?`,
  ).bind(next, attempts, error.slice(0, 300), opts.refused ? 1 : 0, opts.forgetUpload ? 1 : 0, nowIso(), row.id, row.claim_id).run();
  return 'retry';
}

/**
 * The write before a send (an upload or a create): fenced on this worker's claim, it refreshes the lease and records
 * that the send may now reach Strava. False when another worker has taken the row (or it is no longer pending): do
 * not send.
 */
async function markSent(s: Send, dedupe: string | null): Promise<boolean> {
  const at = s.clock();
  const res = await s.db.prepare(
    `UPDATE ${s.row.outbox.table} SET sent_at = ?, next_attempt_at = ?, dedupe_check = ?, hide_from_home = ?, updated_at = ?
     WHERE id = ? AND status = 'pending' AND claim_id = ?`,
  ).bind(at, at + LEASE_MS, dedupe, s.hide ? 1 : 0, nowIso(), s.row.id, s.row.claim_id).run();
  return (res.meta.changes ?? 0) > 0;
}

export interface UploadReport { uploaded: number; skipped: number; failed: number; deferred: number }

type Outcome = keyof UploadReport | 'stop';

const deferredOr = (r: 'retry' | 'failed' | 'done'): Outcome => (r === 'failed' ? 'failed' : r === 'done' ? 'uploaded' : 'deferred');

function rateLimited(err: StravaHttpError, now: number): number {
  rateLimitedUntil = err.retryAt ?? now + 15 * 60_000;
  return rateLimitedUntil;
}

/** The upload's external_id (and file name): one per workout, so Strava's duplicate check sees a file sent again. */
export const externalId = (workoutId: string): string => `eddy-${workoutId}`;

/** Strava lists an upload's external_id as given, or with the file's ".json" extension. */
const isEddyExternalId = (listed: string | null, mine: string): boolean => listed !== null && (listed === mine || listed === `${mine}.json`);

const pause = (ms: number): Promise<void> => (ms > 0 ? new Promise((resolve) => setTimeout(resolve, ms)) : Promise.resolve());

/**
 * One claimed row on its way, with the token for it. `hide`: whether its activity goes off the home feed once it
 * exists (the athlete's choice for its kind, or the row's stored hide_from_home once it has been sent).
 */
interface Send { db: D1Database; row: Claimed; token: GatewayToken; now: number; clock: () => number; hide: boolean }

/**
 * Records a row as done, after hiding its activity from the home feed when `s.hide` asks for it. `mayHide` false: the
 * activity is not known to be Eddy's (a lookup match from another app, or a manual one): never hidden, and a row asked
 * to hide it records `hidden` 'failed'. The activity Strava names as a duplicate of the file is never hidden either: it
 * may be the athlete's own recording. Returns the outcome: 'uploaded', or
 * 'deferred' / 'stop' when the hide is to be tried again (see hideFailed).
 */
async function finishDone(
  s: Send, fields: { activityId?: string | null; error?: string; dedupe?: string | null; sentAs?: 'file' | 'manual'; mayHide?: boolean },
): Promise<Outcome> {
  const { mayHide = true, ...done } = fields;
  if (s.hide && done.activityId && !mayHide) {
    // Asked to hide, but the activity is not provably Eddy's: never hidden, and recorded so.
    await finish(s.db, s.row, 'done', { ...done, hidden: 'failed', error: "hide failed: match not Eddy's" });
    return 'uploaded';
  }
  let hidden: 'done' | undefined;
  if (s.hide && done.activityId && done.dedupe !== 'strava_duplicate') {
    try {
      await hideActivity(s.token.access_token, done.activityId, s.now);
      hidden = 'done';
    } catch (err) {
      if (!(err instanceof StravaHttpError)) throw err;
      return hideFailed(s, done, err);
    }
  }
  await finish(s.db, s.row, 'done', { ...done, hidden });
  return 'uploaded';
}

/**
 * A hide that failed. The activity is on Strava, so the row is never failed or sent again: a 401, 403 or 404 ends it done
 * (retrying will not help), a 429 waits for Strava's window (uncounted, and the sweep stops), anything else is retried
 * with the usual backoff. Running out of attempts or time ends it done too, `hidden` 'failed'. last_error says why
 * ("hide failed: …") throughout.
 */
async function hideFailed(
  s: Send, done: { activityId?: string | null; dedupe?: string | null; sentAs?: 'file' | 'manual' }, err: StravaHttpError,
): Promise<Outcome> {
  console.warn(JSON.stringify({ msg: 'strava hide failed', [s.row.outbox.key]: s.row.key, activity_id: done.activityId, error: err.message.slice(0, 200) }));
  const error = `hide failed: ${err.message}`;
  const giveUp = async (): Promise<Outcome> => {
    await finish(s.db, s.row, 'done', { ...done, error, hidden: 'failed' });
    return 'uploaded';
  };
  if (err.status === 401) clearTokenCache(s.row.user_id);
  if (err.status === 401 || err.status === 403 || err.status === 404) return giveUp();
  const limited = err.status === 429;
  const next = limited ? rateLimited(err, s.now) : s.now + backoffMs(s.row.attempts);
  const attempts = limited ? s.row.attempts - 1 : s.row.attempts;
  if ((!limited && attempts >= MAX_ATTEMPTS) || s.now - Date.parse(s.row.created_at) > MAX_AGE_MS) {
    const outcome = await giveUp();
    return limited ? 'stop' : outcome;
  }
  await s.db.prepare(
    `UPDATE ${s.row.outbox.table} SET strava_activity_id = ?, sent_as = COALESCE(?, sent_as), dedupe_check = COALESCE(?, dedupe_check),
       hide_from_home = 1, next_attempt_at = ?, attempts = ?, last_error = ?, updated_at = ?
     WHERE id = ? AND status = 'pending' AND claim_id = ?`,
  ).bind(done.activityId, done.sentAs ?? null, done.dedupe ?? null, next, attempts, error.slice(0, 300), nowIso(), s.row.id, s.row.claim_id).run();
  return limited ? 'stop' : 'deferred';
}

/** The user's token, or the outcome when the gateway gives none (the row is already recorded). */
async function tokenFor(db: D1Database, config: GatewayConfig, row: Claimed, now: number): Promise<GatewayToken | Outcome> {
  try {
    return await accessToken(config, row.user_id, now);
  } catch (err) {
    if (!(err instanceof GatewayError)) throw err;
    switch (err.code) {
      case 'not_connected':
      case 'insufficient_scope': {
        // A row with only its hide left is done either way: the workout is on Strava.
        const outcome = row.strava_activity_id !== null ? await hideGivenUp(db, row, err.code) : 'skipped';
        if (outcome === 'skipped') await finish(db, row, 'skipped', { error: err.code });
        await markNeedsReconnect(db, row.user_id, err.code);
        return outcome;
      }
      case 'strava_unavailable':
      case 'rate_limited': {
        const wait = (err.retryAfterS ?? DEFAULT_RETRY_AFTER_S) * 1000;
        return deferredOr(await retryLater(db, row, now + wait, err.code, false, now));
      }
      default:
        return deferredOr(await retryLater(db, row, now + backoffMs(row.attempts), err.code, true, now));
    }
  }
}

/**
 * A send (upload or create) that failed: records the retry and returns the outcome, or null for a plain refusal (any
 * other 4xx: Strava did not take it and will not), which the caller handles.
 */
async function sendFailure(s: Send, err: unknown): Promise<Outcome | null> {
  if (!(err instanceof StravaHttpError)) throw err;
  if (err.status === 429) {
    await retryLater(s.db, s.row, rateLimited(err, s.now), 'strava_rate_limited', false, s.now, { refused: true });
    return 'stop';
  }
  // Strava may have taken it: keep sent_at, so the next attempt looks first.
  if (err.ambiguous) return deferredOr(await retryLater(s.db, s.row, s.now + backoffMs(s.row.attempts), err.message, true, s.now));
  if (err.status === 401) {
    clearTokenCache(s.row.user_id); // revoked since the gateway handed it out: ask again next time
    return deferredOr(await retryLater(s.db, s.row, s.now + backoffMs(s.row.attempts), err.message, true, s.now, { refused: true }));
  }
  return null;
}

/** A failed status poll. The upload id stays (Strava has the file) unless Strava says it does not know it. */
async function pollFailure(s: Send, err: unknown): Promise<Outcome> {
  if (!(err instanceof StravaHttpError)) throw err;
  if (err.status === 429) {
    await retryLater(s.db, s.row, rateLimited(err, s.now), 'strava_rate_limited', false, s.now);
    return 'stop';
  }
  if (err.status === 401) clearTokenCache(s.row.user_id);
  const unknown = err.status >= 400 && err.status < 500 && err.status !== 401; // a 404, say
  return deferredOr(await retryLater(s.db, s.row, s.now + backoffMs(s.row.attempts), err.message, true, s.now, { forgetUpload: unknown }));
}

/** Creates the manual activity (fenced by markSent). A plain refusal fails the row: there is nothing left to try. */
async function sendManual(s: Send, p: PreparedWorkout, dedupe: string | null): Promise<Outcome> {
  if (!(await markSent(s, dedupe))) return 'deferred'; // another worker holds the row now
  let activityId: string;
  try {
    activityId = await createActivity(s.token.access_token, p.activity, s.now);
  } catch (err) {
    const handled = await sendFailure(s, err);
    if (handled) return handled;
    await finish(s.db, s.row, 'failed', { error: (err as StravaHttpError).message });
    return 'failed';
  }
  return finishDone(s, { activityId, dedupe, sentAs: 'manual' });
}

/**
 * Strava refused the file (or the workout has no set a file can hold): the row switches to a manual activity, for
 * good, and sends it now. Strava made nothing from the file, so sent_at is cleared. Fenced on the claim.
 */
async function fallBack(s: Send, p: PreparedWorkout, reason: string, dedupe: string | null): Promise<Outcome> {
  const res = await s.db.prepare(
    `UPDATE ${s.row.outbox.table} SET sent_as = 'manual', file_error = ?, strava_upload_id = NULL, sent_at = NULL, updated_at = ?
     WHERE id = ? AND status = 'pending' AND claim_id = ?`,
  ).bind(reason.slice(0, 300), nowIso(), s.row.id, s.row.claim_id).run();
  if ((res.meta.changes ?? 0) === 0) return 'deferred';
  console.warn(JSON.stringify({ msg: 'strava refused the strength file', [s.row.outbox.key]: s.row.key, error: reason.slice(0, 200) }));
  return sendManual(s, p, dedupe);
}

/**
 * Records what Strava made of the file: still processing (pending, polled again soon, not counted), ready or a
 * duplicate of an activity Strava has (done), or a processing error (the manual fallback; `p` null loads the workout).
 */
async function settle(s: Send, status: UploadStatus, p: PreparedWorkout | null): Promise<Outcome> {
  if (isProcessing(status)) {
    return deferredOr(await retryLater(s.db, s.row, s.clock() + PROCESSING_RETRY_MS, 'strava_processing', false, s.now));
  }
  if (status.error === null || status.duplicate) {
    // Ready, a duplicate, or made and since deleted on Strava: nothing to send again either way.
    const deleted = status.error === null && status.activityId === null;
    return finishDone(s, {
      activityId: status.activityId, sentAs: 'file', dedupe: status.duplicate ? 'strava_duplicate' : null,
      error: deleted ? 'deleted_on_strava' : undefined,
    });
  }
  const prepared = p ?? (await s.row.outbox.build(s.db, s.row.user_id, s.row.key));
  if (!prepared) {
    await finish(s.db, s.row, 'skipped', { error: 'nothing_to_upload' });
    return 'skipped';
  }
  return fallBack(s, prepared, status.error, null);
}

/**
 * Uploads the strength file (fenced by markSent), stores the upload id while Strava processes it, and polls a couple
 * of times. A plain refusal of the POST falls back to the manual activity.
 */
async function sendFile(s: Send, p: PreparedWorkout, file: StrengthFile, dedupe: string | null): Promise<Outcome> {
  if (!(await markSent(s, dedupe))) return 'deferred'; // another worker holds the row now
  let status: UploadStatus;
  try {
    status = await uploadActivity(s.token.access_token, {
      file: JSON.stringify(file), name: p.activity.name, sport_type: p.activity.sport_type, description: p.activity.description,
      trainer: p.activity.trainer, external_id: s.row.outbox.externalId(s.row.key),
    }, s.now);
  } catch (err) {
    const handled = await sendFailure(s, err);
    if (handled) return handled;
    return fallBack(s, p, (err as StravaHttpError).message, dedupe);
  }
  const uploadId = status.id;
  if (uploadId === null || !isProcessing(status)) return settle(s, status, p);
  // From here on the row polls this upload instead of sending again, whoever runs it next.
  await s.db.prepare(
    `UPDATE ${s.row.outbox.table} SET strava_upload_id = ?, updated_at = ? WHERE id = ? AND status = 'pending' AND claim_id = ?`,
  ).bind(uploadId, nowIso(), s.row.id, s.row.claim_id).run();
  for (let i = 1; i <= POLLS_AFTER_UPLOAD && isProcessing(status); i++) {
    await pause(i * pollIntervalMs);
    try {
      status = await getUpload(s.token.access_token, uploadId, s.now);
    } catch (err) {
      return pollFailure(s, err);
    }
  }
  return settle(s, status, p);
}

/** Sends one claimed row. Returns what happened; 'stop' means Strava rate-limited the app (the caller defers the rest). */
async function sendOne(env: Env, config: GatewayConfig, row: Claimed, now: number, clock: () => number): Promise<Outcome> {
  const db = env.DB;
  // The activity is on Strava and only its hide is left (an earlier attempt could not): no upload, no duplicate check, and
  // no preference read, as the hide was decided when the activity was sent (hide_from_home). The gateway refusing a
  // token, or running out of attempts or time, ends it done with the hide failed (tokenFor, retryLater).
  if (row.strava_activity_id !== null) {
    const token = await tokenFor(db, config, row, now);
    if (typeof token === 'string') return token;
    return finishDone({ db, row, token, now, clock, hide: row.hide_from_home === 1 }, {
      activityId: row.strava_activity_id, sentAs: row.sent_as ?? undefined,
    });
  }
  const loaded = await loadConnectionAndPreferences(db, row.user_id);
  if (!loaded) {
    await finish(db, row, 'skipped', { error: 'not_connected' });
    return 'skipped';
  }
  const settings = uploadSettingsOf(loaded.preferences);
  // Strava has the file and makes the activity whatever happens here (auto-upload turned off since, the workout
  // edited): only the outcome is left to learn, and the activity hidden if it was sent to be.
  if (row.strava_upload_id !== null) {
    const token = await tokenFor(db, config, row, now);
    if (typeof token === 'string') return token;
    const s: Send = { db, row, token, now, clock, hide: row.hide_from_home === 1 };
    let status: UploadStatus;
    try {
      status = await getUpload(token.access_token, row.strava_upload_id, now);
    } catch (err) {
      return pollFailure(s, err);
    }
    return settle(s, status, null);
  }
  if (!settings.auto) {
    await finish(db, row, 'skipped', { error: 'auto_upload_off' });
    return 'skipped';
  }
  // A GTG day's kind is known without building it.
  if (row.outbox === GTG_OUTBOX && settings.visibility('gtg') === 'off') {
    await finish(db, row, 'skipped', { error: 'gtg_off' });
    return 'skipped';
  }
  const prepared = await row.outbox.build(db, row.user_id, row.key);
  if (!prepared) {
    if (row.attempts >= EMPTY_MAX_ATTEMPTS) {
      await finish(db, row, 'skipped', { error: 'nothing_to_upload' });
      return 'skipped';
    }
    await retryLater(db, row, now + EMPTY_RETRY_MS, 'no working sets yet', true, now);
    return 'deferred';
  }
  const { activity, startedAtMs } = prepared;
  const visibility = settings.visibility(prepared.kind);
  if (visibility === 'off') {
    await finish(db, row, 'skipped', { error: `${prepared.kind}_off` });
    return 'skipped';
  }
  const token = await tokenFor(db, config, row, now);
  if (typeof token === 'string') return token;
  const s: Send = { db, row, token, now, clock, hide: visibility === 'hidden' };

  // An earlier send may have reached Strava: look for it before sending again.
  let dedupe: string | null = null;
  if (row.sent_at !== null) {
    if (!token.scopes.some((x) => READ_SCOPES.includes(x))) {
      dedupe = 'no_read_scope';
    } else {
      try {
        const existing = await findActivity(token.access_token, activity, startedAtMs, now);
        if (existing !== null) {
          // An earlier send made it: hide it as that send was recorded (hide_from_home), and only if it is Eddy's (the
          // lookup matches on the start and the name or sport, so it may be another app's).
          const mine = isEddyExternalId(existing.externalId, row.outbox.externalId(row.key));
          return await finishDone({ ...s, hide: row.hide_from_home === 1 }, {
            activityId: existing.id, dedupe: 'matched', sentAs: row.sent_as ?? 'file', mayHide: mine,
          });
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
      console.warn(JSON.stringify({ msg: 'strava duplicate check skipped', reason: dedupe, [row.outbox.key]: row.key }));
    }
  }

  if (row.sent_as === 'manual') return sendManual(s, prepared, dedupe);
  if (prepared.file === null) return fallBack(s, prepared, 'no set the strength file can hold', dedupe);
  return sendFile(s, prepared, prepared.file, dedupe);
}

/**
 * Claims due rows (some of the given workouts of one user, or the oldest due rows of anyone: workouts first, then GTG
 * days with the slots left) and sends them. Never throws: every failure is recorded on its row. Without the gateway key
 * it does nothing.
 */
export async function processUploads(env: Env, scope: Scope = {}, now = Date.now()): Promise<UploadReport> {
  const report: UploadReport = { uploaded: 0, skipped: 0, failed: 0, deferred: 0 };
  const config = gatewayConfig(env);
  if (!config || now < rateLimitedUntil) return report;
  const started = Date.now();
  const clock = () => now + (Date.now() - started);
  const id = crypto.randomUUID();
  const rows = await claim(env.DB, now, id, scope, WORKOUT_OUTBOX);
  if (!('userId' in scope) && rows.length < (scope.limit ?? CRON_BATCH)) {
    rows.push(...await claim(env.DB, now, id, { limit: (scope.limit ?? CRON_BATCH) - rows.length }, GTG_OUTBOX));
  }
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i]!;
    let outcome: Outcome;
    try {
      outcome = await sendOne(env, config, row, now, clock);
    } catch (err) {
      console.error(JSON.stringify({ msg: 'strava upload failed', [row.outbox.key]: row.key, error: String(err) }));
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

/** The 15-minute cron: queues the GTG days that have ended, then retries due uploads. */
export async function runStravaCron(env: Env, now = Date.now()): Promise<UploadReport> {
  if (gatewayConfig(env)) {
    try {
      await enqueueEndedGtgDays(env.DB, now);
    } catch (err) {
      console.error(JSON.stringify({ msg: 'gtg strava enqueue failed', error: String(err) }));
    }
  }
  const report = await processUploads(env, {}, now);
  if (report.uploaded + report.skipped + report.failed + report.deferred > 0) console.log(JSON.stringify({ msg: 'strava cron', ...report }));
  return report;
}
