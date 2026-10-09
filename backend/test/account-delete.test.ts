import { getOAuthApi } from '@cloudflare/workers-oauth-provider';
import { env } from 'cloudflare:test';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { deleteUserRowsStatements } from '../src/account/delete';
import { PURGE_MAX_DELAY_MS, runAccountPurges } from '../src/account/purges';
import { RETAINED_AFTER_DELETION, USER_OWNED_TABLES } from '../src/account/tables';
import { buildApp } from '../src/app';
import { createApiKey } from '../src/apikeys/service';
import type { Env } from '../src/env';
import { uuidv7 } from '../src/lib/ids';
import { mcpApiHandler } from '../src/mcp/handler';
import { buildOAuthOptions } from '../src/oauth/provider';
import { applyChanges } from '../src/sync/service';
import { deleteBody, rowCounts, seedEverything, tablesWithUserId } from './account-helpers';
import { api, authed, createTestUser, jsonBody } from './helpers';
import { connectWithToken } from './mcp-harness';
import { apiFetch, BASE, workerFetch } from './m4-fixtures';
import { cookieHeader, openConsent, pkce, REDIRECT, registerClient, submitConsent } from './oauth-harness';
import { FakeServices, GATEWAY, stravaEnv } from './strava-helpers';

afterEach(() => vi.restoreAllMocks());

const app = buildApp();
const call = (e: Env, token: string, init: RequestInit = deleteBody()) =>
  app.request('/v1/account', { ...init, headers: { ...(init.headers as Record<string, string>), Authorization: `Bearer ${token}` } }, e);

/** A folder row as the app pushes it. */
const folder = () => ({ table: 'routine_folders', row: { id: uuidv7(), name: 'Late', sort: 0, updated_at: new Date().toISOString() } });
const pending = (userId: string) => env.DB.prepare('SELECT step FROM account_purges WHERE user_id = ? ORDER BY step').bind(userId)
  .all<{ step: string }>().then((r) => r.results.map((x) => x.step));
const later = () => Date.now() + PURGE_MAX_DELAY_MS + 1;

describe('account deletion: coverage', () => {
  it('every table with a user_id column is deleted (a migration adding one must add it to USER_OWNED_TABLES)', async () => {
    const schema = (await tablesWithUserId()).filter((t) => !(RETAINED_AFTER_DELETION as readonly string[]).includes(t));
    expect(schema.length).toBeGreaterThan(20);
    expect(schema.filter((t) => !USER_OWNED_TABLES.includes(t))).toEqual([]);
    expect(USER_OWNED_TABLES.filter((t) => !schema.includes(t))).toEqual([]);
    // Sessions and API keys go first in the transaction.
    expect(USER_OWNED_TABLES.slice(0, 2)).toEqual(['sessions', 'api_keys']);
  });

  it('removes every row of the user in every table, and the user, and leaves other users alone', async () => {
    const services = new FakeServices().install();
    const a = await createTestUser();
    const b = await createTestUser();
    await seedEverything(a.userId);
    await seedEverything(b.userId);
    services.link(a.userId);

    // The fixture fills every user-owned table: a new table without a fixture row fails here, not silently later.
    const before = await rowCounts(a.userId);
    expect(Object.entries(before).filter(([t, n]) => n === 0 && !(RETAINED_AFTER_DELETION as readonly string[]).includes(t)).map(([t]) => t)).toEqual([]);
    const otherBefore = await rowCounts(b.userId);

    const res = await call(stravaEnv, a.accessToken);
    expect(res.status).toBe(200);
    expect(res.headers.get('cache-control')).toBe('no-store');
    expect(await res.json()).toEqual({
      deleted: true, strava: 'unlinked', oauth_grants: 'revoked', oauth_grants_revoked: 0, photos: 'deleted', photos_deleted: 0, retrying: [],
    });

    const after = await rowCounts(a.userId);
    expect(Object.entries(after).filter(([, n]) => n !== 0)).toEqual([]);
    expect(await rowCounts(b.userId)).toEqual(otherBefore);
    // Strava was unlinked at the gateway for this user only, without the key or a token in the request body.
    const unlink = services.gatewayCalls.filter((c) => c.method === 'DELETE' && c.path === '/v1/link');
    expect(unlink.map((c) => c.json)).toEqual([{ client_user: a.userId }]);
    expect(services.links.has(a.userId)).toBe(false);
  });

  it('removes the user\'s progress photos from R2', async () => {
    const u = await createTestUser();
    const other = await createTestUser();
    await env.MEDIA!.put(`photos/${u.userId}/a.jpg`, 'x');
    await env.MEDIA!.put(`photos/${u.userId}/b.jpg`, 'y');
    await env.MEDIA!.put(`photos/${other.userId}/c.jpg`, 'z');
    const res = await call(env, u.accessToken);
    expect(await res.json()).toMatchObject({ photos: 'deleted', photos_deleted: 2 });
    expect((await env.MEDIA!.list({ prefix: `photos/${u.userId}/` })).objects).toEqual([]);
    expect(await env.MEDIA!.head(`photos/${other.userId}/c.jpg`)).not.toBeNull();
  });
});

