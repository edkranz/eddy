import { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import { z } from 'zod';
import { requireUser } from '../auth/middleware';
import { reserveSeqStatement, SEQ_FROM_COUNTER } from '../db/seq';
import type { AppEnv } from '../env';
import { ApiError, unauthorized } from '../lib/errors';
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
// MEDIA is optional until R2 is enabled on the Cloudflare account (see wrangler.jsonc).
photoRoutes.use('*', async (c, next) => {
  if (!c.env.MEDIA) throw new ApiError(503, 'storage_unavailable', 'Photo storage is not set up yet');
  await next();
});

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

    // The account itself is read from D1, not from requireUser's session cache: bytes stored for an account that was
    // just deleted would outlive its R2 purge.
    const [account, photo] = await c.env.DB.batch<Record<string, unknown>>([
      c.env.DB.prepare('SELECT 1 AS live FROM users WHERE id = ?1').bind(userId),
      c.env.DB.prepare('SELECT user_id, created_at, deleted_at FROM progress_photos WHERE id = ?1').bind(id),
    ]);
    if (!account?.results.length) throw unauthorized('Account deleted');
    const existing = photo?.results[0] as { user_id: string; created_at: string; deleted_at: string | null } | undefined;
    if (existing && existing.user_id !== userId) throw new ApiError(403, 'forbidden', 'photo id belongs to another user');
    // A retried upload must not bring back a photo the user deleted (on any device) while it was in flight.
    if (existing?.deleted_at) throw new ApiError(409, 'conflict', 'photo was deleted');

    const key = photoKey(userId, id, ext);
    await c.env.MEDIA!.put(key, await file.arrayBuffer(), { httpMetadata: { contentType: file.type } });

    const now = nowIso();
    const createdAt = existing?.created_at ?? now;
    // Reserve the seq in the same batch as the write (see db/seq.ts), so a concurrent pull never skips this row. The
    // reservation fails the batch when the account was deleted after the check above: the stored bytes go too.
    let written: D1Result | undefined;
    try {
      [, written] = await c.env.DB.batch([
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
    } catch (err) {
      if (await c.env.DB.prepare('SELECT 1 AS live FROM users WHERE id = ?1').bind(userId).first()) throw err;
      await c.env.MEDIA!.delete(key);
      throw unauthorized('Account deleted');
    }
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
  const object = await c.env.MEDIA!.get(row.r2_key);
  if (!object) throw new ApiError(404, 'not_found', 'photo not found');
  const headers = new Headers();
  object.writeHttpMetadata(headers);
  headers.set('etag', object.httpEtag);
  // The app keeps its own encrypted-at-rest cache (PhotoStore); never let URLCache or a proxy store body photos.
  headers.set('cache-control', 'private, no-store');
  return new Response(object.body, { headers });
});

/**
 * Removes the R2 bytes of photos the user has deleted (tombstoned through sync). Rows stay as tombstones
 * (contracts §5 rule 7); only the image is purged. The keys are rebuilt from the user and photo ids, because a
 * synced row's r2_key is client-supplied and must never pick which object gets deleted.
 */
export async function purgeDeletedPhotos(env: { DB: D1Database; MEDIA?: R2Bucket }, userId: string, ids: string[]): Promise<void> {
  if (!env.MEDIA) return; // no R2 yet: there are no stored bytes to purge
  const candidates = ids.filter(isUuid);
  if (candidates.length === 0) return;
  const { results } = await env.DB
    .prepare(
      `SELECT id FROM progress_photos
       WHERE user_id = ? AND deleted_at IS NOT NULL AND id IN (${candidates.map(() => '?').join(', ')})`,
    )
    .bind(userId, ...candidates)
    .all<{ id: string }>();
  const keys = results.flatMap((r) => Object.values(EXTENSIONS).map((ext) => photoKey(userId, r.id, ext)));
  if (keys.length > 0) await env.MEDIA.delete(keys);
}
