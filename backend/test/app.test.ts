import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { buildApp } from '../src/app';
import { ApiError } from '../src/lib/errors';

describe('app shell', () => {
  it('serves /v1/health', async () => {
    const res = await buildApp().request('/v1/health', {}, env);
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true });
  });

  it('returns the JSON error shape for unknown routes', async () => {
    const res = await buildApp().request('/nope', {}, env);
    expect(res.status).toBe(404);
    expect(await res.json()).toEqual({ error: { code: 'not_found', message: 'No route for GET /nope' } });
  });

  it('maps ApiError and unexpected errors', async () => {
    const app = buildApp();
    app.get('/boom/api', () => {
      throw new ApiError(409, 'conflict', 'Already exists', { id: 'x' });
    });
    app.get('/boom/other', () => {
      throw new Error('kaput');
    });
    const a = await app.request('/boom/api', {}, env);
    expect(a.status).toBe(409);
    expect(await a.json()).toEqual({ error: { code: 'conflict', message: 'Already exists', details: { id: 'x' } } });
    const b = await app.request('/boom/other', {}, env);
    expect(b.status).toBe(500);
    expect(await b.json()).toEqual({ error: { code: 'internal', message: 'Internal error' } });
  });
});
