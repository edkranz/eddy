import { getOAuthApi, type OAuthHelpers } from '@cloudflare/workers-oauth-provider';
import type { Env } from '../env';
import { mcpApiHandler } from '../mcp/handler';
import { buildOAuthOptions } from '../oauth/provider';
import { clearTokenCache, deleteLink, gatewayConfig, GatewayError } from '../strava/gateway';
import { USER_OWNED_TABLES } from './tables';

/** What happened to the account's links outside D1. Each step is best effort: none of them blocks the deletion. */
export interface AccountDeletion {
  deleted: true;
  /** `unlinked`: the gateway removed the link. `not_linked`: it had none. `unavailable`: no gateway key is set. */
  strava: 'unlinked' | 'not_linked' | 'unavailable' | 'failed';
  /** MCP OAuth grants (and with them their access and refresh tokens) revoked in OAUTH_KV. */
  oauth_grants_revoked: number;
  /** Progress photo objects removed from R2 (0 while R2 is not bound). */
  photos_deleted: number;
}

/** No log line ever holds a token, key or the user's data: only the step, an error code and the user id. */
function warn(step: string, userId: string, err: unknown): void {
  const code = err instanceof GatewayError ? `${err.code} (HTTP ${err.status})` : err instanceof Error ? err.name : 'error';
  console.warn(JSON.stringify({ msg: 'account deletion step failed', step, user_id: userId, error: code }));
}

/** Unlinks Strava at the gateway, which deauthorises Eddy at Strava when no other client links the athlete. */
async function unlinkStrava(env: Env, userId: string): Promise<AccountDeletion['strava']> {
  const config = gatewayConfig(env);
  if (!config) return 'unavailable';
  try {
    await deleteLink(config, userId);
    return 'unlinked';
  } catch (err) {
    if (err instanceof GatewayError && err.code === 'not_connected') return 'not_linked';
    warn('strava', userId, err);
    return 'failed';
  } finally {
    clearTokenCache(userId);
  }
}

function oauthHelpers(env: Env): OAuthHelpers {
  if (env.OAUTH_PROVIDER) return env.OAUTH_PROVIDER;
  // Outside an OAuthProvider dispatch (tests calling the Hono app directly): the same KV-backed helpers.
  const notUsed = { fetch: () => new Response(null, { status: 404 }) };
  return getOAuthApi(buildOAuthOptions(env.PUBLIC_BASE_URL, { api: mcpApiHandler, default: notUsed }), env);
}

/** Revokes every MCP OAuth grant the user approved (Claude, other agents); their tokens stop working at once. */
async function revokeOAuthGrants(env: Env, userId: string): Promise<number> {
  let revoked = 0;
  try {
    const oauth = oauthHelpers(env);
    let cursor: string | undefined;
    do {
      const page = await oauth.listUserGrants(userId, cursor ? { cursor, limit: 100 } : { limit: 100 });
      for (const grant of page.items) {
        await oauth.revokeGrant(grant.id, userId);
        revoked++;
      }
      cursor = page.cursor;
    } while (cursor);
  } catch (err) {
    warn('oauth', userId, err);
  }
  return revoked;
}

/** Deletes the user's progress photos from R2 (`photos/<user_id>/…`). */
async function deletePhotos(env: Env, userId: string): Promise<number> {
  if (!env.MEDIA) return 0;
  let deleted = 0;
  try {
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
  } catch (err) {
    warn('photos', userId, err);
  }
  return deleted;
}

/** One D1 batch (one transaction): every user-owned row, then the user. Either all of it goes or none does. */
export function deleteUserRowsStatements(db: D1Database, userId: string): D1PreparedStatement[] {
  return [
    ...USER_OWNED_TABLES.map((table) => db.prepare(`DELETE FROM ${table} WHERE user_id = ?`).bind(userId)),
    db.prepare('DELETE FROM users WHERE id = ?').bind(userId),
  ];
}

/**
 * Deletes the account (App Store guideline 5.1.1(v)). The links outside D1 go first, each best effort, so a failure
 * there never leaves an account the user asked to delete: Strava (the gateway holds the tokens), MCP OAuth grants
 * and R2 photos. Then the D1 rows in one transaction. Once the sessions are gone, every access token the user still
 * holds is refused (requireUser checks the session), and so is every API key and OAuth token (/mcp checks the user).
 */
export async function deleteAccount(env: Env, userId: string): Promise<AccountDeletion> {
  const strava = await unlinkStrava(env, userId);
  const oauthGrantsRevoked = await revokeOAuthGrants(env, userId);
  const photosDeleted = await deletePhotos(env, userId);
  await env.DB.batch(deleteUserRowsStatements(env.DB, userId));
  return { deleted: true, strava, oauth_grants_revoked: oauthGrantsRevoked, photos_deleted: photosDeleted };
}
