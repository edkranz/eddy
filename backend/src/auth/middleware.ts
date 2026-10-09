import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { unauthorized } from '../lib/errors';
import { isSessionLive } from './live-cache';
import { verifyAccessToken } from './session';

/**
 * Requires `Authorization: Bearer <access JWT>` and sets `c.var.userId`. The token's session must still exist: account
 * deletion removes the sessions, so a token issued before it is refused within a minute instead of at its expiry (up
 * to an hour later). Confirmed sessions are remembered per isolate for up to a minute (auth/live-cache.ts), so most
 * requests skip the D1 read; in that window a request for a deleted account still passes here, but it cannot write
 * rows (the seq reservation in every write batch fails once the user is gone, db/seq.ts) and finds none to read.
 */
export const requireUser: MiddlewareHandler<AppEnv> = async (c, next) => {
  const match = /^Bearer\s+(\S+)$/i.exec(c.req.header('Authorization') ?? '');
  if (!match) throw unauthorized('Missing bearer token');
  const { userId, sessionId } = await verifyAccessToken(match[1]!, c.env.SESSION_SECRET);
  if (!(await isSessionLive(c.env.DB, sessionId, userId))) throw unauthorized('Session ended');
  c.set('userId', userId);
  await next();
};
