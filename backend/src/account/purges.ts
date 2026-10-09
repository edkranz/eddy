import { getOAuthApi, type OAuthHelpers } from '@cloudflare/workers-oauth-provider';
import type { Env } from '../env';
import { mcpApiHandler } from '../mcp/handler';
import { buildOAuthOptions } from '../oauth/provider';
import { clearTokenCache, deleteLink, gatewayConfig, GatewayError } from '../strava/gateway';

/**
 * The steps of an account deletion outside D1, which no D1 transaction covers: Strava (the gateway holds the tokens),
 * the MCP OAuth grants in Workers KV, and progress photos in R2. Account deletion records all three in
 * `account_purges` in the same transaction that deletes the account, runs them, and removes each one that finishes.
 * One that fails (or a Worker cut off before running it) stays recorded, and the 15-minute cron (`runAccountPurges`)
 * retries it with a growing delay until it succeeds. Every step can run again safely.
 */
export const PURGE_STEPS = ['strava', 'oauth', 'photos'] as const;
export type PurgeStep = (typeof PURGE_STEPS)[number];

/** What a step did. `unavailable`: the service is not set up on this server, so there is nothing to remove. */
export type PurgeOutcome =
  | { step: 'strava'; status: 'unlinked' | 'not_linked' | 'unavailable' }
  | { step: 'oauth'; status: 'revoked'; revoked: number }
  | { step: 'photos'; status: 'deleted' | 'unavailable'; deleted: number };

/** First retry 15 minutes after a failure, then doubling, at most a day apart. */
export const PURGE_RETRY_MS = 15 * 60_000;
export const PURGE_MAX_DELAY_MS = 24 * 3600_000;
/**
 * Steps the cron retries per run: each is up to one gateway call (the Strava uploads keep the rest of the 50
 * subrequests), a few KV or R2 calls and one D1 query.
 */
export const PURGES_PER_CRON = 3;

export const purgeDelay = (attempts: number) => Math.min(PURGE_RETRY_MS * 2 ** Math.max(0, attempts - 1), PURGE_MAX_DELAY_MS);

/** No log line ever holds a token, key or the user's data: only the step, an error code and the user id. */
export function warnPurge(step: PurgeStep, userId: string, err: unknown): void {
  const code = err instanceof GatewayError ? `${err.code} (HTTP ${err.status})` : err instanceof Error ? err.name : 'error';
  console.warn(JSON.stringify({ msg: 'account deletion step failed', step, user_id: userId, error: code }));
}

/** Unlinks Strava at the gateway, which deauthorises Eddy at Strava when no other client links the athlete. */
async function unlinkStrava(env: Env, userId: string): Promise<PurgeOutcome> {
  const config = gatewayConfig(env);
  if (!config) return { step: 'strava', status: 'unavailable' };
  try {
    await deleteLink(config, userId);
    return { step: 'strava', status: 'unlinked' };
  } catch (err) {
    if (err instanceof GatewayError && err.code === 'not_connected') return { step: 'strava', status: 'not_linked' };
    throw err;
  } finally {
    clearTokenCache(userId);
  }
}

function oauthHelpers(env: Env): OAuthHelpers {
  if (env.OAUTH_PROVIDER) return env.OAUTH_PROVIDER;
  // Outside an OAuthProvider dispatch (the cron, tests calling the Hono app directly): the same KV-backed helpers.
  const notUsed = { fetch: () => new Response(null, { status: 404 }) };
  return getOAuthApi(buildOAuthOptions(env.PUBLIC_BASE_URL, { api: mcpApiHandler, default: notUsed }), env);
}

/** Revokes every MCP OAuth grant the user approved (Claude, other agents), and with them their tokens. */
async function revokeOAuthGrants(env: Env, userId: string): Promise<PurgeOutcome> {
  const oauth = oauthHelpers(env);
  let revoked = 0;
  let cursor: string | undefined;
  do {
    const page = await oauth.listUserGrants(userId, cursor ? { cursor, limit: 100 } : { limit: 100 });
    for (const grant of page.items) {
      await oauth.revokeGrant(grant.id, userId);
      revoked++;
    }
    cursor = page.cursor;
  } while (cursor);
  return { step: 'oauth', status: 'revoked', revoked };
}

/** Deletes the user's progress photos from R2 (`photos/<user_id>/…`). */
async function deletePhotos(env: Env, userId: string): Promise<PurgeOutcome> {
  if (!env.MEDIA) return { step: 'photos', status: 'unavailable', deleted: 0 };
  let deleted = 0;
  let cursor: string | undefined;
  do {
    const page = await env.MEDIA.list({ prefix: `photos/${userId}/`, cursor, limit: 1000 });
    const keys = page.objects.map((o) => o.key);
    if (keys.length > 0) {
      await env.MEDIA.delete(keys);
      deleted += keys.length;
    }
    cursor = page.truncated ? page.cursor : undefined;
  } while (cursor);
  return { step: 'photos', status: 'deleted', deleted };
}

const RUNNERS: Record<PurgeStep, (env: Env, userId: string) => Promise<PurgeOutcome>> = {
  strava: unlinkStrava,
  oauth: revokeOAuthGrants,
  photos: deletePhotos,
};

/** The statements that record every step as pending, first run due `firstRetryAt` (in the deletion's transaction). */
export function recordPurgesStatements(db: D1Database, userId: string, firstRetryAt: number): D1PreparedStatement[] {
  const now = new Date().toISOString();
  return PURGE_STEPS.map((step) => db
    .prepare(`INSERT INTO account_purges (user_id, step, attempts, next_attempt_at, created_at) VALUES (?, ?, 0, ?, ?)
              ON CONFLICT(user_id, step) DO NOTHING`)
    .bind(userId, step, firstRetryAt, now));
}

/**
 * Runs one step. Done: its record goes. Failed: the record stays for the cron with one more attempt and the next try
 * due after `purgeDelay`, and the result is null.
 */
export async function runPurgeStep(env: Env, userId: string, step: PurgeStep, now = Date.now()): Promise<PurgeOutcome | null> {
  try {
    const outcome = await RUNNERS[step](env, userId);
    await env.DB.prepare('DELETE FROM account_purges WHERE user_id = ? AND step = ?').bind(userId, step).run();
    return outcome;
  } catch (err) {
    warnPurge(step, userId, err);
    await env.DB
      .prepare(`UPDATE account_purges SET attempts = attempts + 1,
                  next_attempt_at = ? + min(?, ? * (1 << min(attempts, 20)))
                WHERE user_id = ? AND step = ?`)
      .bind(now, PURGE_MAX_DELAY_MS, PURGE_RETRY_MS, userId, step)
      .run();
    return null;
  }
}

export interface PurgeReport { done: number; failed: number }

/** The 15-minute cron: retries the pending steps that are due, oldest due first, PURGES_PER_CRON per run. */
export async function runAccountPurges(env: Env, now = Date.now()): Promise<PurgeReport> {
  const { results } = await env.DB
    .prepare('SELECT user_id, step FROM account_purges WHERE next_attempt_at <= ? ORDER BY next_attempt_at LIMIT ?')
    .bind(now, PURGES_PER_CRON)
    .all<{ user_id: string; step: PurgeStep }>();
  const report: PurgeReport = { done: 0, failed: 0 };
  for (const r of results) {
    if ((await runPurgeStep(env, r.user_id, r.step, now)) === null) report.failed++;
    else report.done++;
  }
  if (results.length > 0) console.log(JSON.stringify({ msg: 'account purges', ...report }));
  return report;
}
