import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { readJson } from '../lib/http';
import { purgeDeletedPhotos } from '../photos/routes';
import { afterSyncPush } from '../strava/hooks';
import { MAX_PULL, SyncRequest, type SyncResponse } from './protocol';
import { applyChanges, pullChanges } from './service';

export const syncRoutes = new Hono<AppEnv>();
syncRoutes.use('*', requireUser);

syncRoutes.post('/', async (c) => {
  const req = await readJson(c, SyncRequest);
  const userId = c.var.userId;
  const { rejected } = await applyChanges(c.env.DB, userId, req.changes, { contract: req.contract });
  const deletedPhotoIds = req.changes
    .filter((ch) => ch.table === 'progress_photos' && ch.row.deleted_at != null && typeof ch.row.id === 'string')
    .map((ch) => ch.row.id as string)
    .filter((id) => !rejected.some((r) => r.table === 'progress_photos' && r.id === id));
  await purgeDeletedPhotos(c.env, userId, deletedPhotoIds);
  // Strava: a finished app workout is queued here and sent after the response (src/strava/hooks.ts).
  await afterSyncPush(c, userId, req.changes, rejected);
  const pull = await pullChanges(c.env.DB, userId, req.cursor, MAX_PULL, req.contract ?? 3);
  const body: SyncResponse = { ...pull, rejected };
  return c.json(body);
});
