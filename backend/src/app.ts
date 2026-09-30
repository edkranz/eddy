import { Hono } from 'hono';
import type { AppEnv } from './env';
import { errorHandler, notFound } from './lib/errors';

export function buildApp(): Hono<AppEnv> {
  const app = new Hono<AppEnv>();
  app.onError(errorHandler);
  app.notFound(notFound);
  app.get('/v1/health', (c) => c.json({ ok: true }));
  return app;
}
