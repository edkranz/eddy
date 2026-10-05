import { jwtVerify, SignJWT } from 'jose';
import { randomToken, sha256Hex } from '../lib/crypto';
import { ApiError, unauthorized } from '../lib/errors';
import { isCompactJws } from '../lib/jws';
import { uuidv7 } from '../lib/ids';
import { nowIso } from '../lib/time';

export const ACCESS_TTL_S = 3600;
export const REFRESH_TTL_MS = 60 * 24 * 3600 * 1000;
export const ISSUER = 'https://api.eddy.au';
const AUDIENCE = 'eddy-api';

export interface SessionTokens {
  access_token: string;
  refresh_token: string;
  expires_in: number;
  user_id: string;
}

/** HS256 key from SESSION_SECRET; 500 when it is missing or shorter than 32 characters. */
export function secretKey(secret: string | undefined): Uint8Array {
  if (!secret || secret.length < 32) {
    throw new ApiError(500, 'internal', 'SESSION_SECRET is not configured (need at least 32 characters)');
  }
  return new TextEncoder().encode(secret);
}

async function signAccess(secret: string, userId: string, sessionId: string): Promise<string> {
  return new SignJWT({ sid: sessionId })
    .setProtectedHeader({ alg: 'HS256', typ: 'JWT' })
    .setIssuer(ISSUER)
    .setAudience(AUDIENCE)
    .setSubject(userId)
    .setIssuedAt()
    .setExpirationTime(`${ACCESS_TTL_S}s`)
    .sign(secretKey(secret));
}

/** Creates a session row and returns a fresh access + refresh token pair. */
export async function issueSession(db: D1Database, secret: string, userId: string): Promise<SessionTokens> {
  secretKey(secret);
  const sessionId = uuidv7();
  const refresh = randomToken();
  const now = Date.now();
  await db
    .prepare(`INSERT INTO sessions (id, user_id, refresh_hash, created_at, expires_at) VALUES (?, ?, ?, ?, ?)`)
    .bind(sessionId, userId, await sha256Hex(refresh), new Date(now).toISOString(), new Date(now + REFRESH_TTL_MS).toISOString())
    .run();
  return {
    access_token: await signAccess(secret, userId, sessionId),
    refresh_token: refresh,
    expires_in: ACCESS_TTL_S,
    user_id: userId,
  };
}

/**
 * Exchanges a refresh token for a new pair. The refresh token rotates: the old one stops working.
 * Throws 401 for unknown, revoked, expired or already-rotated tokens.
 */
export async function refreshSession(db: D1Database, secret: string, refreshToken: string): Promise<SessionTokens> {
  secretKey(secret);
  const oldHash = await sha256Hex(refreshToken);
  const row = await db
    .prepare(`SELECT id, user_id, expires_at, revoked_at FROM sessions WHERE refresh_hash = ?`)
    .bind(oldHash)
    .first<{ id: string; user_id: string; expires_at: string; revoked_at: string | null }>();
  if (!row || row.revoked_at !== null || row.expires_at <= nowIso()) throw unauthorized('Invalid refresh token');
  const next = randomToken();
  const result = await db
    .prepare(`UPDATE sessions SET refresh_hash = ?, expires_at = ? WHERE id = ? AND refresh_hash = ?`)
    .bind(await sha256Hex(next), new Date(Date.now() + REFRESH_TTL_MS).toISOString(), row.id, oldHash)
    .run();
  if (result.meta.changes !== 1) throw unauthorized('Invalid refresh token');
  return {
    access_token: await signAccess(secret, row.user_id, row.id),
    refresh_token: next,
    expires_in: ACCESS_TTL_S,
    user_id: row.user_id,
  };
}

/** Verifies an access JWT. Throws 401 on any failure. */
export async function verifyAccessToken(token: string, secret: string): Promise<{ userId: string; sessionId: string }> {
  const key = secretKey(secret);
  if (!isCompactJws(token, 'HS256')) throw unauthorized('Invalid or expired access token');
  try {
    const { payload } = await jwtVerify(token, key, { issuer: ISSUER, audience: AUDIENCE, algorithms: ['HS256'] });
    if (typeof payload.sub !== 'string' || typeof payload.sid !== 'string') throw new Error('missing claims');
    return { userId: payload.sub, sessionId: payload.sid };
  } catch {
    throw unauthorized('Invalid or expired access token');
  }
}
