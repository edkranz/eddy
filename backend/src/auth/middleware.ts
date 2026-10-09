import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { unauthorized } from '../lib/errors';
import { verifyAccessToken } from './session';

/**
 * Requires `Authorization: Bearer <access JWT>` and sets `c.var.userId`. The token's session must still exist: account
 * deletion removes the sessions, so a token issued before it stops working at once instead of at its expiry (up to an
 * hour later), and another device can never write rows for an account that is gone.
 */
export const requireUser: MiddlewareHandler<AppEnv> = async (c, next) => {
  const match = /^Bearer\s+(\S+)$/i.exec(c.req.header('Authorization') ?? '');
  if (!match) throw unauthorized('Missing bearer token');
  const { userId, sessionId } = await verifyAccessToken(match[1]!, c.env.SESSION_SECRET);
  const live = await c.env.DB.prepare('SELECT 1 AS live FROM sessions WHERE id = ? AND user_id = ? AND revoked_at IS NULL')
    .bind(sessionId, userId).first();
  if (!live) throw unauthorized('Session ended');
  c.set('userId', userId);
  await next();
};
