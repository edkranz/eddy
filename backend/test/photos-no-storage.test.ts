import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { buildApp } from '../src/app';
import type { Env } from '../src/env';
import { uuidv7 } from '../src/lib/ids';
import { createTestUser } from './helpers';

// Production runs without the MEDIA R2 binding until R2 is enabled on the account.
const app = buildApp();
const noStorage = { ...env, MEDIA: undefined } as unknown as Env;

function call(token: string, path: string, init: RequestInit = {}): Promise<Response> {
  const headers = new Headers(init.headers);
  headers.set('Authorization', `Bearer ${token}`);
  return Promise.resolve(app.request(`https://api.eddy.au${path}`, { ...init, headers }, noStorage));
}

describe('photos without R2', () => {
  it('upload answers 503 storage_unavailable', async () => {
    const { accessToken } = await createTestUser(env);
    const form = new FormData();
    form.append('id', uuidv7());
    form.append('pose', 'front');
    form.append('at', '2026-09-30T07:00:00.000Z');
    form.append('file', new File([new Uint8Array([0xff, 0xd8, 0xff, 0xd9])], 'p.jpg', { type: 'image/jpeg' }));
    const res = await call(accessToken, '/v1/photos', { method: 'POST', body: form });
    expect(res.status).toBe(503);
    expect((await res.json<{ error: { code: string } }>()).error.code).toBe('storage_unavailable');
  });

  it('download answers 503 storage_unavailable', async () => {
    const { accessToken } = await createTestUser(env);
    const res = await call(accessToken, `/v1/photos/${uuidv7()}`);
    expect(res.status).toBe(503);
    expect((await res.json<{ error: { code: string } }>()).error.code).toBe('storage_unavailable');
  });

  it('a photo tombstone still syncs', async () => {
    const { accessToken } = await createTestUser(env);
    const id = uuidv7();
    const row = { id, r2_key: 'x', pose: 'front', at: '2026-09-30T07:00:00.000Z', created_at: '2026-09-30T07:00:00.000Z',
      updated_at: '2026-09-30T08:00:00.000Z', deleted_at: '2026-09-30T08:00:00.000Z' };
    const res = await call(accessToken, '/v1/sync', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ cursor: 0, changes: [{ table: 'progress_photos', row }] }),
    });
    expect(res.status).toBe(200);
    expect((await res.json<{ rejected: unknown[] }>()).rejected).toEqual([]);
  });
});
