import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { authenticateApiKey } from '../apikeys/service';
import { notFoundError, unauthorized } from '../lib/errors';
import { readJson } from '../lib/http';
import { verifyAppleIdentityToken } from './apple';
import { issueSession, refreshSession } from './session';
import { requireUser } from './middleware';
import { accountSummary, findOrCreateUser, linkAppleSub } from './users';

const AppleBody = z.object({ identity_token: z.string().min(1), email: z.email().optional() });
const LinkBody = z.object({ identity_token: z.string().min(1) });
const RefreshBody = z.object({ refresh_token: z.string().min(1) });
const KeyBody = z.object({ api_key: z.string().min(1).max(200) });
const DevBody = z.object({ apple_sub: z.string().min(1).max(200) });

export const authRoutes = new Hono<AppEnv>();

authRoutes.post('/apple', async (c) => {
  const body = await readJson(c, AppleBody);
  const apple = await verifyAppleIdentityToken(body.identity_token, c.env.APPLE_BUNDLE_ID);
  const user = await findOrCreateUser(c.env.DB, apple.sub, apple.email ?? body.email);
  return c.json(await issueSession(c.env.DB, c.env.SESSION_SECRET, user.id));
});

/** Links Sign in with Apple to the signed-in account (one created with an access key). */
authRoutes.post('/apple/link', requireUser, async (c) => {
  const body = await readJson(c, LinkBody);
  const apple = await verifyAppleIdentityToken(body.identity_token, c.env.APPLE_BUNDLE_ID);
  return c.json(await linkAppleSub(c.env.DB, c.get('userId'), apple.sub));
});

/**
 * Signs in with an `eddy_` API key (for builds that cannot use Sign in with Apple, e.g. a free Personal Team).
 * Every failure, malformed input included, is the same 401 so the response never says why a key was refused.
 */
authRoutes.post('/key', async (c) => {
  const invalid = () => unauthorized('Invalid access key');
  let raw: unknown;
  try {
    raw = await c.req.json();
  } catch {
    throw invalid();
  }
  const parsed = KeyBody.safeParse(raw);
  if (!parsed.success) throw invalid();
  const owner = await authenticateApiKey(c.env.DB, parsed.data.api_key);
  if (!owner) throw invalid();
  c.header('Cache-Control', 'no-store');
  return c.json(await issueSession(c.env.DB, c.env.SESSION_SECRET, owner.userId));
});

authRoutes.post('/refresh', async (c) => {
  const body = await readJson(c, RefreshBody);
  return c.json(await refreshSession(c.env.DB, c.env.SESSION_SECRET, body.refresh_token));
});

authRoutes.post('/dev', async (c) => {
  if (c.env.DEV_AUTH !== '1') throw notFoundError(`No route for POST ${c.req.path}`);
  const body = await readJson(c, DevBody);
  const user = await findOrCreateUser(c.env.DB, body.apple_sub);
  return c.json(await issueSession(c.env.DB, c.env.SESSION_SECRET, user.id));
});

/** GET /v1/me: who the session belongs to, and whether Sign in with Apple is linked yet. */
export const meRoutes = new Hono<AppEnv>();
meRoutes.use('*', requireUser);

meRoutes.get('/', async (c) => {
  c.header('Cache-Control', 'no-store');
  return c.json(await accountSummary(c.env.DB, c.get('userId')));
});
