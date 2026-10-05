import { importPKCS8, SignJWT } from 'jose';
import { verifyAppleIdentityToken } from '../auth/apple';
import type { Env } from '../env';
import { ApiError } from '../lib/errors';

export const APPLE_AUTHORIZE_URL = 'https://appleid.apple.com/auth/authorize';
/** The Services ID's one return URL, shared by the claude.ai connector flow and the web key manager sign-in. */
export const APPLE_CALLBACK_PATH = '/oauth/apple/callback';

/**
 * Sign in with Apple (web) authorize URL. It uses response_mode=query with no scopes: Apple requires form_post only
 * when name or email is requested, and a cross-site form_post would drop the SameSite=Lax cookie that binds `state`.
 */
export function buildAppleAuthorizeUrl(o: { clientId: string; redirectUri: string; state: string }): string {
  const url = new URL(APPLE_AUTHORIZE_URL);
  url.searchParams.set('client_id', o.clientId);
  url.searchParams.set('redirect_uri', o.redirectUri);
  url.searchParams.set('response_type', 'code');
  url.searchParams.set('response_mode', 'query');
  url.searchParams.set('state', o.state);
  return url.toString();
}

export function appleWebConfigured(env: Env): boolean {
  return Boolean(env.APPLE_SERVICES_ID && env.APPLE_TEAM_ID && env.APPLE_KEY_ID && env.APPLE_PRIVATE_KEY);
}

export const APPLE_TOKEN_URL = 'https://appleid.apple.com/auth/token';
const CLIENT_SECRET_TTL_S = 300;

/** Apple's client_secret: an ES256 JWT signed with the Sign in with Apple key (.p8, PKCS#8 PEM). */
export async function createAppleClientSecret(o: { teamId: string; keyId: string; clientId: string; privateKeyPem: string; now: number }): Promise<string> {
  // A Worker secret often holds the PEM with escaped newlines.
  const key = await importPKCS8(o.privateKeyPem.replace(/\\n/g, '\n').trim(), 'ES256');
  const iat = Math.floor(o.now / 1000);
  return new SignJWT({ iss: o.teamId, iat, exp: iat + CLIENT_SECRET_TTL_S, aud: 'https://appleid.apple.com', sub: o.clientId })
    .setProtectedHeader({ alg: 'ES256', kid: o.keyId, typ: 'JWT' })
    .sign(key);
}

export async function exchangeAppleCode(o: {
  code: string; clientId: string; clientSecret: string; redirectUri: string; fetchFn?: typeof fetch;
}): Promise<string> {
  const res = await (o.fetchFn ?? fetch)(APPLE_TOKEN_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
    body: new URLSearchParams({
      client_id: o.clientId, client_secret: o.clientSecret, code: o.code, grant_type: 'authorization_code', redirect_uri: o.redirectUri,
    }).toString(),
  });
  if (!res.ok) throw new ApiError(502, 'upstream_error', `Apple token exchange failed (${res.status})`);
  const body = (await res.json()) as { id_token?: string };
  if (!body.id_token) throw new ApiError(502, 'upstream_error', 'Apple token response had no id_token');
  return body.id_token;
}

/** The two network steps of the callback, kept on an object so tests can replace them. */
export const appleWeb = {
  async exchangeCode(env: Env, code: string): Promise<string> {
    const clientSecret = await createAppleClientSecret({
      teamId: env.APPLE_TEAM_ID ?? '', keyId: env.APPLE_KEY_ID ?? '', clientId: env.APPLE_SERVICES_ID,
      privateKeyPem: env.APPLE_PRIVATE_KEY ?? '', now: Date.now(),
    });
    return exchangeAppleCode({ code, clientId: env.APPLE_SERVICES_ID, clientSecret, redirectUri: `${env.PUBLIC_BASE_URL}${APPLE_CALLBACK_PATH}` });
  },
  verifyIdToken(idToken: string, audience: string): Promise<{ sub: string; email?: string }> {
    return verifyAppleIdentityToken(idToken, audience);
  },
};
