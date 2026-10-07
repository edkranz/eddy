import { Hono, type Context } from 'hono';
import { createApiKey, listApiKeys, revokeApiKey, type CreatedApiKey } from '../apikeys/service';
import type { AppEnv } from '../env';
import { randomToken, timingSafeEqualStr } from '../lib/crypto';
import { ApiError } from '../lib/errors';
import { APPLE_CALLBACK_PATH, appleWeb, appleWebConfigured, buildAppleAuthorizeUrl } from '../oauth/apple-web';
import { APPLE_NOT_CONFIGURED } from '../oauth/pages';
import { mcpResource } from '../oauth/provider';
import { findUserIdByAppleSub } from '../oauth/users';
import { mcpDocsPage } from './mcp-docs';
import { keysPage, signedOutPage, webHtml, webMessagePage } from './pages';
import {
  clearWebSessionCookie, csrfMatches, csrfTokenFor, readCookie, signWebSession, verifyWebSession, WEB_SESSION_COOKIE,
  webSessionCookie, type WebSession,
} from './session';

/**
 * The web key manager at `GET /` (v1.1 spec §4). Sign-in reuses M4's Sign in with Apple web flow with its own state:
 * `/web/login` → Apple → `/oauth/apple/callback` (shared with the claude.ai connector) → `eddy_web` cookie.
 * Only existing users can sign in. Every POST needs the session's CSRF token.
 */
export const webRoutes = new Hono<AppEnv>();

/** Prefix of a web sign-in `state`. The OAuth provider's states are bare base64url, so they never contain a dot. */
const WEB_STATE_PREFIX = 'web.';
const WEB_STATE_COOKIE = '__Host-eddy_web_state';
const WEB_STATE_TTL_S = 600;

export const NO_ACCOUNT_MESSAGE = 'No Eddy account for this Apple ID — sign in on the iPhone first';

export function isWebSignInState(state: string | null): boolean {
  return state !== null && state.startsWith(WEB_STATE_PREFIX);
}

type WebContext = Context<AppEnv>;

/** The signed-in user, or null for a missing, invalid or expired cookie or a user that no longer exists. */
async function currentSession(c: WebContext): Promise<WebSession | null> {
  const session = await verifyWebSession(readCookie(c.req.header('Cookie'), WEB_SESSION_COOKIE), c.env.SESSION_SECRET);
  if (!session) return null;
  const user = await c.env.DB.prepare('SELECT id FROM users WHERE id = ?').bind(session.userId).first<{ id: string }>();
  return user ? session : null;
}

function redirect(location: string, status: 302 | 303, headers = new Headers()): Response {
  headers.set('Location', location);
  headers.set('Cache-Control', 'no-store');
  return new Response(null, { status, headers });
}

const message = (title: string, text: string, status: number, headers?: Headers) =>
  webHtml((nonce) => webMessagePage(nonce, title, text), status, headers);

async function renderKeys(c: WebContext, session: WebSession, extra: { created?: CreatedApiKey; error?: string } = {}, status = 200) {
  const [keys, csrf] = await Promise.all([listApiKeys(c.env.DB, session.userId), csrfTokenFor(c.env.SESSION_SECRET, session.sid)]);
  return webHtml((nonce) => keysPage(nonce, { keys, csrf, mcpUrl: mcpResource(c.env.PUBLIC_BASE_URL), ...extra }), status);
}

/** A form POST from a signed-in browser with a valid CSRF token, or the error response to send instead. */
async function verifiedPost(c: WebContext): Promise<{ session: WebSession; form: Record<string, unknown> } | Response> {
  const session = await currentSession(c);
  if (!session) return message('Signed out', 'Your session has ended. Sign in again.', 401);
  const form = (await c.req.parseBody()) as Record<string, unknown>;
  const csrf = typeof form.csrf === 'string' ? form.csrf : null;
  if (!(await csrfMatches(c.env.SESSION_SECRET, session.sid, csrf))) {
    return message('Form expired', 'This form is out of date. Go back, reload the page and try again.', 403);
  }
  return { session, form };
}

webRoutes.get('/', async (c) => {
  const session = await currentSession(c);
  if (session) return renderKeys(c, session);
  const headers = new Headers();
  if (readCookie(c.req.header('Cookie'), WEB_SESSION_COOKIE) !== null) headers.append('Set-Cookie', clearWebSessionCookie());
  return webHtml((nonce) => signedOutPage(nonce), 200, headers);
});

