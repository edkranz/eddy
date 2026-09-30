import { SignJWT } from 'jose';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { verifyAppleIdentityToken } from '../src/auth/apple';
import { appleToken, installTestAppleKeys, removeTestAppleKeys } from './apple-keys';

beforeAll(installTestAppleKeys);
afterAll(removeTestAppleKeys);

describe('verifyAppleIdentityToken', () => {
  it('accepts a valid token and returns sub and email', async () => {
    expect(await verifyAppleIdentityToken(await appleToken(), 'au.eddy.app')).toEqual({
      sub: '001234.abcdef.1234',
      email: 'ed@example.com',
    });
  });

  it('omits email when the token has none', async () => {
    expect(await verifyAppleIdentityToken(await appleToken({ email: undefined }), 'au.eddy.app')).toEqual({
      sub: '001234.abcdef.1234',
    });
  });

  it.each([
    ['wrong audience', { aud: 'com.someone.else' }],
    ['wrong issuer', { iss: 'https://evil.example.com' }],
    ['expired', { exp: Math.floor(Date.now() / 1000) - 60 }],
    ['signed by a key not in the JWKS', { foreignKey: true }],
  ])('rejects a token with %s', async (_name, opts) => {
    await expect(verifyAppleIdentityToken(await appleToken({}, opts), 'au.eddy.app')).rejects.toMatchObject({
      status: 401,
      code: 'unauthorized',
    });
  });

  it('rejects garbage and wrong algorithms without calling jose', async () => {
    await expect(verifyAppleIdentityToken('not.a.jwt', 'au.eddy.app')).rejects.toMatchObject({ status: 401 });
    await expect(verifyAppleIdentityToken('', 'au.eddy.app')).rejects.toMatchObject({ status: 401 });
    const hs = await new SignJWT({}).setProtectedHeader({ alg: 'HS256' }).sign(new TextEncoder().encode('k'.repeat(32)));
    await expect(verifyAppleIdentityToken(hs, 'au.eddy.app')).rejects.toMatchObject({ status: 401 });
  });

  it('accepts any of several audiences (app bundle ID or web Services ID)', async () => {
    const t = await appleToken({}, { aud: 'au.eddy.web' });
    expect((await verifyAppleIdentityToken(t, ['au.eddy.app', 'au.eddy.web'])).sub).toBe('001234.abcdef.1234');
  });
});
