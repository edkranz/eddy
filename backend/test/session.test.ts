import { env } from 'cloudflare:test';
import { SignJWT } from 'jose';
import { describe, expect, it } from 'vitest';
import { issueSession, refreshSession, verifyAccessToken } from '../src/auth/session';
import { DEFAULT_BANDS, findOrCreateUser } from '../src/auth/users';
import { sha256Hex } from '../src/lib/crypto';
import { isUuid } from '../src/lib/ids';

const SECRET = env.SESSION_SECRET;

describe('findOrCreateUser', () => {
  it('creates a user with default settings once', async () => {
    const a = await findOrCreateUser(env.DB, 'apple-sub-1', 'a@example.com');
    const b = await findOrCreateUser(env.DB, 'apple-sub-1');
    expect(a.created).toBe(true);
    expect(b).toEqual({ id: a.id, created: false });
    expect(isUuid(a.id)).toBe(true);
    const s = await env.DB.prepare(`SELECT * FROM user_settings WHERE id = ?`).bind(a.id).first<Record<string, unknown>>();
    expect(s).toMatchObject({ user_id: a.id, units: 'metric', timezone: 'Australia/Sydney', server_seq: 1 });
    expect(JSON.parse(s!.bands as string)).toEqual(DEFAULT_BANDS);
    const u = await env.DB.prepare(`SELECT email FROM users WHERE id = ?`).bind(a.id).first<{ email: string }>();
    expect(u!.email).toBe('a@example.com');
  });
});

describe('sessions', () => {
  it('issues tokens that verify', async () => {
    const { id } = await findOrCreateUser(env.DB, 'apple-sub-2');
    const s = await issueSession(env.DB, SECRET, id);
    expect(s.expires_in).toBe(3600);
    expect(s.user_id).toBe(id);
    const v = await verifyAccessToken(s.access_token, SECRET);
    expect(v.userId).toBe(id);
    const row = await env.DB.prepare(`SELECT refresh_hash FROM sessions WHERE id = ?`).bind(v.sessionId).first<{ refresh_hash: string }>();
    expect(row!.refresh_hash).toBe(await sha256Hex(s.refresh_token));
  });

  it('rotates the refresh token and rejects the old one', async () => {
    const { id } = await findOrCreateUser(env.DB, 'apple-sub-3');
    const first = await issueSession(env.DB, SECRET, id);
    const second = await refreshSession(env.DB, SECRET, first.refresh_token);
    expect(second.refresh_token).not.toBe(first.refresh_token);
    expect((await verifyAccessToken(second.access_token, SECRET)).userId).toBe(id);
    await expect(refreshSession(env.DB, SECRET, first.refresh_token)).rejects.toMatchObject({ status: 401 });
    const third = await refreshSession(env.DB, SECRET, second.refresh_token);
    expect(third.user_id).toBe(id);
  });

  it('rejects revoked and expired sessions', async () => {
    const { id } = await findOrCreateUser(env.DB, 'apple-sub-4');
    const a = await issueSession(env.DB, SECRET, id);
    await env.DB.prepare(`UPDATE sessions SET revoked_at = '2026-01-01T00:00:00.000Z' WHERE user_id = ?`).bind(id).run();
    await expect(refreshSession(env.DB, SECRET, a.refresh_token)).rejects.toMatchObject({ status: 401 });
    const b = await issueSession(env.DB, SECRET, id);
    await env.DB.prepare(`UPDATE sessions SET expires_at = '2000-01-01T00:00:00.000Z' WHERE refresh_hash = ?`)
      .bind(await sha256Hex(b.refresh_token))
      .run();
    await expect(refreshSession(env.DB, SECRET, b.refresh_token)).rejects.toMatchObject({ status: 401 });
  });

  it('rejects tampered, foreign and expired access tokens', async () => {
    const { id } = await findOrCreateUser(env.DB, 'apple-sub-5');
    const s = await issueSession(env.DB, SECRET, id);
    await expect(verifyAccessToken(s.access_token + 'x', SECRET)).rejects.toMatchObject({ status: 401 });
    await expect(verifyAccessToken(s.access_token, 'another-secret-that-is-32-bytes-long!!')).rejects.toMatchObject({ status: 401 });
    const expired = await new SignJWT({ sid: 's' })
      .setProtectedHeader({ alg: 'HS256' })
      .setIssuer('https://api.eddy.au')
      .setAudience('eddy-api')
      .setSubject(id)
      .setIssuedAt(Math.floor(Date.now() / 1000) - 7200)
      .setExpirationTime(Math.floor(Date.now() / 1000) - 3600)
      .sign(new TextEncoder().encode(SECRET));
    await expect(verifyAccessToken(expired, SECRET)).rejects.toMatchObject({ status: 401, code: 'unauthorized' });
  });

  it('refuses to run with a short secret', async () => {
    await expect(issueSession(env.DB, 'short', 'u')).rejects.toMatchObject({ status: 500 });
  });
});
