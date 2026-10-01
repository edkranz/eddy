import { SELF } from 'cloudflare:test';

export interface ApiInit {
  method?: string;
  headers?: HeadersInit;
  json?: unknown;
  body?: BodyInit | null;
}

/** Calls the Worker as a client would. Pass token = null for an unauthenticated call. */
export function api(token: string | null, path: string, init: ApiInit = {}): Promise<Response> {
  const headers = new Headers(init.headers);
  if (token) headers.set('authorization', `Bearer ${token}`);
  let body: BodyInit | null = init.body ?? null;
  if (init.json !== undefined) {
    headers.set('content-type', 'application/json');
    body = JSON.stringify(init.json);
  }
  return SELF.fetch(`https://api.eddy.au${path}`, { method: init.method ?? 'GET', headers, body });
}
