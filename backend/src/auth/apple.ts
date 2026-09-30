import { createRemoteJWKSet, errors, jwtVerify, type JWTVerifyGetKey } from 'jose';
import { ApiError, unauthorized } from '../lib/errors';
import { isCompactJws } from '../lib/jws';

export const APPLE_ISSUER = 'https://appleid.apple.com';
const APPLE_JWKS_URL = new URL('https://appleid.apple.com/auth/keys');

let keySet: JWTVerifyGetKey | null = null;

/** Tests inject a local JWKS here. Pass null to go back to Apple's published keys. */
export function setAppleKeySetForTesting(ks: JWTVerifyGetKey | null): void {
  keySet = ks;
}

function appleKeySet(): JWTVerifyGetKey {
  keySet ??= createRemoteJWKSet(APPLE_JWKS_URL);
  return keySet;
}

/**
 * Verifies a Sign in with Apple identity token: RS256 signature against Apple's JWKS,
 * issuer https://appleid.apple.com, audience = our bundle ID (or Services ID for web), not expired.
 */
export async function verifyAppleIdentityToken(
  token: string,
  audience: string | string[],
): Promise<{ sub: string; email?: string }> {
  if (!isCompactJws(token, 'RS256')) throw unauthorized('Invalid Apple identity token');
  try {
    const { payload } = await jwtVerify(token, appleKeySet(), {
      issuer: APPLE_ISSUER,
      audience,
      algorithms: ['RS256'],
    });
    if (typeof payload.sub !== 'string' || payload.sub.length === 0) throw unauthorized('Apple token has no subject');
    const email = typeof payload.email === 'string' ? payload.email : undefined;
    return email ? { sub: payload.sub, email } : { sub: payload.sub };
  } catch (err) {
    if (err instanceof ApiError) throw err;
    if (err instanceof errors.JWKSTimeout) throw new ApiError(502, 'upstream_error', 'Apple key service timed out');
    if (err instanceof errors.JOSEError) throw unauthorized('Invalid Apple identity token');
    throw new ApiError(502, 'upstream_error', 'Could not reach Apple key service');
  }
}
