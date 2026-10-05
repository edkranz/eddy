import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createApiKey, generateApiKey, listApiKeys, revokeApiKey } from '../src/apikeys/service';
import { api, authed, createTestUser, jsonBody } from './helpers';

interface Tokens {
  access_token: string;
  refresh_token: string;
  expires_in: number;
  user_id: string;
}

async function expectUnauthorized(res: Response): Promise<void> {
  expect(res.status).toBe(401);
  const body = await res.json<{ error: { code: string; message: string; details?: unknown } }>();
  expect(body.error.code).toBe('unauthorized');
  expect(body.error.message).toBe('Invalid access key');
  expect(body.error.details).toBeUndefined();
}

describe('POST /v1/auth/key', () => {
  it('exchanges a live eddy_ key for a session with a rotating refresh token', async () => {
    const { userId } = await createTestUser();
    const { key } = await createApiKey(env.DB, userId, 'iPhone');
    const res = await api('/v1/auth/key', jsonBody({ api_key: key }));
    expect(res.status).toBe(200);
    const tokens = await res.json<Tokens>();
    expect(tokens.user_id).toBe(userId);
    expect(tokens.expires_in).toBe(3600);
    expect(Object.keys(tokens).sort()).toEqual(['access_token', 'expires_in', 'refresh_token', 'user_id']);

    // The access token works on user routes, and the refresh token rotates like an Apple session.
    expect((await authed(api, tokens.access_token)('/v1/api-keys')).status).toBe(200);
    const refreshed = await api('/v1/auth/refresh', jsonBody({ refresh_token: tokens.refresh_token }));
    expect(refreshed.status).toBe(200);
    expect((await api('/v1/auth/refresh', jsonBody({ refresh_token: tokens.refresh_token }))).status).toBe(401);
  });

  it('records last use of the key', async () => {
    const { userId } = await createTestUser();
    const { key } = await createApiKey(env.DB, userId, 'iPhone');
    await api('/v1/auth/key', jsonBody({ api_key: key }));
    expect((await listApiKeys(env.DB, userId))[0]!.last_used_at).not.toBeNull();
  });

  it('rejects a revoked key', async () => {
    const { userId } = await createTestUser();
    const { key, id } = await createApiKey(env.DB, userId, 'iPhone');
    await revokeApiKey(env.DB, userId, id);
    await expectUnauthorized(await api('/v1/auth/key', jsonBody({ api_key: key })));
  });

  it('rejects an unknown key', async () => {
    await expectUnauthorized(await api('/v1/auth/key', jsonBody({ api_key: generateApiKey() })));
  });

  it('rejects malformed input with the same 401', async () => {
    const { userId } = await createTestUser();
    const { key } = await createApiKey(env.DB, userId, 'iPhone');
    const bodies: RequestInit[] = [
      jsonBody({ api_key: `${key}x` }),
      jsonBody({ api_key: key.replace('eddy_', 'aiofit_') }),
      jsonBody({ api_key: '' }),
      jsonBody({ api_key: 42 }),
      jsonBody({}),
      jsonBody(null),
      { method: 'POST', body: '{' },
    ];
    for (const init of bodies) await expectUnauthorized(await api('/v1/auth/key', init));
  });

  it('does not create a session for a rejected key', async () => {
    const before = await env.DB.prepare('SELECT COUNT(*) AS n FROM sessions').first<{ n: number }>();
    await api('/v1/auth/key', jsonBody({ api_key: generateApiKey() }));
    const after = await env.DB.prepare('SELECT COUNT(*) AS n FROM sessions').first<{ n: number }>();
    expect(after!.n).toBe(before!.n);
  });
});
