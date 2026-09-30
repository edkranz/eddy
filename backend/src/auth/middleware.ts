import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { unauthorized } from '../lib/errors';
import { verifyAccessToken } from './session';

/** Requires `Authorization: Bearer <access JWT>` and sets `c.var.userId`. */
export const requireUser: MiddlewareHandler<AppEnv> = async (c, next) => {
  const match = /^Bearer\s+(\S+)$/i.exec(c.req.header('Authorization') ?? '');
  if (!match) throw unauthorized('Missing bearer token');
  const { userId } = await verifyAccessToken(match[1]!, c.env.SESSION_SECRET);
  c.set('userId', userId);
  await next();
};