describe('account deletion: request rules', () => {
  it('needs a signed-in user', async () => {
    expect((await api('/v1/account', deleteBody())).status).toBe(401);
  });

  it('needs {"confirm":"DELETE"} and deletes nothing without it', async () => {
    const u = await createTestUser();
    for (const init of [deleteBody('delete'), deleteBody(true), { method: 'DELETE' }, { ...deleteBody(), body: 'not json' }]) {
      const res = await call(env, u.accessToken, init);
      expect(res.status).toBe(400);
      expect((await res.json<{ error: { code: string; message: string } }>()).error.message).toContain('{"confirm":"DELETE"}');
    }
    expect((await rowCounts(u.userId)).users).toBe(1);
  });

  it('GET /v1/me (the app\'s check after an unconfirmed deletion) answers 401 once the account is gone', async () => {
    const u = await createTestUser();
    const get = () => authed(api, u.accessToken)('/v1/me');
    expect((await get()).status).toBe(200);
    expect((await call(env, u.accessToken)).status).toBe(200);
    expect((await get()).status).toBe(401);
  });

  it('reports a user Strava never linked, and an unconfigured gateway', async () => {
    const services = new FakeServices().install();
    services.gatewayOverrides.push(() => Response.json({ error: 'not_connected' }, { status: 404 }));
    const u = await createTestUser();
    expect((await (await call(stravaEnv, u.accessToken)).json<{ strava: string }>()).strava).toBe('not_linked');
    const v = await createTestUser();
    expect((await (await call(env, v.accessToken)).json<{ strava: string }>()).strava).toBe('unavailable');
  });
});

