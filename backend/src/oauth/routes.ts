import { AuthorizationError, authorizationErrorRedirect, CimdFetchError, type AuthRequest } from '@cloudflare/workers-oauth-provider';
import { Hono } from 'hono';
import type { AppEnv, Env } from '../env';
import type { EddyAuthProps } from '../mcp/context';
import { ApiError } from '../lib/errors';
import { isWebSignInState, webAppleCallback } from '../web/routes';
import { APPLE_CALLBACK_PATH, appleWeb, appleWebConfigured, buildAppleAuthorizeUrl } from './apple-web';
import { APPLE_NOT_CONFIGURED, consentPage, htmlResponse, messagePage } from './pages';
import { findOrCreateUserByAppleSub } from './users';

export { APPLE_CALLBACK_PATH };

export const oauthRoutes = new Hono<AppEnv>();

export function redirectWith(headers: Headers, location: string): Response {
  headers.set('Location', location);
  return new Response(null, { status: 302, headers });
}

/** Redirects to the client only when the library says it is safe; otherwise renders the error locally. */
export function renderOAuthError(error: unknown): Response {
  if (error instanceof AuthorizationError && error.redirectTo) return Response.redirect(error.redirectTo, 302);
  if (error instanceof AuthorizationError) return htmlResponse(messagePage('Cannot connect to Eddy', error.description), 400);
  if (error instanceof CimdFetchError) return htmlResponse(messagePage('Cannot connect to Eddy', 'This app could not be verified. Try again later.'), 400);
  throw error;
}

export async function completeFor(env: Env, request: AuthRequest, userId: string, signedInWith: 'dev' | 'apple', headers: Headers): Promise<Response> {
  const props: EddyAuthProps = { userId, via: 'oauth' };
  const { redirectTo } = await env.OAUTH_PROVIDER.completeAuthorization({
    request, userId, metadata: { signed_in_with: signedInWith }, scope: request.scope, props,
  });
  return redirectWith(headers, redirectTo);
}

oauthRoutes.get('/authorize', async (c) => {
  try {
    const oauth = c.env.OAUTH_PROVIDER;
    const authRequest = await oauth.parseAuthRequest(c.req.raw);
    const details = await oauth.describeConsent(authRequest);
    const consent = await oauth.beginConsent(authRequest);
    return htmlResponse(consentPage(details, consent.handle, c.env.DEV_AUTH === '1', appleWebConfigured(c.env)), 200, consent.headers);
  } catch (e) {
    return renderOAuthError(e);
  }
});

oauthRoutes.post('/authorize', async (c) => {
  try {
    const oauth = c.env.OAUTH_PROVIDER;
    const form = await c.req.raw.clone().formData();
    const handle = String(form.get('handle') ?? '');

    if (form.get('decision') !== 'approve') {
      const denied = await oauth.denyConsent(c.req.raw, handle);
      return new Response(null, { status: 302, headers: denied.headers });
    }

    const devSub = String(form.get('dev_sub') ?? '').trim();
    if (c.env.DEV_AUTH === '1' && devSub) {
      const approved = await oauth.approveConsent(c.req.raw, handle);
      const userId = await findOrCreateUserByAppleSub(c.env.DB, devSub, null);
      return await completeFor(c.env, approved.request, userId, 'dev', approved.headers);
    }

    if (!appleWebConfigured(c.env)) {
      return htmlResponse(
        messagePage(APPLE_NOT_CONFIGURED, 'This Eddy server has no Sign in with Apple web credentials yet (APPLE_TEAM_ID, APPLE_KEY_ID, APPLE_PRIVATE_KEY). Try again after the owner sets them, or connect your agent with an API key from the Eddy app (see /docs/mcp).'),
        503,
      );
    }
    const approved = await oauth.approveConsent(c.req.raw, handle);
    const { state, headers } = await oauth.beginUpstream(approved.request, { headers: approved.headers });
    return redirectWith(headers, buildAppleAuthorizeUrl({
      clientId: c.env.APPLE_SERVICES_ID, redirectUri: `${c.env.PUBLIC_BASE_URL}${APPLE_CALLBACK_PATH}`, state,
    }));
  } catch (e) {
    return renderOAuthError(e);
  }
});

oauthRoutes.get('/apple/callback', async (c) => {
  // The web key manager's sign-in shares this return URL; its states never look like the provider's.
  if (isWebSignInState(new URL(c.req.url).searchParams.get('state'))) return webAppleCallback(c);
  let resumed: Awaited<ReturnType<typeof c.env.OAUTH_PROVIDER.finishUpstream>>;
  try {
    resumed = await c.env.OAUTH_PROVIDER.finishUpstream(c.req.raw);
  } catch (e) {
    return renderOAuthError(e);
  }
  const { request, headers } = resumed;
  const url = new URL(c.req.url);
  const code = url.searchParams.get('code');
  if (url.searchParams.get('error') || !code) {
    return redirectWith(headers, authorizationErrorRedirect(request, 'access_denied', 'Sign in with Apple was cancelled'));
  }
  if (!appleWebConfigured(c.env)) {
    return htmlResponse(messagePage(APPLE_NOT_CONFIGURED, 'Close this window and connect your agent with an API key from the Eddy app instead (see /docs/mcp).'), 503, headers);
  }
  try {
    const idToken = await appleWeb.exchangeCode(c.env, code);
    const { sub, email } = await appleWeb.verifyIdToken(idToken, c.env.APPLE_SERVICES_ID);
    const userId = await findOrCreateUserByAppleSub(c.env.DB, sub, email ?? null);
    return await completeFor(c.env, request, userId, 'apple', headers);
  } catch (e) {
    if (e instanceof ApiError) {
      return htmlResponse(messagePage('Sign in with Apple failed', `${e.message}. Close this window and try connecting again.`), e.status >= 500 ? 502 : 401, headers);
    }
    throw e;
  }
});
