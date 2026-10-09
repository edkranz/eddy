import { forgetUser } from '../auth/live-cache';
import type { Env } from '../env';
import { PURGE_RETRY_MS, PURGE_STEPS, type PurgeOutcome, type PurgeStep, recordPurgesStatements, runPurgeStep } from './purges';
import { USER_OWNED_TABLES } from './tables';

/**
 * DELETE /v1/account's answer. The account and every row of it are gone; the fields say what happened outside D1.
 * A `failed` step is retried by the server (the 15-minute cron) until it succeeds, and is listed in `retrying`.
 */
export interface AccountDeletion {
  deleted: true;
  /** `unlinked`: the gateway removed the link. `not_linked`: it had none. `unavailable`: no gateway key is set. */
  strava: 'unlinked' | 'not_linked' | 'unavailable' | 'failed';
  /** MCP OAuth grants (and their access and refresh tokens) in OAUTH_KV. */
  oauth_grants: 'revoked' | 'failed';
  oauth_grants_revoked: number;
  /** Progress photo objects in R2. `unavailable`: R2 is not bound, so there are none. */
  photos: 'deleted' | 'unavailable' | 'failed';
  photos_deleted: number;
  /** The steps that failed this time, retried in the background. */
  retrying: PurgeStep[];
}

/** One D1 batch (one transaction): sessions and API keys, every other user-owned row, then the user. */
export function deleteUserRowsStatements(db: D1Database, userId: string): D1PreparedStatement[] {
  return [
    ...USER_OWNED_TABLES.map((table) => db.prepare(`DELETE FROM ${table} WHERE user_id = ?`).bind(userId)),
    db.prepare('DELETE FROM users WHERE id = ?').bind(userId),
  ];
}

/**
 * Deletes the account (App Store guideline 5.1.1(v)).
 *
 * 1. One D1 transaction revokes access and deletes the data: sessions and API keys, every user-owned row, the user,
 *    and in the same transaction a pending record of each step outside D1 (account/purges.ts). Either all of that
 *    lands or none of it does. From here every access token is refused (requireUser checks the session; a session
 *    cached by another isolate for up to a minute can no longer write, db/seq.ts), and so is every API key and OAuth
 *    token (/mcp checks the user).
 * 2. The steps outside D1 run: Strava unlink at the gateway, MCP OAuth grants in KV, photos in R2. Each one that
 *    finishes removes its record; one that fails keeps it, and the 15-minute cron retries it until it succeeds. So
 *    nothing is left half-done for good, but a failed step can finish minutes to hours after this returns.
 */
export async function deleteAccount(env: Env, userId: string, now = Date.now()): Promise<AccountDeletion> {
  // The cron must not pick the steps up while this request runs them: their first retry is due a cron period later.
  await env.DB.batch([...deleteUserRowsStatements(env.DB, userId), ...recordPurgesStatements(env.DB, userId, now + PURGE_RETRY_MS)]);
  forgetUser(userId);

  const outcomes = new Map<PurgeStep, PurgeOutcome | null>();
  for (const step of PURGE_STEPS) outcomes.set(step, await runPurgeStep(env, userId, step, now));
  const strava = outcomes.get('strava');
  const oauth = outcomes.get('oauth');
  const photos = outcomes.get('photos');
  return {
    deleted: true,
    strava: strava?.step === 'strava' ? strava.status : 'failed',
    oauth_grants: oauth?.step === 'oauth' ? oauth.status : 'failed',
    oauth_grants_revoked: oauth?.step === 'oauth' ? oauth.revoked : 0,
    photos: photos?.step === 'photos' ? photos.status : 'failed',
    photos_deleted: photos?.step === 'photos' ? photos.deleted : 0,
    retrying: PURGE_STEPS.filter((s) => outcomes.get(s) === null),
  };
}
