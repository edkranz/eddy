import { env } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { resetUploadStateForTests } from '../src/strava/uploads';
import { createTestUser } from './helpers';
import { call, connect, FakeServices, noKeyEnv, uploadRow } from './strava-helpers';

let fake: FakeServices;
beforeEach(() => {
  resetUploadStateForTests();
  fake = new FakeServices().install();
});
afterEach(() => vi.restoreAllMocks());

describe('GET /v1/strava', () => {
  it('needs a session', async () => {
    expect((await call(null, '/v1/strava')).status).toBe(401);
  });

  it('is unavailable without the gateway key, and calls nothing', async () => {
    const u = await createTestUser();
    const res = await call(u.accessToken, '/v1/strava', {}, noKeyEnv);
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ available: false, connected: false, athlete_name: null, connected_at: null, needs_reconnect: false });
    expect(fake.calls).toHaveLength(0);
  });

  it('reports a user who has not connected', async () => {
    const u = await createTestUser();
    const body = await (await call(u.accessToken, '/v1/strava')).json();
    expect(body).toMatchObject({ available: true, connected: false });
    expect(fake.gatewayCalls[0]!.query.get('client_user')).toBe(u.userId);
  });

  it('reports the connected athlete, caches the check, and re-checks on refresh=1', async () => {
    const u = await createTestUser();
    fake.link(u.userId, { name: 'Eddie', connected_at: 1_790_000_000 });
    const body = await (await call(u.accessToken, '/v1/strava')).json();
    expect(body).toEqual({
      available: true, connected: true, athlete_name: 'Eddie', connected_at: new Date(1_790_000_000_000).toISOString(), needs_reconnect: false,
    });
    await call(u.accessToken, '/v1/strava');
    expect(fake.gatewayCalls).toHaveLength(1);
    await call(u.accessToken, '/v1/strava?refresh=1');
    expect(fake.gatewayCalls).toHaveLength(2);
  });

  it('asks for a reconnect when activity:write was not granted', async () => {
    const u = await createTestUser();
    fake.link(u.userId, { scopes: ['read'] });
    expect(await (await call(u.accessToken, '/v1/strava')).json()).toMatchObject({ connected: true, needs_reconnect: true });
  });

  it('falls back to the last known link when the gateway is down', async () => {
    const u = await createTestUser();
    await connect(u.accessToken, u.userId, fake);
    fake.gatewayOverrides.push(() => Response.json({ error: 'strava_unavailable', retry_after: 30 }, { status: 503 }));
    expect(await (await call(u.accessToken, '/v1/strava?refresh=1')).json()).toMatchObject({ available: true, connected: true });
    const other = await createTestUser();
    fake.gatewayOverrides.push(() => new Response('error code: 1010', { status: 403 }));
    expect(await (await call(other.accessToken, '/v1/strava')).json()).toMatchObject({ available: false, connected: false });
  });

  it('forgets a link the gateway no longer has', async () => {
    const u = await createTestUser();
    await connect(u.accessToken, u.userId, fake);
    fake.links.delete(u.userId);
    expect(await (await call(u.accessToken, '/v1/strava?refresh=1')).json()).toMatchObject({ available: true, connected: false });
    expect(await env.DB.prepare('SELECT 1 FROM strava_connections WHERE user_id = ?').bind(u.userId).first()).toBeNull();
  });
});

describe('POST /v1/strava/connect', () => {
  it('returns the gateway connect URL for this user, returning to eddy://strava/connected', async () => {
    const u = await createTestUser();
    const res = await call(u.accessToken, '/v1/strava/connect', { method: 'POST' });
    expect(res.status).toBe(200);
    const body = await res.json<{ connect_url: string }>();
    expect(body.connect_url).toMatch(/^https:\/\/gateway\.test\/connect\?ticket=/);
    expect(fake.gatewayCalls[0]!.json).toEqual({ client_user: u.userId, return: 'eddy://strava/connected' });
  });

  it('answers 503 strava_unavailable without the key or when the gateway fails, and 429 when rate-limited', async () => {
    const u = await createTestUser();
    const noKey = await call(u.accessToken, '/v1/strava/connect', { method: 'POST' }, noKeyEnv);
    expect(noKey.status).toBe(503);
    expect(await noKey.json()).toMatchObject({ error: { code: 'strava_unavailable' } });
    fake.gatewayOverrides.push(() => new Response('bad gateway', { status: 502 }));
    expect((await call(u.accessToken, '/v1/strava/connect', { method: 'POST' })).status).toBe(503);
    fake.gatewayOverrides.push(() => Response.json({ error: 'rate_limited' }, { status: 429 }));
    expect((await call(u.accessToken, '/v1/strava/connect', { method: 'POST' })).status).toBe(429);
  });
});

describe('DELETE /v1/strava/link', () => {
  it('unlinks at the gateway, forgets the connection and skips queued uploads', async () => {
    const u = await createTestUser();
    await connect(u.accessToken, u.userId, fake);
    const now = new Date().toISOString();
    await env.DB.prepare(
      `INSERT INTO strava_uploads (id, user_id, workout_id, status, attempts, next_attempt_at, created_at, updated_at)
       VALUES (?, ?, ?, 'pending', 1, ?, ?, ?)`,
    ).bind(crypto.randomUUID(), u.userId, 'w-pending', Date.now() + 60_000, now, now).run();
    await env.DB.prepare(
      `INSERT INTO strava_gtg_uploads (id, user_id, gtg_day, status, attempts, next_attempt_at, created_at, updated_at)
       VALUES (?, ?, '2026-10-19', 'pending', 0, ?, ?, ?)`,
    ).bind(crypto.randomUUID(), u.userId, Date.now() + 60_000, now, now).run();
    const res = await call(u.accessToken, '/v1/strava/link', { method: 'DELETE' });
    expect(res.status).toBe(204);
    expect(fake.links.has(u.userId)).toBe(false);
    expect(await (await call(u.accessToken, '/v1/strava')).json()).toMatchObject({ connected: false });
    expect(await uploadRow('w-pending')).toMatchObject({ status: 'skipped', last_error: 'disconnected' });
    expect(await env.DB.prepare('SELECT status, last_error FROM strava_gtg_uploads WHERE user_id = ?').bind(u.userId).first())
      .toEqual({ status: 'skipped', last_error: 'disconnected' });
  });

  it('keeps the connection when the gateway refuses', async () => {
    const u = await createTestUser();
    await connect(u.accessToken, u.userId, fake);
    fake.gatewayOverrides.push(() => Response.json({ error: 'strava_unavailable' }, { status: 503 }));
    expect((await call(u.accessToken, '/v1/strava/link', { method: 'DELETE' })).status).toBe(503);
    expect(await env.DB.prepare('SELECT 1 FROM strava_connections WHERE user_id = ?').bind(u.userId).first()).not.toBeNull();
  });
});