describe('account deletion: steps outside D1 are retried until they finish', () => {
  it('deletes the account when the Strava gateway is down, logs no secret, and the cron unlinks later', async () => {
    const u = await createTestUser();
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {});
    vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) => {
      if (String(input instanceof Request ? input.url : input).startsWith(GATEWAY)) throw new TypeError('connection refused');
      throw new Error('unexpected fetch');
    });
    const res = await call(stravaEnv, u.accessToken);
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ deleted: true, strava: 'failed', retrying: ['strava'] });
    expect((await rowCounts(u.userId)).users).toBe(0);
    expect(await pending(u.userId)).toEqual(['strava']);
    const logged = warn.mock.calls.map((c) => String(c[0])).join('\n');
    expect(logged).toContain('strava');
    expect(logged).not.toContain(stravaEnv.STRAVA_GATEWAY_KEY!);

    // Not due yet: the cron leaves it alone. Still down when due: one more attempt, kept.
    expect(await runAccountPurges(stravaEnv)).toEqual({ done: 0, failed: 0 });
    expect(await runAccountPurges(stravaEnv, later())).toMatchObject({ failed: 1 });
    expect(await env.DB.prepare('SELECT attempts FROM account_purges WHERE user_id = ?').bind(u.userId).first('attempts')).toBe(2);

    // The gateway is back: the next due run unlinks and the record goes.
    vi.restoreAllMocks();
    const services = new FakeServices().install();
    services.link(u.userId);
    expect(await runAccountPurges(stravaEnv, later() + PURGE_MAX_DELAY_MS)).toMatchObject({ done: 1, failed: 0 });
    expect(services.links.has(u.userId)).toBe(false);
    expect(await pending(u.userId)).toEqual([]);
  });

  it('a leftover OAuth token is refused while its grant is still in KV, and the cron revokes the grant later', async () => {
    const clientId = await registerClient();
    const { verifier, challenge } = await pkce();
    const consent = await openConsent(clientId, challenge);
    const sub = `oauth-kv-down-${crypto.randomUUID()}`;
    const approved = await submitConsent(consent.url, cookieHeader(consent.res), { handle: consent.handle, decision: 'approve', dev_sub: sub });
    const code = new URL(approved.headers.get('Location')!).searchParams.get('code')!;
    const token = await workerFetch(`${BASE()}/oauth/token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'authorization_code', code, redirect_uri: REDIRECT, client_id: clientId, code_verifier: verifier, resource: `${BASE()}/mcp` }).toString(),
    });
    const { access_token } = await token.json<{ access_token: string }>();
    const session = await (await workerFetch(`${BASE()}/v1/auth/dev`, jsonBody({ apple_sub: sub }))).json<{ access_token: string; user_id: string }>();

    // KV refuses to list grants during the deletion: the account goes anyway, and the grant stays behind.
    const kvDown: Env = {
      ...env,
      OAUTH_KV: new Proxy(env.OAUTH_KV, {
        get(target, prop) {
          if (prop === 'list') return async () => { throw new Error('KV unavailable'); };
          const v = Reflect.get(target, prop, target) as unknown;
          return typeof v === 'function' ? (v as (...a: unknown[]) => unknown).bind(target) : v;
        },
      }),
    };
    vi.spyOn(console, 'warn').mockImplementation(() => {});
    const deleted = await call(kvDown, session.access_token);
    expect(await deleted.json()).toMatchObject({ deleted: true, oauth_grants: 'failed', retrying: ['oauth'] });
    const oauth = getOAuthApi(buildOAuthOptions(env.PUBLIC_BASE_URL, { api: mcpApiHandler, default: { fetch: () => new Response(null) } }), env);
    expect((await oauth.listUserGrants(session.user_id)).items).toHaveLength(1);

    // The provider still accepts the token (its grant is in KV); /mcp refuses it because the user is gone.
    await expect(connectWithToken(access_token)).rejects.toThrow();
    const direct = await mcpApiHandler.fetch(
      new Request(`${BASE()}/mcp`, { method: 'POST' }), env,
      { props: { userId: session.user_id, via: 'oauth' }, waitUntil: () => {}, passThroughOnException: () => {} } as unknown as ExecutionContext,
    );
    expect(direct.status).toBe(401);

    expect(await runAccountPurges(env, later())).toMatchObject({ done: 1 });
    expect((await oauth.listUserGrants(session.user_id)).items).toEqual([]);
    expect(await pending(session.user_id)).toEqual([]);
  });

  it('a Worker cut off after the transaction leaves every step to the cron', async () => {
    const u = await createTestUser();
    await env.MEDIA!.put(`photos/${u.userId}/a.jpg`, 'x');
    // What deleteAccount's transaction writes, without the steps that would follow it.
    const { recordPurgesStatements } = await import('../src/account/purges');
    await env.DB.batch([...deleteUserRowsStatements(env.DB, u.userId), ...recordPurgesStatements(env.DB, u.userId, Date.now())]);
    expect(await pending(u.userId)).toEqual(['oauth', 'photos', 'strava']);
    for (let i = 0; i < 5 && (await pending(u.userId)).length > 0; i++) await runAccountPurges(env, later());
    expect(await pending(u.userId)).toEqual([]);
    expect((await env.MEDIA!.list({ prefix: `photos/${u.userId}/` })).objects).toEqual([]);
  });
});

describe('account deletion: credentials stop working', () => {
  it('refuses the deleted user\'s access token, refresh token and API key at once, and writes nothing more', async () => {
    const u = await createTestUser();
    const second = await createTestUser(env, `again-${u.userId}`); // a second account, to prove only the user's go
    const { key } = await createApiKey(env.DB, u.userId, 'Claude');
    // The token is in use (and its session remembered) before the deletion.
    expect((await authed(api, u.accessToken)('/v1/sync', jsonBody({ cursor: 0, changes: [folder()] }))).status).toBe(200);
    expect((await call(env, u.accessToken)).status).toBe(200);

    const late = folder();
    const sync = await authed(api, u.accessToken)('/v1/sync', jsonBody({ cursor: 0, changes: [late] }));
    expect(sync.status).toBe(401);
    expect(await env.DB.prepare('SELECT COUNT(*) AS n FROM routine_folders WHERE id = ?').bind(late.row.id).first('n')).toBe(0);
    expect((await api('/v1/auth/refresh', jsonBody({ refresh_token: u.refreshToken }))).status).toBe(401);
    expect((await api('/v1/auth/key', jsonBody({ api_key: key }))).status).toBe(401);
    const mcp = await workerFetch(`${BASE()}/mcp`, {
      method: 'POST', headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream' },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/list' }),
    });
    expect(mcp.status).toBe(401);
    // A token issued before the deletion can't write rows for the account that is gone.
    expect(await env.DB.prepare('SELECT COUNT(*) AS n FROM user_settings WHERE user_id = ?').bind(u.userId).first('n')).toBe(0);
    expect((await authed(api, second.accessToken)('/v1/sync', jsonBody({ cursor: 0, changes: [folder()] }))).status).toBe(200);
  });

  it('a session another isolate still remembers cannot write: the seq reservation fails the batch', async () => {
    const u = await createTestUser();
    expect((await authed(api, u.accessToken)('/v1/sync', jsonBody({ cursor: 0, changes: [folder()] }))).status).toBe(200);
    // The account goes without this isolate hearing of it (as when another isolate served the DELETE).
    await env.DB.batch(deleteUserRowsStatements(env.DB, u.userId));

    const late = folder();
    const res = await authed(api, u.accessToken)('/v1/sync', jsonBody({ cursor: 0, changes: [late] }));
    expect(res.status).toBe(401);
    expect(await env.DB.prepare('SELECT COUNT(*) AS n FROM routine_folders WHERE id = ?').bind(late.row.id).first('n')).toBe(0);
    expect(await env.DB.prepare('SELECT COUNT(*) AS n FROM sync_counters WHERE user_id = ?').bind(u.userId).first('n')).toBe(0);
    // Every server write reserves its seq the same way.
    await expect(applyChanges(env.DB, u.userId, [folder()])).rejects.toMatchObject({ status: 401 });

    // Photo uploads check the account before storing anything.
    const form = new FormData();
    form.set('file', new File([new Uint8Array([1, 2, 3])], 'a.jpg', { type: 'image/jpeg' }));
    form.set('id', uuidv7());
    form.set('pose', 'front');
    form.set('at', '2026-10-01T00:00:00.000Z');
    const photo = await authed(api, u.accessToken)('/v1/photos', { method: 'POST', body: form });
    expect(photo.status).toBe(401);
    expect((await env.MEDIA!.list({ prefix: `photos/${u.userId}/` })).objects).toEqual([]);
  });

  it('revokes MCP OAuth grants, and a leftover OAuth token is refused', async () => {
    const clientId = await registerClient();
    const { verifier, challenge } = await pkce();
    const consent = await openConsent(clientId, challenge);
    const sub = `oauth-delete-${crypto.randomUUID()}`;
    const approved = await submitConsent(consent.url, cookieHeader(consent.res), { handle: consent.handle, decision: 'approve', dev_sub: sub });
    const code = new URL(approved.headers.get('Location')!).searchParams.get('code')!;
    const token = await workerFetch(`${BASE()}/oauth/token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'authorization_code', code, redirect_uri: REDIRECT, client_id: clientId, code_verifier: verifier, resource: `${BASE()}/mcp` }).toString(),
    });
    const { access_token, refresh_token } = await token.json<{ access_token: string; refresh_token: string }>();
    const client = await connectWithToken(access_token);
    await client.close();

    // The app's session for the same Apple account deletes it (through the whole Worker, as in production).
    const res = await workerFetch(`${BASE()}/v1/auth/dev`, jsonBody({ apple_sub: sub }));
    const session = await res.json<{ access_token: string; user_id: string }>();
    const deleted = await apiFetch('/v1/account', session.access_token, deleteBody());
    expect(deleted.status).toBe(200);
    expect(await deleted.json()).toMatchObject({ oauth_grants: 'revoked', oauth_grants_revoked: 1 });

    await expect(connectWithToken(access_token)).rejects.toThrow();
    const refreshed = await workerFetch(`${BASE()}/oauth/token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'refresh_token', refresh_token, client_id: clientId }).toString(),
    });
    expect(refreshed.status).toBe(400);
  });
});
