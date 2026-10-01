import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { createTestUser } from './helpers';
import { api } from './http';

const AT = '2026-09-30T07:00:00.000Z';
const JPEG_BYTES = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 4, 0xff, 0xd9]);

function photoForm(fields: Record<string, string>, file?: File): FormData {
  const form = new FormData();
  for (const [k, v] of Object.entries(fields)) form.append(k, v);
  if (file) form.append('file', file);
  return form;
}

const jpeg = (bytes: Uint8Array = JPEG_BYTES): File => new File([bytes], 'p.jpg', { type: 'image/jpeg' });

async function upload(token: string, id: string, file: File = jpeg(), pose = 'front'): Promise<Response> {
  return api(token, '/v1/photos', { method: 'POST', body: photoForm({ id, pose, at: AT }, file) });
}

interface PhotoBody { photo: { id: string; r2_key: string; pose: string; at: string; server_seq: number; deleted_at: null } }

describe('POST /v1/photos', () => {
  it('stores the image in R2 under the user prefix and records a synced row', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const id = uuidv7();
    const res = await upload(accessToken, id);
    expect(res.status).toBe(201);
    const body = await res.json<PhotoBody>();
    expect(body.photo).toMatchObject({ id, r2_key: `photos/${userId}/${id}.jpg`, pose: 'front', at: AT, deleted_at: null });
    expect(body.photo.server_seq).toBeGreaterThan(0);

    const obj = await env.MEDIA.get(`photos/${userId}/${id}.jpg`);
    expect(obj?.httpMetadata?.contentType).toBe('image/jpeg');
    expect(new Uint8Array(await obj!.arrayBuffer())).toEqual(JPEG_BYTES);

    const sync = await api(accessToken, '/v1/sync', { method: 'POST', json: { cursor: 0, changes: [] } });
    const pulled = await sync.json<{ changes: { table: string; row: { id: string } }[] }>();
    expect(pulled.changes.some((c) => c.table === 'progress_photos' && c.row.id === id)).toBe(true);
  });

  it('is idempotent for a retried upload with the same id', async () => {
    const { accessToken } = await createTestUser(env);
    const id = uuidv7();
    expect((await upload(accessToken, id)).status).toBe(201);
    const again = await upload(accessToken, id, jpeg(), 'side');
    expect(again.status).toBe(201);
    expect((await again.json<PhotoBody>()).photo.pose).toBe('side');
  });

  it("rejects an id that belongs to another user's photo", async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    const id = uuidv7();
    await (await upload(a.accessToken, id)).arrayBuffer();
    const res = await upload(b.accessToken, id);
    expect(res.status).toBe(403);
    await res.arrayBuffer();
  });

  it('rejects non-images, missing files, bad fields and oversize files', async () => {
    const { accessToken } = await createTestUser(env);
    const cases: [FormData, string][] = [
      [photoForm({ id: uuidv7(), pose: 'front', at: AT }, new File(['hi'], 'a.txt', { type: 'text/plain' })), 'JPEG'],
      [photoForm({ id: uuidv7(), pose: 'front', at: AT }), 'file'],
      [photoForm({ id: 'not-a-uuid', pose: 'front', at: AT }, jpeg()), 'invalid'],
      [photoForm({ id: uuidv7(), pose: 'upside-down', at: AT }, jpeg()), 'invalid'],
      [photoForm({ id: uuidv7(), pose: 'front', at: 'yesterday' }, jpeg()), 'invalid'],
      [photoForm({ id: uuidv7(), pose: 'front', at: AT }, jpeg(new Uint8Array(11 * 1024 * 1024))), '10 MB'],
    ];
    for (const [form, messagePart] of cases) {
      const res = await api(accessToken, '/v1/photos', { method: 'POST', body: form });
      expect(res.status).toBe(400);
      const body = await res.json<{ error: { code: string; message: string } }>();
      expect(body.error.code).toBe('bad_request');
      expect(body.error.message).toContain(messagePart);
    }
  });

  it('requires authentication', async () => {
    const res = await api(null, '/v1/photos', { method: 'POST', body: photoForm({ id: uuidv7(), pose: 'front', at: AT }, jpeg()) });
    expect(res.status).toBe(401);
    await res.arrayBuffer();
  });
});

