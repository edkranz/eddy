import { env } from 'cloudflare:test';
import { csrfTokenFor, signWebSession, verifyWebSession } from '../src/web/session';
import { BASE, workerFetch } from './m4-fixtures';

/** A signed-in browser: the `eddy_web` cookie and the CSRF token its forms carry. */
export async function webSessionFor(userId: string): Promise<{ cookie: string; csrf: string }> {
  const token = await signWebSession(env.SESSION_SECRET, userId);
  const session = await verifyWebSession(token, env.SESSION_SECRET);
  return { cookie: `eddy_web=${token}`, csrf: await csrfTokenFor(env.SESSION_SECRET, session!.sid) };
}

export function webGet(path: string, cookie?: string): Promise<Response> {
  return workerFetch(`${BASE()}${path}`, { headers: cookie ? { Cookie: cookie } : {}, redirect: 'manual' });
}

export function webPost(path: string, fields: Record<string, string>, cookie?: string): Promise<Response> {
  const headers: Record<string, string> = { 'Content-Type': 'application/x-www-form-urlencoded' };
  if (cookie) headers.Cookie = cookie;
  return workerFetch(`${BASE()}${path}`, { method: 'POST', headers, body: new URLSearchParams(fields).toString(), redirect: 'manual' });
}

/** The CSP nonce, which must be on every inline <style> and <script>. */
export function cspNonce(res: Response): string | undefined {
  return /'nonce-([^']+)'/.exec(res.headers.get('Content-Security-Policy') ?? '')?.[1];
}
