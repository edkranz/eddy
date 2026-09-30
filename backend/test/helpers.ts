import { env } from 'cloudflare:test';
import { buildApp } from '../src/app';
import { issueSession } from '../src/auth/session';
import { findOrCreateUser } from '../src/auth/users';
import type { Env } from '../src/env';

export type FetchLike = (path: string, init?: RequestInit) => Promise<Response>;

const app = buildApp();

/** Calls the Hono app in-process with the test bindings. */
export const api: FetchLike = async (path, init) => app.request(path, init, env);

/** Wraps a fetch so every request carries the bearer token. */
export function authed(fetchFn: FetchLike, accessToken: string): FetchLike {
  return (path, init = {}) => {
    const headers = new Headers(init.headers);
    headers.set('Authorization', `Bearer ${accessToken}`);
    return fetchFn(path, { ...init, headers });
  };
}

export async function createTestUser(
  e: Env = env,
  appleSub = `test-${crypto.randomUUID()}`,
): Promise<{ userId: string; accessToken: string; refreshToken: string }> {
  const { id } = await findOrCreateUser(e.DB, appleSub);
  const s = await issueSession(e.DB, e.SESSION_SECRET, id);
  return { userId: id, accessToken: s.access_token, refreshToken: s.refresh_token };
}

export function jsonBody(body: unknown, method = 'POST'): RequestInit {
  return { method, headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) };
}
