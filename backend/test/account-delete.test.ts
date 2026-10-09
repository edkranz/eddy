import { env } from 'cloudflare:test';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { USER_OWNED_TABLES } from '../src/account/tables';
import { buildApp } from '../src/app';
import { createApiKey } from '../src/apikeys/service';
import type { Env } from '../src/env';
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

describe('account deletion: coverage', () => {
  it('every table with a user_id column is deleted (a migration adding one must add it to USER_OWNED_TABLES)', async () => {
    const schema = await tablesWithUserId();
    expect(schema.length).toBeGreaterThan(20);
    expect(schema.filter((t) => !USER_OWNED_TABLES.includes(t))).toEqual([]);
    expect(USER_OWNED_TABLES.filter((t) => !schema.includes(t))).toEqual([]);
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
    expect(Object.entries(before).filter(([, n]) => n === 0).map(([t]) => t)).toEqual([]);
    const otherBefore = await rowCounts(b.userId);

    const res = await call(stravaEnv, a.accessToken);
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ deleted: true, strava: 'unlinked', oauth_grants_revoked: 0, photos_deleted: 0 });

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
    expect((await res.json<{ photos_deleted: number }>()).photos_deleted).toBe(2);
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

  it('still deletes when the Strava gateway is down, and logs no secret', async () => {
    const u = await createTestUser();
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {});
    vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) => {
      if (String(input instanceof Request ? input.url : input).startsWith(GATEWAY)) throw new TypeError('connection refused');
      throw new Error('unexpected fetch');
    });
    const res = await call(stravaEnv, u.accessToken);
    expect(res.status).toBe(200);
    expect((await res.json<{ strava: string }>()).strava).toBe('failed');
    expect((await rowCounts(u.userId)).users).toBe(0);
    const logged = warn.mock.calls.map((c) => String(c[0])).join('\n');
    expect(logged).toContain('strava');
    expect(logged).not.toContain(stravaEnv.STRAVA_GATEWAY_KEY!);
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

describe('account deletion: credentials stop working', () => {
  it('refuses the deleted user\'s access token, refresh token and API key at once', async () => {
    const u = await createTestUser();
    const second = await createTestUser(env, `again-${u.userId}`); // a second account, to prove only the user's go
    const { key } = await createApiKey(env.DB, u.userId, 'Claude');
    expect((await call(env, u.accessToken)).status).toBe(200);

    const sync = await authed(api, u.accessToken)('/v1/sync', jsonBody({ cursor: 0, changes: [] }));
    expect(sync.status).toBe(401);
    expect((await api('/v1/auth/refresh', jsonBody({ refresh_token: u.refreshToken }))).status).toBe(401);
    expect((await api('/v1/auth/key', jsonBody({ api_key: key }))).status).toBe(401);
    const mcp = await workerFetch(`${BASE()}/mcp`, {
      method: 'POST', headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream' },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/list' }),
    });
    expect(mcp.status).toBe(401);
    // A token issued before the deletion can't write rows for the account that is gone.
    expect(await env.DB.prepare('SELECT COUNT(*) AS n FROM user_settings WHERE user_id = ?').bind(u.userId).first('n')).toBe(0);
    expect((await authed(api, second.accessToken)('/v1/sync', jsonBody({ cursor: 0, changes: [] }))).status).toBe(200);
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
    expect((await deleted.json<{ oauth_grants_revoked: number }>()).oauth_grants_revoked).toBe(1);

    await expect(connectWithToken(access_token)).rejects.toThrow();
    const refreshed = await workerFetch(`${BASE()}/oauth/token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'refresh_token', refresh_token, client_id: clientId }).toString(),
    });
    expect(refreshed.status).toBe(400);
  });
});
