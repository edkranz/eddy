import { createExecutionContext, env } from 'cloudflare:test';
import { afterEach, describe, expect, it, vi } from 'vitest';
import worker from '../src/index';
import { ApiError } from '../src/lib/errors';
import { appleWeb, buildAppleAuthorizeUrl, createAppleClientSecret, exchangeAppleCode } from '../src/oauth/apple-web';
import { BASE } from './m4-fixtures';
import { cookieHeader, openConsent, pkce, REDIRECT, registerClient, submitConsent } from './oauth-harness';

async function testKey(): Promise<{ pem: string; publicKey: CryptoKey }> {
  const pair = (await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify'])) as CryptoKeyPair;
  const der = new Uint8Array((await crypto.subtle.exportKey('pkcs8', pair.privateKey)) as ArrayBuffer);
  const b64 = btoa(String.fromCharCode(...der));
  return { pem: `-----BEGIN PRIVATE KEY-----\n${b64.match(/.{1,64}/g)!.join('\n')}\n-----END PRIVATE KEY-----`, publicKey: pair.publicKey };
}

const fromB64url = (s: string) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - (s.length % 4)) % 4)), (c) => c.charCodeAt(0));

afterEach(() => vi.restoreAllMocks());

describe('Apple web helpers', () => {
  it('builds a query-mode authorize URL without scopes', () => {
    const url = new URL(buildAppleAuthorizeUrl({ clientId: 'au.eddy.web', redirectUri: 'https://api.eddy.au/oauth/apple/callback', state: 's1' }));
    expect(url.origin + url.pathname).toBe('https://appleid.apple.com/auth/authorize');
    expect(Object.fromEntries(url.searchParams)).toEqual({
      client_id: 'au.eddy.web', redirect_uri: 'https://api.eddy.au/oauth/apple/callback', response_type: 'code', response_mode: 'query', state: 's1',
    });
  });

  it('signs an ES256 client secret that verifies with the public key', async () => {
    const { pem, publicKey } = await testKey();
    const now = Date.parse('2026-10-01T00:00:00.000Z');
    const jwt = await createAppleClientSecret({ teamId: 'TEAM123456', keyId: 'KEY1234567', clientId: 'au.eddy.web', privateKeyPem: pem.replace(/\n/g, '\\n'), now });
    const [h = '', p = '', s = ''] = jwt.split('.');
    expect(JSON.parse(new TextDecoder().decode(fromB64url(h)))).toEqual({ alg: 'ES256', kid: 'KEY1234567', typ: 'JWT' });
    expect(JSON.parse(new TextDecoder().decode(fromB64url(p)))).toEqual({
      iss: 'TEAM123456', iat: now / 1000, exp: now / 1000 + 300, aud: 'https://appleid.apple.com', sub: 'au.eddy.web',
    });
    const ok = await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, publicKey, fromB64url(s), new TextEncoder().encode(`${h}.${p}`));
    expect(ok).toBe(true);
  });

  it('exchanges a code for an id_token and reports upstream failures', async () => {
    let seen: { url: string; body: URLSearchParams } | undefined;
    const fetchFn = (async (input: RequestInfo | URL, init?: RequestInit) => {
      seen = { url: String(input), body: new URLSearchParams(String(init?.body)) };
      return Response.json({ id_token: 'the.id.token', access_token: 'a' });
    }) as typeof fetch;
    const idToken = await exchangeAppleCode({ code: 'c1', clientId: 'au.eddy.web', clientSecret: 'jwt', redirectUri: 'https://api.eddy.au/oauth/apple/callback', fetchFn });
    expect(idToken).toBe('the.id.token');
    expect(seen?.url).toBe('https://appleid.apple.com/auth/token');
    expect(Object.fromEntries(seen!.body)).toEqual({
      client_id: 'au.eddy.web', client_secret: 'jwt', code: 'c1', grant_type: 'authorization_code', redirect_uri: 'https://api.eddy.au/oauth/apple/callback',
    });
    const failing = (async () => new Response('{"error":"invalid_grant"}', { status: 400 })) as typeof fetch;
    await expect(exchangeAppleCode({ code: 'c', clientId: 'x', clientSecret: 'y', redirectUri: 'z', fetchFn: failing }))
      .rejects.toMatchObject({ status: 502, code: 'upstream_error' });
  });
});