/** The public, client-agnostic MCP setup page. No session: anyone may read it. */
webRoutes.get('/docs/mcp', (c) => {
  const res = webHtml((nonce) => mcpDocsPage(nonce, mcpResource(c.env.PUBLIC_BASE_URL)));
  res.headers.set('Cache-Control', 'public, max-age=300');
  return res;
});

webRoutes.get('/web/login', async (c) => {
  if (!appleWebConfigured(c.env)) {
    return message(APPLE_NOT_CONFIGURED, 'This Eddy server has no Sign in with Apple web credentials yet. Manage API keys in the Eddy app (Settings, Agent) instead.', 503);
  }
  if (await currentSession(c)) return redirect('/', 302);
  const state = WEB_STATE_PREFIX + randomToken();
  const headers = new Headers();
  headers.append('Set-Cookie', `${WEB_STATE_COOKIE}=${state}; Path=/; Max-Age=${WEB_STATE_TTL_S}; HttpOnly; Secure; SameSite=Lax`);
  return redirect(
    buildAppleAuthorizeUrl({ clientId: c.env.APPLE_SERVICES_ID, redirectUri: `${c.env.PUBLIC_BASE_URL}${APPLE_CALLBACK_PATH}`, state }),
    302,
    headers,
  );
});

/** `/oauth/apple/callback` for a state from `/web/login`. */
export async function webAppleCallback(c: WebContext): Promise<Response> {
  const url = new URL(c.req.url);
  const state = url.searchParams.get('state') ?? '';
  const bound = readCookie(c.req.header('Cookie'), WEB_STATE_COOKIE);
  const headers = new Headers();
  headers.append('Set-Cookie', `${WEB_STATE_COOKIE}=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Lax`);
  if (!bound || !timingSafeEqualStr(bound, state)) {
    return message('Cannot sign in', 'This sign-in was not started in this browser, or it took too long. Start again.', 400, headers);
  }
  const code = url.searchParams.get('code');
  if (url.searchParams.get('error') || !code) return redirect('/', 303, headers);
  if (!appleWebConfigured(c.env)) {
    return message(APPLE_NOT_CONFIGURED, 'Manage API keys in the Eddy app (Settings, Agent) instead.', 503, headers);
  }
  let sub: string;
  try {
    const idToken = await appleWeb.exchangeCode(c.env, code);
    sub = (await appleWeb.verifyIdToken(idToken, c.env.APPLE_SERVICES_ID)).sub;
  } catch (e) {
    if (e instanceof ApiError) {
      return message('Sign in with Apple failed', `${e.message}. Try again.`, e.status >= 500 ? 502 : 401, headers);
    }
    throw e;
  }
  const userId = await findUserIdByAppleSub(c.env.DB, sub);
  if (!userId) return message('No Eddy account', NO_ACCOUNT_MESSAGE, 403, headers);
  headers.append('Set-Cookie', webSessionCookie(await signWebSession(c.env.SESSION_SECRET, userId)));
  return redirect('/', 302, headers);
}

webRoutes.post('/web/logout', async (c) => {
  if (!(await currentSession(c))) {
    return redirect('/', 303, new Headers({ 'Set-Cookie': clearWebSessionCookie() }));
  }
  const post = await verifiedPost(c);
  if (post instanceof Response) return post;
  return redirect('/', 303, new Headers({ 'Set-Cookie': clearWebSessionCookie() }));
});

webRoutes.post('/web/keys', async (c) => {
  const post = await verifiedPost(c);
  if (post instanceof Response) return post;
  const name = typeof post.form.name === 'string' ? post.form.name : '';
  try {
    const created = await createApiKey(c.env.DB, post.session.userId, name);
    return await renderKeys(c, post.session, { created });
  } catch (e) {
    if (e instanceof ApiError && e.status === 400) return renderKeys(c, post.session, { error: e.message }, 400);
    throw e;
  }
});

webRoutes.post('/web/keys/:id/revoke', async (c) => {
  const post = await verifiedPost(c);
  if (post instanceof Response) return post;
  try {
    await revokeApiKey(c.env.DB, post.session.userId, c.req.param('id'));
  } catch (e) {
    if (e instanceof ApiError && e.status === 404) return message('Key not found', 'That API key does not exist or was already removed.', 404);
    throw e;
  }
  return redirect('/', 303);
});
