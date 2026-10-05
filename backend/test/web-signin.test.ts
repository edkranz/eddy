import { createExecutionContext, env } from 'cloudflare:test';
import { afterEach, describe, expect, it, vi } from 'vitest';
import worker from '../src/index';
import { appleWeb } from '../src/oauth/apple-web';
import { verifyWebSession } from '../src/web/session';
import { createTestUser } from './helpers';
import { BASE } from './m4-fixtures';
import { cookieHeader } from './oauth-harness';
import { cspNonce, webGet, webPost, webSessionFor } from './web-harness';

afterEach(() => vi.restoreAllMocks());

/** The Worker with Apple web credentials set (the test env has none, like production before setup). */
function appleFetcher() {
  const e = { ...env, DEV_AUTH: '0', APPLE_TEAM_ID: 'TEAM123456', APPLE_KEY_ID: 'KEY1234567', APPLE_PRIVATE_KEY: 'unused: exchangeCode is mocked' };
  return (path: string, init: RequestInit = {}) =>
    worker.fetch(new Request(`${BASE()}${path}`, { redirect: 'manual', ...init }) as Parameters<typeof worker.fetch>[0], e, createExecutionContext());
}

async function startWebLogin(fetcher: ReturnType<typeof appleFetcher>) {
  const res = await fetcher('/web/login');
  expect(res.status).toBe(302);
  const apple = new URL(res.headers.get('Location')!);
  return { res, apple, state: apple.searchParams.get('state')!, cookie: cookieHeader(res) };
}

describe('GET / signed out', () => {
  it('shows only a Sign in with Apple button, with strict security headers', async () => {
    const res = await webGet('/');
    expect(res.status).toBe(200);
    expect(res.headers.get('Content-Type')).toContain('text/html');
    const html = await res.text();
    expect(html).toContain('href="/web/login"');
    expect(html).toContain('Sign in with Apple');
    expect(html).toContain('color-scheme: light dark');
    expect(html).not.toContain('<table');
    expect(html).not.toMatch(/<script[^>]+src=/);
    expect(html).not.toMatch(/<link[^>]+stylesheet/);
    const csp = res.headers.get('Content-Security-Policy')!;
    expect(csp).toContain("default-src 'self'");
    expect(csp).toContain("frame-ancestors 'none'");
    expect(csp).toContain("form-action 'self'");
    expect(html).toContain(`<style nonce="${cspNonce(res)}">`);
    expect(res.headers.get('X-Frame-Options')).toBe('DENY');
    expect(res.headers.get('X-Content-Type-Options')).toBe('nosniff');
    expect(res.headers.get('Cache-Control')).toBe('no-store');
  });

  it('treats a tampered or foreign cookie as signed out', async () => {
    const { userId } = await createTestUser();
    const { cookie } = await webSessionFor(userId);
    const [name, token] = cookie.split('=') as [string, string];
    const [h, p, s] = token.split('.');
    const tampered = `${name}=${h}.${p}.${s!.slice(0, -3)}abc`;
    const html = await (await webGet('/', tampered)).text();
    expect(html).toContain('href="/web/login"');
    expect(html).not.toContain('name="csrf"');
    const { accessToken } = await createTestUser();
    expect(await (await webGet('/', `eddy_web=${accessToken}`)).text()).toContain('href="/web/login"');
  });

  it('treats a session for a deleted user as signed out', async () => {
    const { cookie } = await webSessionFor('no-such-user');
    expect(await (await webGet('/', cookie)).text()).toContain('href="/web/login"');
  });
});

describe('GET /web/login', () => {
  it('says Sign in with Apple is not configured when the Apple secrets are missing', async () => {
    const res = await webGet('/web/login');
    expect(res.status).toBe(503);
    expect(await res.text()).toContain('Sign in with Apple is not configured yet');
  });

  it('redirects to Apple with a web state bound to a __Host- cookie', async () => {
    const { res, apple, state } = await startWebLogin(appleFetcher());
    expect(`${apple.origin}${apple.pathname}`).toBe('https://appleid.apple.com/auth/authorize');
    expect(apple.searchParams.get('client_id')).toBe('au.eddy.web');
    expect(apple.searchParams.get('redirect_uri')).toBe(`${BASE()}/oauth/apple/callback`);
    expect(state).toMatch(/^web\.[A-Za-z0-9_-]{43}$/);
    const set = res.headers.getSetCookie().join('\n');
    expect(set).toContain(`__Host-eddy_web_state=${state}; Path=/; Max-Age=600; HttpOnly; Secure; SameSite=Lax`);
  });
});