describe('GET /oauth/apple/callback', () => {
  async function appleEnv() {
    const { pem } = await testKey();
    return { ...env, DEV_AUTH: '0', APPLE_TEAM_ID: 'TEAM123456', APPLE_KEY_ID: 'KEY1234567', APPLE_PRIVATE_KEY: pem };
  }

  async function startAppleSignIn(e: typeof env) {
    const fetcher = (input: string, init?: RequestInit) =>
      worker.fetch(new Request(input, init) as Parameters<typeof worker.fetch>[0], e, createExecutionContext());
    const clientId = await registerClient(fetcher);
    const { challenge } = await pkce();
    const consent = await openConsent(clientId, challenge, fetcher);
    expect(consent.html).not.toContain('name="dev_sub"');
    const toApple = await submitConsent(consent.url, cookieHeader(consent.res), { handle: consent.handle, decision: 'approve' }, fetcher);
    expect(toApple.status).toBe(302);
    const appleUrl = new URL(toApple.headers.get('Location')!);
    expect(appleUrl.origin).toBe('https://appleid.apple.com');
    return { fetcher, state: appleUrl.searchParams.get('state')!, cookie: cookieHeader(consent.res, toApple) };
  }

  it('completes authorization for the Apple user', async () => {
    const e = await appleEnv();
    const exchange = vi.spyOn(appleWeb, 'exchangeCode').mockResolvedValue('fake.id.token');
    const verify = vi.spyOn(appleWeb, 'verifyIdToken').mockResolvedValue({ sub: 'apple-web-sub-1' });
    const { fetcher, state, cookie } = await startAppleSignIn(e);
    const res = await fetcher(`${BASE()}/oauth/apple/callback?code=apple-code&state=${encodeURIComponent(state)}`, { headers: { Cookie: cookie }, redirect: 'manual' });
    expect(res.status).toBe(302);
    const location = new URL(res.headers.get('Location')!);
    expect(`${location.origin}${location.pathname}`).toBe(REDIRECT);
    expect(location.searchParams.get('code')).toBeTruthy();
    expect(location.searchParams.get('state')).toBe('st-123');
    expect(exchange).toHaveBeenCalledWith(expect.anything(), 'apple-code');
    expect(verify).toHaveBeenCalledWith('fake.id.token', 'au.eddy.web');
    expect(await env.DB.prepare('SELECT id FROM users WHERE apple_sub = ?').bind('apple-web-sub-1').first()).not.toBeNull();
  });

  it('returns access_denied to the client when the user cancels at Apple', async () => {
    const e = await appleEnv();
    const { fetcher, state, cookie } = await startAppleSignIn(e);
    const res = await fetcher(`${BASE()}/oauth/apple/callback?error=user_cancelled_authorize&state=${encodeURIComponent(state)}`, { headers: { Cookie: cookie }, redirect: 'manual' });
    expect(res.status).toBe(302);
    expect(new URL(res.headers.get('Location')!).searchParams.get('error')).toBe('access_denied');
  });

  it('refuses a callback without the binding cookie', async () => {
    const e = await appleEnv();
    const { fetcher, state } = await startAppleSignIn(e);
    const res = await fetcher(`${BASE()}/oauth/apple/callback?code=x&state=${encodeURIComponent(state)}`);
    expect(res.status).toBe(400);
  });

  it('shows an error page when Apple rejects the code', async () => {
    const e = await appleEnv();
    vi.spyOn(appleWeb, 'exchangeCode').mockRejectedValue(new ApiError(502, 'upstream_error', 'Apple token exchange failed (400)'));
    const { fetcher, state, cookie } = await startAppleSignIn(e);
    const res = await fetcher(`${BASE()}/oauth/apple/callback?code=bad&state=${encodeURIComponent(state)}`, { headers: { Cookie: cookie } });
    expect(res.status).toBe(502);
    expect(await res.text()).toContain('Apple token exchange failed (400)');
  });
});
