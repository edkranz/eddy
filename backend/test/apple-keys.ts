import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT, type JWK } from 'jose';
import { setAppleKeySetForTesting } from '../src/auth/apple';

let privateKey: CryptoKey | null = null;
let otherPrivateKey: CryptoKey | null = null;

/** Replaces Apple's JWKS with a locally generated RS256 key (kid "test-kid"). Call in beforeAll. */
export async function installTestAppleKeys(): Promise<void> {
  const pair = await generateKeyPair('RS256');
  privateKey = pair.privateKey;
  otherPrivateKey = (await generateKeyPair('RS256')).privateKey;
  const jwk: JWK = { ...(await exportJWK(pair.publicKey)), kid: 'test-kid', alg: 'RS256', use: 'sig' };
  setAppleKeySetForTesting(createLocalJWKSet({ keys: [jwk] }));
}

/** Restores the real Apple JWKS. Call in afterAll. */
export function removeTestAppleKeys(): void {
  setAppleKeySetForTesting(null);
}

export interface AppleTokenOptions {
  /** Sign with a key that is not in the JWKS. */
  foreignKey?: boolean;
  aud?: string;
  iss?: string;
  /** Expiry, epoch seconds. */
  exp?: number;
  sub?: string;
}

/** A Sign in with Apple identity token signed by the test key. */
export async function appleToken(claims: Record<string, unknown> = {}, opts: AppleTokenOptions = {}): Promise<string> {
  const key = opts.foreignKey ? otherPrivateKey : privateKey;
  if (!key) throw new Error('call installTestAppleKeys() first');
  const now = Math.floor(Date.now() / 1000);
  return new SignJWT({ email: 'ed@example.com', ...claims })
    .setProtectedHeader({ alg: 'RS256', kid: 'test-kid' })
    .setIssuer(opts.iss ?? 'https://appleid.apple.com')
    .setAudience(opts.aud ?? 'au.eddy.app')
    .setSubject(opts.sub ?? '001234.abcdef.1234')
    .setIssuedAt(now - 10)
    .setExpirationTime(opts.exp ?? now + 600)
    .sign(key);
}