describe('GET /v1/photos/:id', () => {
  it('returns the owner their photo bytes and keeps them out of shared caches', async () => {
    const { accessToken } = await createTestUser(env);
    const id = uuidv7();
    await (await upload(accessToken, id)).arrayBuffer();
    const res = await api(accessToken, `/v1/photos/${id}`);
    expect(res.status).toBe(200);
    expect(res.headers.get('content-type')).toBe('image/jpeg');
    expect(res.headers.get('cache-control')).toBe('private, no-store');
    expect(res.headers.get('etag')).toBeTruthy();
    expect(new Uint8Array(await res.arrayBuffer())).toEqual(JPEG_BYTES);
  });

  it("returns 404 for another user's photo", async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    const id = uuidv7();
    await (await upload(a.accessToken, id)).arrayBuffer();
    const res = await api(b.accessToken, `/v1/photos/${id}`);
    expect(res.status).toBe(404);
    await res.arrayBuffer();
  });

  it('does not serve a forged r2_key pushed through sync', async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    const victimId = uuidv7();
    await (await upload(a.accessToken, victimId)).arrayBuffer();
    const forgedId = uuidv7();
    const push = await api(b.accessToken, '/v1/sync', {
      method: 'POST',
      json: { cursor: 0, changes: [{ table: 'progress_photos', row: {
        id: forgedId, r2_key: `photos/${a.userId}/${victimId}.jpg`, pose: 'front', at: AT,
        created_at: AT, updated_at: AT, deleted_at: null,
      } }] },
    });
    await push.arrayBuffer();
    const res = await api(b.accessToken, `/v1/photos/${forgedId}`);
    expect(res.status).toBe(404);
    await res.arrayBuffer();
  });

  it('returns 404 for a deleted photo and for a malformed id', async () => {
    const { accessToken } = await createTestUser(env);
    const id = uuidv7();
    await (await upload(accessToken, id)).arrayBuffer();
    // Newer than the upload's server-side updated_at (now), so last-writer-wins applies the tombstone.
    const later = new Date(Date.now() + 60_000).toISOString();
    await (await api(accessToken, '/v1/sync', {
      method: 'POST',
      json: { cursor: 0, changes: [{ table: 'progress_photos', row: { id, r2_key: 'ignored', pose: 'front', at: AT, created_at: AT, updated_at: later, deleted_at: later } }] },
    })).arrayBuffer();
    const deleted = await api(accessToken, `/v1/photos/${id}`);
    expect(deleted.status).toBe(404);
    await deleted.arrayBuffer();
    const malformed = await api(accessToken, '/v1/photos/..%2Fsecret');
    expect(malformed.status).toBe(404);
    await malformed.arrayBuffer();
  });
});

describe('deleting a photo', () => {
  async function tombstone(token: string, id: string): Promise<void> {
    const later = new Date(Date.now() + 60_000).toISOString();
    const res = await api(token, '/v1/sync', {
      method: 'POST',
      json: { cursor: 0, changes: [{ table: 'progress_photos', row: { id, r2_key: 'ignored', pose: 'front', at: AT, created_at: AT, updated_at: later, deleted_at: later } }] },
    });
    expect((await res.json<{ rejected: unknown[] }>()).rejected).toEqual([]);
  }

  it('removes the bytes from R2 when the tombstone syncs', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const id = uuidv7();
    await (await upload(accessToken, id)).arrayBuffer();
    await tombstone(accessToken, id);
    expect(await env.MEDIA.head(`photos/${userId}/${id}.jpg`)).toBeNull();
  });

  it('does not revive a deleted photo when a stale upload retries', async () => {
    const { accessToken } = await createTestUser(env);
    const id = uuidv7();
    await (await upload(accessToken, id)).arrayBuffer();
    await tombstone(accessToken, id);
    const retry = await upload(accessToken, id);
    expect(retry.status).toBe(409);
    await retry.arrayBuffer();
    const get = await api(accessToken, `/v1/photos/${id}`);
    expect(get.status).toBe(404);
    await get.arrayBuffer();
  });
});
