import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { api, authed, createTestUser } from './helpers';

const unlinkedUser = () => createTestUser(env, `unlinked:${crypto.randomUUID()}`);

describe('GET /v1/me', () => {
  it('reports apple_linked false for an account created without Apple', async () => {
    const u = await unlinkedUser();
    const res = await authed(api, u.accessToken)('/v1/me');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ user_id: u.userId, apple_linked: false });
  });

  it('reports apple_linked true for an Apple account', async () => {
    const u = await createTestUser();
    expect(await (await authed(api, u.accessToken)('/v1/me')).json()).toEqual({ user_id: u.userId, apple_linked: true });
  });

  it('requires a session', async () => {
    expect((await api('/v1/me')).status).toBe(401);
  });
});
