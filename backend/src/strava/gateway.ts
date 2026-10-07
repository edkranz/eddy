import type { Env } from '../env';

/**
 * Client for the Strava gateway (strava.eddy.au, repo strava-gateway): the only holder of Strava refresh tokens.
 * Eddy authenticates with its `sgw_…` client key and only ever sees short-lived access tokens. `client_user` is the
 * Eddy user id. Nothing here logs or returns the key or a token in an error.
 */

/** Cloudflare's Browser Integrity Check on strava.eddy.au blocks default or missing user agents (error 1010). */
export const GATEWAY_USER_AGENT = 'eddy-backend/1.0';
/** Where the gateway sends the browser after consent; the "eddy" client's allowlist is `eddy://strava/*`. */
export const CONNECT_RETURN_URL = 'eddy://strava/connected';
export const UPLOAD_SCOPE = 'activity:write';
const TIMEOUT_MS = 10_000;

export interface GatewayConfig { url: string; key: string }

/** Null until STRAVA_GATEWAY_URL and the STRAVA_GATEWAY_KEY secret are both set: the feature is then "unavailable". */
export function gatewayConfig(env: Env): GatewayConfig | null {
  const url = env.STRAVA_GATEWAY_URL?.trim().replace(/\/+$/, '');
  const key = env.STRAVA_GATEWAY_KEY?.trim();
  return url && key ? { url, key } : null;
}

export type GatewayErrorCode =
  | 'not_connected' // 404: the user must connect (again)
  | 'insufficient_scope' // 403: the athlete unticked activity:write; reconnect
  | 'rate_limited' // 429: Eddy calls the gateway too often
  | 'strava_unavailable' // 503: Strava is down or rate-limited; retry after retryAfterS
  | 'unauthorized' // 401: the client key is wrong or revoked
  | 'bad_request' // 400: a bug on our side (bad client_user / return)
  | 'network' // fetch failed or timed out
  | 'unexpected'; // any other status or a body we cannot read

export class GatewayError extends Error {
  constructor(
    readonly code: GatewayErrorCode,
    readonly status: number,
    /** Seconds to wait (503 retry_after, or the Retry-After header). */
    readonly retryAfterS?: number,
  ) {
    super(`strava gateway: ${code} (HTTP ${status})`);
    this.name = 'GatewayError';
  }
}

export interface GatewayToken { access_token: string; expires_at: number; athlete_id: number | string; scopes: string[] }
export type GatewayLink =
  | { connected: false }
  | { connected: true; athlete_id: number | string; name: string | null; scopes: string[]; connected_at: number };

async function call(config: GatewayConfig, method: string, path: string, body?: unknown): Promise<Response> {
  const headers: Record<string, string> = {
    Authorization: `Bearer ${config.key}`,
    'User-Agent': GATEWAY_USER_AGENT,
    Accept: 'application/json',
  };
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  let res: Response;
  try {
    res = await fetch(`${config.url}${path}`, {
      method, headers, body: body === undefined ? undefined : JSON.stringify(body), signal: AbortSignal.timeout(TIMEOUT_MS),
    });
  } catch {
    throw new GatewayError('network', 0);
  }
  if (res.ok) return res;
  let error: string | undefined;
  let retryAfter: number | undefined;
  try {
    const json = (await res.json()) as { error?: unknown; retry_after?: unknown };
    if (typeof json.error === 'string') error = json.error;
    if (typeof json.retry_after === 'number' && json.retry_after >= 0) retryAfter = json.retry_after;
  } catch {
    // not JSON (a Cloudflare error page, say): the status decides
  }
  const header = Number(res.headers.get('Retry-After'));
  if (retryAfter === undefined && Number.isFinite(header) && header >= 0) retryAfter = header;
  switch (res.status) {
    case 400: throw new GatewayError('bad_request', 400);
    case 401: throw new GatewayError('unauthorized', 401);
    case 403: throw new GatewayError(error === 'insufficient_scope' ? 'insufficient_scope' : 'unexpected', 403);
    case 404: throw new GatewayError(error === 'not_connected' ? 'not_connected' : 'unexpected', 404);
    case 429: throw new GatewayError('rate_limited', 429, retryAfter);
    case 503: throw new GatewayError('strava_unavailable', 503, retryAfter);
    default: throw new GatewayError('unexpected', res.status, retryAfter);
  }
}

async function json<T>(res: Response): Promise<T> {
  try {
    return (await res.json()) as T;
  } catch {
    throw new GatewayError('unexpected', res.status);
  }
}

/** POST /v1/connect-ticket: a one-time, 5-minute URL that starts Strava consent in the user's browser. */
export async function connectTicket(config: GatewayConfig, userId: string, returnUrl = CONNECT_RETURN_URL): Promise<string> {
  const res = await call(config, 'POST', '/v1/connect-ticket', { client_user: userId, return: returnUrl });
  const body = await json<{ connect_url?: unknown }>(res);
  if (typeof body.connect_url !== 'string') throw new GatewayError('unexpected', res.status);
  return body.connect_url;
}

/** GET /v1/link: whether the user is linked to an athlete, and with which scopes. */
export async function getLink(config: GatewayConfig, userId: string): Promise<GatewayLink> {
  const res = await call(config, 'GET', `/v1/link?client_user=${encodeURIComponent(userId)}`);
  const body = await json<Partial<Extract<GatewayLink, { connected: true }>> & { connected?: unknown }>(res);
  if (body.connected !== true) return { connected: false };
  if ((typeof body.athlete_id !== 'number' && typeof body.athlete_id !== 'string') || typeof body.connected_at !== 'number') {
    throw new GatewayError('unexpected', res.status);
  }
  return {
    connected: true,
    athlete_id: body.athlete_id,
    name: typeof body.name === 'string' ? body.name : null,
    scopes: Array.isArray(body.scopes) ? body.scopes.filter((s): s is string => typeof s === 'string') : [],
    connected_at: body.connected_at,
  };
}

/** DELETE /v1/link: unlinks the user (the gateway deauthorises at Strava when no other client links the athlete). */
export async function deleteLink(config: GatewayConfig, userId: string): Promise<void> {
  await call(config, 'DELETE', '/v1/link', { client_user: userId });
}

/**
 * Access tokens cached per isolate until 5 minutes before they expire (the gateway's client contract), so a burst of
 * uploads costs one gateway call.
 */
const tokenCache = new Map<string, GatewayToken>();

export function clearTokenCache(userId?: string): void {
  if (userId === undefined) tokenCache.clear();
  else tokenCache.delete(userId);
}

/** POST /v1/token with require_scopes ["activity:write"]. */
export async function accessToken(config: GatewayConfig, userId: string, now = Date.now()): Promise<GatewayToken> {
  const cached = tokenCache.get(userId);
  if (cached && cached.expires_at - 300 > now / 1000) return cached;
  const res = await call(config, 'POST', '/v1/token', { client_user: userId, require_scopes: [UPLOAD_SCOPE] });
  const body = await json<Partial<GatewayToken>>(res);
  if (typeof body.access_token !== 'string' || typeof body.expires_at !== 'number') throw new GatewayError('unexpected', res.status);
  const token: GatewayToken = {
    access_token: body.access_token,
    expires_at: body.expires_at,
    athlete_id: body.athlete_id ?? '',
    scopes: Array.isArray(body.scopes) ? body.scopes : [],
  };
  tokenCache.set(userId, token);
  return token;
}
