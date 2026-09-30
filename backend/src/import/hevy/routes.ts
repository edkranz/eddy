import { Hono } from 'hono';
import { z } from 'zod';
import { requireUser } from '../../auth/middleware';
import type { AppEnv } from '../../env';
import { badRequest } from '../../lib/errors';
import { readJson } from '../../lib/http';
import { commitHevyImport, previewHevyImport } from './service';

const MAX_CSV_BYTES = 20 * 1024 * 1024;
const CommitBody = z.object({
  import_id: z.string().min(1),
  mappings: z.record(z.string(), z.string().min(1)).default({}),
});

export const hevyImportRoutes = new Hono<AppEnv>();
hevyImportRoutes.use('*', requireUser);

/** Body: the raw workout_data.csv (Content-Type text/csv). */
hevyImportRoutes.post('/preview', async (c) => {
  const csv = await c.req.text();
  if (csv.trim() === '') throw badRequest('Body must be the Hevy CSV export');
  if (csv.length > MAX_CSV_BYTES) throw badRequest('CSV is larger than 20 MB');
  return c.json(await previewHevyImport(c.env.DB, c.var.userId, csv));
});

hevyImportRoutes.post('/commit', async (c) => {
  const body = await readJson(c, CommitBody);
  return c.json(await commitHevyImport(c.env.DB, c.var.userId, body.import_id, body.mappings));
});
