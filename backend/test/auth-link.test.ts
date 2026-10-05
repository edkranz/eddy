import { env } from 'cloudflare:test';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { appleToken, installTestAppleKeys, removeTestAppleKeys } from './apple-keys';
import { api, authed, createTestUser, jsonBody } from './helpers';

beforeAll(installTestAppleKeys);
afterAll(removeTestAppleKeys);

const unlinkedUser = () => createTestUser(env, `unlinked:${crypto.randomUUID()}`);
const newSub = () => `001234.${crypto.randomUUID().replace(/-/g, '')}.1234`;
const appleSubOf = async (userId: string) =>
  (await env.DB.prepare('SELECT apple_sub FROM users WHERE id = ?').bind(userId).first<{ apple_sub: string }>())!.apple_sub;
const errorCode = async (res: Response) => (await res.json<{ error: { code: string } }>()).error.code;

describe('POST /v1/auth/apple/link', () => {
  const link = (accessToken: string, identityToken: string) =>
    authed(api, accessToken)('/v1/auth/apple/link', jsonBody({ identity_token: identityToken }));

  it('links an unlinked account, after which Sign in with Apple reaches the same account', async () => {
    const u = await unlinkedUser();
    const sub = newSub();
    const res = await link(u.accessToken, await appleToken({}, { sub }));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ user_id: u.userId, apple_linked: true });
    expect(await appleSubOf(u.userId)).toBe(sub);
    const signIn = await api('/v1/auth/apple', jsonBody({ identity_token: await appleToken({}, { sub }) }));
    expect((await signIn.json<{ user_id: string }>()).user_id).toBe(u.userId);
  });

  it('is a no-op when the account is already linked to that Apple ID', async () => {
    const sub = newSub();
    const u = await createTestUser(env, sub);
    const res = await link(u.accessToken, await appleToken({}, { sub }));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ user_id: u.userId, apple_linked: true });
    expect(await appleSubOf(u.userId)).toBe(sub);
  });

  it('is 409 when the Apple ID belongs to another account', async () => {
    const sub = newSub();
    await createTestUser(env, sub);
    const u = await unlinkedUser();
    const before = await appleSubOf(u.userId);
    const res = await link(u.accessToken, await appleToken({}, { sub }));
    expect(res.status).toBe(409);
    expect(await errorCode(res)).toBe('conflict');
    expect(await appleSubOf(u.userId)).toBe(before);
  });

  it('is 409 when the account is already linked to a different Apple ID', async () => {
    const original = newSub();
    const u = await createTestUser(env, original);
    const res = await link(u.accessToken, await appleToken({}, { sub: newSub() }));
    expect(res.status).toBe(409);
    expect(await errorCode(res)).toBe('conflict');
    expect(await appleSubOf(u.userId)).toBe(original);
  });

  it('rejects an identity token for another audience or with a bad signature', async () => {
    const u = await unlinkedUser();
    const wrongAud = await link(u.accessToken, await appleToken({}, { sub: newSub(), aud: 'au.eddy.web' }));
    expect(wrongAud.status).toBe(401);
    const forged = await link(u.accessToken, await appleToken({}, { sub: newSub(), foreignKey: true }));
    expect(forged.status).toBe(401);
    expect((await appleSubOf(u.userId)).startsWith('unlinked:')).toBe(true);
  });

  it('requires a session and a body', async () => {
    expect((await api('/v1/auth/apple/link', jsonBody({ identity_token: await appleToken() }))).status).toBe(401);
    const u = await unlinkedUser();
    expect((await authed(api, u.accessToken)('/v1/auth/apple/link', jsonBody({}))).status).toBe(400);
  });
});
