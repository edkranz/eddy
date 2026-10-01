import { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import { z } from 'zod';
import { requireUser } from '../auth/middleware';
import { reserveSeqStatement, SEQ_FROM_COUNTER } from '../db/seq';
import type { AppEnv } from '../env';
import { ApiError } from '../lib/errors';
import { isUuid } from '../lib/ids';
import { nowIso } from '../lib/time';

export const MAX_PHOTO_BYTES = 10 * 1024 * 1024;
const MULTIPART_OVERHEAD = 64 * 1024;
const EXTENSIONS: Record<string, string> = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/heic': 'heic' };

const PhotoFields = z.object({
  id: z.string().refine(isUuid, 'id must be a UUID'),
  pose: z.enum(['front', 'side', 'back', 'other']),
  at: z.iso.datetime(),
});

export function photoKey(userId: string, id: string, ext: string): string {
  return `photos/${userId}/${id}.${ext}`;
}

export const photoRoutes = new Hono<AppEnv>();
photoRoutes.use('*', requireUser);

photoRoutes.post(
  '/',
  bodyLimit({
    maxSize: MAX_PHOTO_BYTES + MULTIPART_OVERHEAD,
    onError: (c) => c.json({ error: { code: 'bad_request', message: 'photo exceeds 10 MB' } }, 400),
  }),
  async (c) => {
    const userId = c.get('userId');
    const body = await c.req.parseBody();
    const file = body['file'];
    if (!(file instanceof File)) throw new ApiError(400, 'bad_request', 'file is required');
    const ext = EXTENSIONS[file.type];
    if (!ext) throw new ApiError(400, 'bad_request', 'photo must be JPEG, PNG or HEIC');
    if (file.size === 0) throw new ApiError(400, 'bad_request', 'photo file is empty');
    if (file.size > MAX_PHOTO_BYTES) throw new ApiError(400, 'bad_request', 'photo exceeds 10 MB');

    const parsed = PhotoFields.safeParse({ id: body['id'], pose: body['pose'], at: body['at'] });
    if (!parsed.success) throw new ApiError(400, 'bad_request', 'invalid photo fields', parsed.error.issues);
    const { id, pose, at } = parsed.data;

    const existing = await c.env.DB
      .prepare('SELECT user_id, created_at FROM progress_photos WHERE id = ?1')
      .bind(id)
      .first<{ user_id: string; created_at: string }>();
    if (existing && existing.user_id !== userId) throw new ApiError(403, 'forbidden', 'photo id belongs to another user');

    const key = photoKey(userId, id, ext);
    await c.env.MEDIA.put(key, await file.arrayBuffer(), { httpMetadata: { contentType: file.type } });

    const now = nowIso();
    const createdAt = existing?.created_at ?? now;
    // Reserve the seq in the same batch as the write (see db/seq.ts), so a concurrent pull never skips this row.
    const [, written] = await c.env.DB.batch([
      reserveSeqStatement(c.env.DB, userId, 1),
      c.env.DB
        .prepare(
          `INSERT INTO progress_photos (id, r2_key, pose, at, user_id, created_at, updated_at, deleted_at, server_seq)
           VALUES (?, ?, ?, ?, ?, ?, ?, NULL, ${SEQ_FROM_COUNTER})
           ON CONFLICT(id) DO UPDATE SET r2_key = excluded.r2_key, pose = excluded.pose, at = excluded.at,
             updated_at = excluded.updated_at, deleted_at = NULL, server_seq = excluded.server_seq
           RETURNING server_seq`,
        )
        .bind(id, key, pose, at, userId, createdAt, now, userId, 0),
    ]);
    const seq = (written?.results[0] as { server_seq: number } | undefined)?.server_seq ?? 0;

    return c.json(
      { photo: { id, r2_key: key, pose, at, created_at: createdAt, updated_at: now, deleted_at: null, server_seq: seq } },
      201,
    );
  },
);

photoRoutes.get('/:id', async (c) => {
  const userId = c.get('userId');
  const id = c.req.param('id');
  if (!isUuid(id)) throw new ApiError(404, 'not_found', 'photo not found');
  const row = await c.env.DB
    .prepare('SELECT r2_key FROM progress_photos WHERE id = ?1 AND user_id = ?2 AND deleted_at IS NULL')
    .bind(id, userId)
    .first<{ r2_key: string }>();
  // Rows can arrive through sync with any r2_key; only serve keys under the caller's own prefix.
  if (!row || !row.r2_key.startsWith(`photos/${userId}/`) || row.r2_key.includes('..')) {
    throw new ApiError(404, 'not_found', 'photo not found');
  }
  const object = await c.env.MEDIA.get(row.r2_key);
  if (!object) throw new ApiError(404, 'not_found', 'photo not found');
  const headers = new Headers();
  object.writeHttpMetadata(headers);
  headers.set('etag', object.httpEtag);
  headers.set('cache-control', 'private, max-age=31536000, immutable');
  return new Response(object.body, { headers });
});
