import { Hono } from 'hono';
import { authRoutes } from './auth/routes';
import type { AppEnv } from './env';
import { errorHandler, notFound } from './lib/errors';

export function buildApp(): Hono<AppEnv> {
  const app = new Hono<AppEnv>();
  app.onError(errorHandler);
  app.notFound(notFound);
  app.get('/v1/health', (c) => c.json({ ok: true }));
  app.route('/v1/auth', authRoutes);
  return app;
}
