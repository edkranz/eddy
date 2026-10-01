import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import { decodeRow, SYNC_TABLES } from '../db/sync-tables';
import type { AppEnv } from '../env';
import { referenceFoodsSince } from '../foods/repo';
import { badRequest } from '../lib/errors';
import { loadSkillReference } from '../skills/reference';

export const referenceRoutes = new Hono<AppEnv>();
referenceRoutes.use('*', requireUser);

/** GET /v1/reference?since=<int>: reference rows with ref_version > since, or just { version } when current. */
referenceRoutes.get('/', async (c) => {
  const raw = c.req.query('since') ?? '0';
  if (!/^\d+$/.test(raw)) throw badRequest('since must be a non-negative integer');
  const since = Number(raw);
  const db = c.env.DB;
  const meta = await db.prepare(`SELECT value FROM reference_meta WHERE key = 'version'`).first<{ value: string }>();
  const version = meta ? Number(meta.value) : 0;
  if (since >= version) return c.json({ version });

  const muscles = await db
    .prepare(`SELECT * FROM muscles WHERE ref_version > ? ORDER BY id`)
    .bind(since)
    .all<Record<string, unknown>>();
  const exercises = await db
    .prepare(`SELECT * FROM exercises WHERE user_id IS NULL AND ref_version > ? ORDER BY id`)
    .bind(since)
    .all<Record<string, unknown>>();
  return c.json({
    version,
    muscles: muscles.results.map((m) => ({ ...m, musclemap_ids: JSON.parse(m.musclemap_ids as string) as string[] })),
    exercises: exercises.results.map((e) => decodeRow(SYNC_TABLES.exercises!, e)),
    ...(await loadSkillReference(db, since)),
    // M9: AFCD reference foods only (cached OFF/USDA rows and custom foods never ship here).
    foods: await referenceFoodsSince(db, since),
  });
});
