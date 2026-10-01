import { env, SELF } from 'cloudflare:test';

/** Origin every M4 test uses. It matches the OAuth resource that Task 11 configures. */
export function BASE(): string {
  return env.PUBLIC_BASE_URL.replace(/\/+$/, '');
}

/** The one place that sends a request into the Worker under test. */
export function workerFetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
  return SELF.fetch(input, init);
}

/** Calls a REST path with a session access token. */
export function apiFetch(path: string, token: string, init: RequestInit = {}): Promise<Response> {
  const headers = new Headers(init.headers);
  headers.set('Authorization', `Bearer ${token}`);
  if (init.body !== undefined && !headers.has('Content-Type')) headers.set('Content-Type', 'application/json');
  return workerFetch(`${BASE()}${path}`, { ...init, headers });
}
