import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { notFoundError } from '../lib/errors';
import { readJson } from '../lib/http';
import { verifyAppleIdentityToken } from './apple';
import { issueSession, refreshSession } from './session';
import { findOrCreateUser } from './users';

const AppleBody = z.object({ identity_token: z.string().min(1), email: z.email().optional() });
const RefreshBody = z.object({ refresh_token: z.string().min(1) });
const DevBody = z.object({ apple_sub: z.string().min(1).max(200) });

export const authRoutes = new Hono<AppEnv>();

authRoutes.post('/apple', async (c) => {
  const body = await readJson(c, AppleBody);
  const apple = await verifyAppleIdentityToken(body.identity_token, c.env.APPLE_BUNDLE_ID);
  const user = await findOrCreateUser(c.env.DB, apple.sub, apple.email ?? body.email);
  return c.json(await issueSession(c.env.DB, c.env.SESSION_SECRET, user.id));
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
