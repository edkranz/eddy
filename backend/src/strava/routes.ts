import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { ApiError } from '../lib/errors';
import { forgetConnection, stravaStatus } from './connection';
import { connectTicket, deleteLink, gatewayConfig, GatewayError, type GatewayConfig } from './gateway';

/**
 * Strava connection (Settings → Strava). Strava is a connection, not a sign-in: the gateway runs the OAuth consent and
 * holds the tokens; these routes only proxy it for the signed-in user.
 *
 *   GET    /v1/strava          → StravaStatus (`?refresh=1` skips the 60 s cache, after the connect callback)
 *   POST   /v1/strava/connect  → { connect_url } to open in ASWebAuthenticationSession (returns to eddy://strava/connected)
 *   DELETE /v1/strava/link     → 204
 */
export const stravaRoutes = new Hono<AppEnv>();
stravaRoutes.use('*', requireUser);

function requireConfig(config: GatewayConfig | null): GatewayConfig {
  if (!config) throw new ApiError(503, 'strava_unavailable', 'Strava is not available right now.');
  return config;
}

function gatewayFailure(err: unknown): never {
  if (err instanceof GatewayError) {
    console.warn(JSON.stringify({ msg: 'strava gateway call failed', code: err.code, status: err.status }));
    if (err.code === 'rate_limited') throw new ApiError(429, 'rate_limited', 'Too many Strava requests. Try again in a minute.');
    throw new ApiError(503, 'strava_unavailable', 'Strava is not available right now.');
  }
  throw err;
}

stravaRoutes.get('/', async (c) => {
  c.header('Cache-Control', 'no-store');
  const refresh = c.req.query('refresh') === '1';
  return c.json(await stravaStatus(c.env, c.var.userId, { refresh }));
});

stravaRoutes.post('/connect', async (c) => {
  const config = requireConfig(gatewayConfig(c.env));
  c.header('Cache-Control', 'no-store');
  try {
    return c.json({ connect_url: await connectTicket(config, c.var.userId) });
  } catch (err) {
    return gatewayFailure(err);
  }
});

stravaRoutes.delete('/link', async (c) => {
  const config = requireConfig(gatewayConfig(c.env));
  try {
    await deleteLink(config, c.var.userId);
  } catch (err) {
    gatewayFailure(err);
  }
  await forgetConnection(c.env.DB, c.var.userId, 'disconnected');
  return c.body(null, 204);
});
