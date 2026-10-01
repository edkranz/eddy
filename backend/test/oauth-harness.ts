import { expect } from 'vitest';
import { BASE, workerFetch } from './m4-fixtures';

export const REDIRECT = 'https://claude.ai/api/mcp/auth_callback';
export type Fetcher = (input: string, init?: RequestInit) => Promise<Response>;
const viaWorker: Fetcher = (input, init) => workerFetch(input, init);

function b64url(buf: ArrayBuffer | Uint8Array): string {
  const bytes = buf instanceof Uint8Array ? buf : new Uint8Array(buf);
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export async function pkce(): Promise<{ verifier: string; challenge: string }> {
  const verifier = b64url(crypto.getRandomValues(new Uint8Array(32)));
  return { verifier, challenge: b64url(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))) };
}

/** Cookie header built from Set-Cookie lines, dropping cookies that were cleared. */
export function cookieHeader(...responses: Response[]): string {
  const jar = new Map<string, string>();
  for (const r of responses) {
    for (const line of r.headers.getSetCookie()) {
      const pair = line.split(';')[0] ?? '';
      const eq = pair.indexOf('=');
      const name = pair.slice(0, eq);
      const value = pair.slice(eq + 1);
      if (value === '' || /max-age=0/i.test(line)) jar.delete(name);
      else jar.set(name, value);
    }
  }
  return [...jar].map(([k, v]) => `${k}=${v}`).join('; ');
}

export async function registerClient(fetcher: Fetcher = viaWorker): Promise<string> {
  const res = await fetcher(`${BASE()}/oauth/register`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ client_name: 'Claude', redirect_uris: [REDIRECT], token_endpoint_auth_method: 'none', grant_types: ['authorization_code', 'refresh_token'], response_types: ['code'] }),
  });
  expect(res.status).toBe(201);
  return (await res.json<{ client_id: string }>()).client_id;
}

export async function openConsent(clientId: string, challenge: string, fetcher: Fetcher = viaWorker) {
  const url = new URL(`${BASE()}/oauth/authorize`);
  for (const [k, v] of Object.entries({
    response_type: 'code', client_id: clientId, redirect_uri: REDIRECT, code_challenge: challenge,
    code_challenge_method: 'S256', state: 'st-123', resource: `${BASE()}/mcp`,
  })) url.searchParams.set(k, v);
  const res = await fetcher(url.toString());
  const html = await res.text();
  const handle = /name="handle" value="([^"]+)"/.exec(html)?.[1] ?? '';
  return { res, html, handle, url: url.toString() };
}

export function submitConsent(url: string, cookie: string, fields: Record<string, string>, fetcher: Fetcher = viaWorker): Promise<Response> {
  return fetcher(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded', Cookie: cookie },
    body: new URLSearchParams(fields).toString(),
    redirect: 'manual',
  });
}
