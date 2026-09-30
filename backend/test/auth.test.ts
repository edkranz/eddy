import { env } from 'cloudflare:test';
import { Hono } from 'hono';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { requireUser } from '../src/auth/middleware';
import type { AppEnv } from '../src/env';
import { errorHandler } from '../src/lib/errors';
import { appleToken, installTestAppleKeys, removeTestAppleKeys } from './apple-keys';
import { api, authed, createTestUser, jsonBody } from './helpers';

beforeAll(installTestAppleKeys);
afterAll(removeTestAppleKeys);

interface Tokens {
  access_token: string;
  refresh_token: string;
  expires_in: number;
  user_id: string;
}

describe('POST /v1/auth/apple', () => {
  it('signs in, and the same Apple user gets the same account next time', async () => {
    const r1 = await api('/v1/auth/apple', jsonBody({ identity_token: await appleToken() }));
    expect(r1.status).toBe(200);
    const b1 = await r1.json<Tokens>();
    expect(b1.expires_in).toBe(3600);
    expect(b1.refresh_token.length).toBeGreaterThan(20);
    const r2 = await api('/v1/auth/apple', jsonBody({ identity_token: await appleToken() }));
    expect((await r2.json<Tokens>()).user_id).toBe(b1.user_id);
  });

  it('returns 401 for a bad token and 400 for a bad body', async () => {
    const bad = await api('/v1/auth/apple', jsonBody({ identity_token: await appleToken({}, { aud: 'x' }) }));
    expect(bad.status).toBe(401);
    expect((await bad.json<{ error: { code: string } }>()).error.code).toBe('unauthorized');
    expect((await api('/v1/auth/apple', jsonBody({}))).status).toBe(400);
    expect((await api('/v1/auth/apple', { method: 'POST', body: '{' })).status).toBe(400);
  });
});

describe('POST /v1/auth/refresh', () => {
  it('rotates tokens; the old refresh token stops working', async () => {
    const u = await createTestUser();
    const r = await api('/v1/auth/refresh', jsonBody({ refresh_token: u.refreshToken }));
    expect(r.status).toBe(200);
    expect((await r.json<Tokens>()).user_id).toBe(u.userId);
    expect((await api('/v1/auth/refresh', jsonBody({ refresh_token: u.refreshToken }))).status).toBe(401);
  });
});

describe('POST /v1/auth/dev', () => {
  it('signs in by apple_sub when DEV_AUTH=1', async () => {
    const r = await api('/v1/auth/dev', jsonBody({ apple_sub: 'dev-user' }));
    expect(r.status).toBe(200);
    const again = await api('/v1/auth/dev', jsonBody({ apple_sub: 'dev-user' }));
    expect((await again.json<Tokens>()).user_id).toBe((await r.json<Tokens>()).user_id);
  });

  it('is 404 when DEV_AUTH is not set', async () => {
    const { buildApp } = await import('../src/app');
    const r = await buildApp().request('/v1/auth/dev', jsonBody({ apple_sub: 'x' }), { ...env, DEV_AUTH: undefined });
    expect(r.status).toBe(404);
  });
});

describe('requireUser', () => {
  const app = new Hono<AppEnv>();
  app.onError(errorHandler);
  app.use('/p/*', requireUser);
  app.get('/p/me', (c) => c.json({ user_id: c.var.userId }));
  const call = async (path: string, init?: RequestInit) => app.request(path, init, env);

  it('sets userId from a valid token', async () => {
    const u = await createTestUser();
    expect(await (await authed(call, u.accessToken)('/p/me')).json()).toEqual({ user_id: u.userId });
  });

  it('rejects missing and invalid tokens with 401', async () => {
    expect((await call('/p/me')).status).toBe(401);
    expect((await authed(call, 'nope')('/p/me')).status).toBe(401);
  });
});
