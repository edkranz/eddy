import { jwtVerify, SignJWT } from 'jose';
import { ISSUER, secretKey } from '../auth/session';
import { randomToken } from '../lib/crypto';
import { isCompactJws } from '../lib/jws';

/**
 * The web key manager's session (`GET /`): a signed HS256 JWT in the `eddy_web` cookie. It uses SESSION_SECRET with
 * its own audience, so an iOS access token is not a web session and a web session is not a bearer token.
 */
export const WEB_SESSION_COOKIE = 'eddy_web';
export const WEB_SESSION_TTL_S = 30 * 24 * 3600;
const WEB_AUDIENCE = 'eddy-web';

export interface WebSession {
  userId: string;
  /** Random per sign-in; the CSRF token is derived from it. */
  sid: string;
}

export async function signWebSession(secret: string, userId: string, now = Date.now()): Promise<string> {
  const iat = Math.floor(now / 1000);
  return new SignJWT({ sid: randomToken(16) })
    .setProtectedHeader({ alg: 'HS256', typ: 'JWT' })
    .setIssuer(ISSUER)
    .setAudience(WEB_AUDIENCE)
    .setSubject(userId)
    .setIssuedAt(iat)
    .setExpirationTime(iat + WEB_SESSION_TTL_S)
    .sign(secretKey(secret));
}

/** The session in a cookie value, or null when it is missing, malformed, tampered with or expired. */
export async function verifyWebSession(token: string | null | undefined, secret: string): Promise<WebSession | null> {
  if (!token || !isCompactJws(token, 'HS256')) return null;
  try {
    const { payload } = await jwtVerify(token, secretKey(secret), { issuer: ISSUER, audience: WEB_AUDIENCE, algorithms: ['HS256'] });
    if (typeof payload.sub !== 'string' || typeof payload.sid !== 'string') return null;
    return { userId: payload.sub, sid: payload.sid };
  } catch {
    return null;
  }
}

export function webSessionCookie(token: string): string {
  return `${WEB_SESSION_COOKIE}=${token}; Path=/; Max-Age=${WEB_SESSION_TTL_S}; HttpOnly; Secure; SameSite=Lax`;
}

export function clearWebSessionCookie(): string {
  return `${WEB_SESSION_COOKIE}=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Lax`;
}

export function readCookie(header: string | null | undefined, name: string): string | null {
  if (!header) return null;
  for (const part of header.split(';')) {
    const eq = part.indexOf('=');
    if (eq > 0 && part.slice(0, eq).trim() === name) return part.slice(eq + 1).trim();
  }
  return null;
}

const toB64url = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

/** HMAC-SHA256(SESSION_SECRET, session id): the same token for every form of one session, useless for any other. */
export async function csrfTokenFor(secret: string, sid: string): Promise<string> {
  const key = await crypto.subtle.importKey('raw', secretKey(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const mac = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(`eddy-web-csrf:${sid}`));
  return toB64url(new Uint8Array(mac));
}

/** Constant-time comparison of a submitted CSRF token with the session's. */
export async function csrfMatches(secret: string, sid: string, submitted: string | null | undefined): Promise<boolean> {
  if (!submitted) return false;
  const expected = await csrfTokenFor(secret, sid);
  if (submitted.length !== expected.length) return false;
  let diff = 0;
  for (let i = 0; i < expected.length; i++) diff |= expected.charCodeAt(i) ^ submitted.charCodeAt(i);
  return diff === 0;
}