describe('GET /oauth/apple/callback with a web state', () => {
  it('signs a linked Apple ID in with a 30-day eddy_web cookie', async () => {
    const appleSub = `web-linked-${crypto.randomUUID()}`;
    const { userId } = await createTestUser(env, appleSub);
    const exchange = vi.spyOn(appleWeb, 'exchangeCode').mockResolvedValue('fake.id.token');
    const verify = vi.spyOn(appleWeb, 'verifyIdToken').mockResolvedValue({ sub: appleSub });
    const fetcher = appleFetcher();
    const { state, cookie } = await startWebLogin(fetcher);

    const res = await fetcher(`/oauth/apple/callback?code=apple-code&state=${encodeURIComponent(state)}`, { headers: { Cookie: cookie } });
    expect(res.status).toBe(302);
    expect(res.headers.get('Location')).toBe('/');
    expect(exchange).toHaveBeenCalledWith(expect.anything(), 'apple-code');
    expect(verify).toHaveBeenCalledWith('fake.id.token', 'au.eddy.web');
    const set = res.headers.getSetCookie();
    const session = set.find((l) => l.startsWith('eddy_web='))!;
    expect(session).toMatch(/; Path=\/; Max-Age=2592000; HttpOnly; Secure; SameSite=Lax$/);
    expect(set.some((l) => l.startsWith('__Host-eddy_web_state=;') && l.includes('Max-Age=0'))).toBe(true);
    const token = session.split(';')[0]!.slice('eddy_web='.length);
    expect((await verifyWebSession(token, env.SESSION_SECRET))?.userId).toBe(userId);

    const page = await (await webGet('/', `eddy_web=${token}`)).text();
    expect(page).toContain('name="csrf"');
    expect(page).toContain('action="/web/logout"');
  });

  it('refuses an Apple ID with no Eddy account and creates no user', async () => {
    const appleSub = `web-unlinked-${crypto.randomUUID()}`;
    vi.spyOn(appleWeb, 'exchangeCode').mockResolvedValue('fake.id.token');
    vi.spyOn(appleWeb, 'verifyIdToken').mockResolvedValue({ sub: appleSub, email: 'x@example.com' });
    const fetcher = appleFetcher();
    const { state, cookie } = await startWebLogin(fetcher);

    const res = await fetcher(`/oauth/apple/callback?code=c&state=${encodeURIComponent(state)}`, { headers: { Cookie: cookie } });
    expect(res.status).toBe(403);
    expect(await res.text()).toContain('No Eddy account for this Apple ID — sign in on the iPhone first');
    expect(res.headers.getSetCookie().some((l) => l.startsWith('eddy_web='))).toBe(false);
    expect(await env.DB.prepare('SELECT id FROM users WHERE apple_sub = ?').bind(appleSub).first()).toBeNull();
  });

  it('refuses a web state without its binding cookie', async () => {
    const exchange = vi.spyOn(appleWeb, 'exchangeCode').mockResolvedValue('fake.id.token');
    const fetcher = appleFetcher();
    const { state } = await startWebLogin(fetcher);
    const other = await startWebLogin(fetcher);
    for (const headers of [{}, { Cookie: other.cookie }] as Record<string, string>[]) {
      const res = await fetcher(`/oauth/apple/callback?code=c&state=${encodeURIComponent(state)}`, { headers });
      expect(res.status).toBe(400);
      expect(res.headers.getSetCookie().some((l) => l.startsWith('eddy_web='))).toBe(false);
    }
    expect(exchange).not.toHaveBeenCalled();
  });

  it('goes back to the page when the user cancels at Apple', async () => {
    const fetcher = appleFetcher();
    const { state, cookie } = await startWebLogin(fetcher);
    const res = await fetcher(`/oauth/apple/callback?error=user_cancelled_authorize&state=${encodeURIComponent(state)}`, { headers: { Cookie: cookie } });
    expect(res.status).toBe(303);
    expect(res.headers.get('Location')).toBe('/');
  });

  it('says not configured when the Apple secrets are missing', async () => {
    const fetcher = appleFetcher();
    const { state, cookie } = await startWebLogin(fetcher);
    const res = await webGet(`/oauth/apple/callback?code=c&state=${encodeURIComponent(state)}`, cookie);
    expect(res.status).toBe(503);
    expect(await res.text()).toContain('Sign in with Apple is not configured yet');
  });
});

describe('POST /web/logout', () => {
  it('clears the cookie with a valid CSRF token', async () => {
    const { userId } = await createTestUser();
    const { cookie, csrf } = await webSessionFor(userId);
    const res = await webPost('/web/logout', { csrf }, cookie);
    expect(res.status).toBe(303);
    expect(res.headers.get('Location')).toBe('/');
    expect(res.headers.getSetCookie()).toContain('eddy_web=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Lax');
  });

  it('refuses a missing or foreign CSRF token', async () => {
    const { userId } = await createTestUser();
    const { cookie } = await webSessionFor(userId);
    const other = await webSessionFor(userId);
    for (const fields of [{}, { csrf: other.csrf }] as Record<string, string>[]) {
      const res = await webPost('/web/logout', fields, cookie);
      expect(res.status).toBe(403);
      expect(res.headers.getSetCookie()).toEqual([]);
    }
  });
});
