import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { verifyAccessToken } from '../src/auth/session';
import { createTestUser } from './helpers';
import {
  clearWebSessionCookie, csrfMatches, csrfTokenFor, readCookie, signWebSession, verifyWebSession, WEB_SESSION_COOKIE,
  WEB_SESSION_TTL_S, webSessionCookie,
} from '../src/web/session';

const SECRET = env.SESSION_SECRET;

describe('web session cookie', () => {
  it('round-trips the user id and a random session id', async () => {
    const a = await signWebSession(SECRET, 'user-1');
    const b = await signWebSession(SECRET, 'user-1');
    const sa = await verifyWebSession(a, SECRET);
    const sb = await verifyWebSession(b, SECRET);
    expect(sa?.userId).toBe('user-1');
    expect(sa?.sid).toMatch(/^[A-Za-z0-9_-]{20,}$/);
    expect(sa?.sid).not.toBe(sb?.sid);
  });

  it('rejects a tampered, foreign-key, expired or garbage cookie', async () => {
    const token = await signWebSession(SECRET, 'user-1');
    const [h, p, s] = token.split('.') as [string, string, string];
    const forged = btoa(JSON.stringify({ ...JSON.parse(atob(p.replace(/-/g, '+').replace(/_/g, '/'))), sub: 'user-2' }))
      .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    expect(await verifyWebSession(`${h}.${forged}.${s}`, SECRET)).toBeNull();
    expect(await verifyWebSession(`${h}.${p}.${s.slice(0, -2)}AA`, SECRET)).toBeNull();
    expect(await verifyWebSession(token, 'another-secret-that-is-at-least-32-bytes')).toBeNull();
    const old = await signWebSession(SECRET, 'user-1', Date.now() - (WEB_SESSION_TTL_S + 60) * 1000);
    expect(await verifyWebSession(old, SECRET)).toBeNull();
    expect(await verifyWebSession('not-a-jwt', SECRET)).toBeNull();
    expect(await verifyWebSession('', SECRET)).toBeNull();
  });

  it('does not accept an iOS access token as a web session', async () => {
    const { accessToken } = await createTestUser();
    expect(await verifyWebSession(accessToken, SECRET)).toBeNull();
    await expect(verifyAccessToken(await signWebSession(SECRET, 'user-1'), SECRET)).rejects.toMatchObject({ status: 401 });
  });

  it('sets and clears a HttpOnly, Secure, SameSite=Lax cookie that lasts 30 days', async () => {
    const set = webSessionCookie('tok');
    expect(set).toBe(`${WEB_SESSION_COOKIE}=tok; Path=/; Max-Age=2592000; HttpOnly; Secure; SameSite=Lax`);
    expect(clearWebSessionCookie()).toBe(`${WEB_SESSION_COOKIE}=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Lax`);
  });

  it('reads one cookie from a Cookie header', () => {
    expect(readCookie('a=1; eddy_web=xyz; b=2', 'eddy_web')).toBe('xyz');
    expect(readCookie('xeddy_web=no', 'eddy_web')).toBeNull();
    expect(readCookie(null, 'eddy_web')).toBeNull();
  });
});

describe('CSRF token', () => {
  it('is tied to the session id', async () => {
    const t1 = await csrfTokenFor(SECRET, 'sid-1');
    expect(t1).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(await csrfTokenFor(SECRET, 'sid-1')).toBe(t1);
    expect(await csrfMatches(SECRET, 'sid-1', t1)).toBe(true);
    expect(await csrfMatches(SECRET, 'sid-2', t1)).toBe(false);
    expect(await csrfMatches(SECRET, 'sid-1', '')).toBe(false);
    expect(await csrfMatches(SECRET, 'sid-1', null)).toBe(false);
    expect(await csrfMatches(SECRET, 'sid-1', `${t1.slice(0, -1)}x`)).toBe(false);
  });
});
