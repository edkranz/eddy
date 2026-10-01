import type { Env } from '../env';

export const APPLE_AUTHORIZE_URL = 'https://appleid.apple.com/auth/authorize';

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
