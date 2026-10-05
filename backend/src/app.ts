import { Hono } from 'hono';
import { apiKeyRoutes } from './apikeys/routes';
import { authRoutes, meRoutes } from './auth/routes';
import type { AppEnv } from './env';
import { exerciseRoutes } from './exercises/routes';
import { exportRoutes } from './export/routes';
import { hevyImportRoutes } from './import/hevy/routes';
import { errorHandler, notFound } from './lib/errors';
import { oauthRoutes } from './oauth/routes';
import { photoRoutes } from './photos/routes';
import { planRoutes } from './plans/routes';
import { referenceRoutes } from './reference/routes';
import { skillRoutes } from './skills/routes';
import { syncRoutes } from './sync/routes';
import { trainingStateRoutes } from './training-state/routes';
import { foodsRoutes } from './foods/routes';

export function buildApp(): Hono<AppEnv> {
  const app = new Hono<AppEnv>();
  app.onError(errorHandler);
  app.notFound(notFound);
  app.get('/v1/health', (c) => c.json({ ok: true }));
  app.route('/v1/auth', authRoutes);
  app.route('/v1/me', meRoutes);
  app.route('/v1/sync', syncRoutes);
  app.route('/v1/reference', referenceRoutes);
  app.route('/v1/exercises', exerciseRoutes);
  app.route('/v1/import/hevy', hevyImportRoutes);
  app.route('/v1/photos', photoRoutes);
  app.route('/v1/export', exportRoutes);
  app.route('/v1/training-state', trainingStateRoutes);
  app.route('/v1/api-keys', apiKeyRoutes);
  app.route('/v1/plans', planRoutes);
  app.route('/v1/skills', skillRoutes);
  app.route('/v1/foods', foodsRoutes);
  app.route('/oauth', oauthRoutes);
  return app;
}
