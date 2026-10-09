import { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import { z } from 'zod';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { ApiError, badRequest } from '../lib/errors';
import { readJson } from '../lib/http';
import { nowIso } from '../lib/time';
import { deleteAccount } from './delete';
import { exportDocument, loadExportUser, streamOf } from './export';
import { importDocument, MAX_IMPORT_BYTES, parseImportDocument } from './import';

/**
 * The signed-in user's account (Settings › Account in the app). Not exposed as MCP tools: deleting, exporting and
 * importing everything are app-only actions.
 *
 *   DELETE /v1/account         { "confirm": "DELETE" } → 200 AccountDeletion. Permanent.
 *   GET    /v1/account/export  → the export document (docs/export-format.md), streamed, as an attachment
 *   POST   /v1/account/import  an export document (≤ MAX_IMPORT_ROWS rows, ≤ 8 MB) → 200 ImportSummary
 */
export const accountRoutes = new Hono<AppEnv>();
accountRoutes.use('*', requireUser);

const DeleteBody = z.object({ confirm: z.literal('DELETE') });

accountRoutes.delete('/', async (c) => {
  await readJson(c, DeleteBody).catch(() => {
    throw badRequest('To delete the account, send {"confirm":"DELETE"}');
  });
  const userId = c.get('userId');
  c.header('Cache-Control', 'no-store');
  return c.json(await deleteAccount(c.env, userId));
});

accountRoutes.get('/export', async (c) => {
  const user = await loadExportUser(c.env.DB, c.get('userId'));
  const exportedAt = nowIso();
  const filename = `eddy-export-${exportedAt.slice(0, 10)}.json`;
  return new Response(streamOf(exportDocument(c.env.DB, user, exportedAt)), {
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'content-disposition': `attachment; filename="${filename}"`,
      'cache-control': 'no-store',
    },
  });
});

accountRoutes.post(
  '/import',
  bodyLimit({
    maxSize: MAX_IMPORT_BYTES,
    onError: () => {
      throw new ApiError(413, 'too_large', `The import file is over ${MAX_IMPORT_BYTES / 1024 / 1024} MB; send it in parts`);
    },
  }),
  async (c) => {
    let raw: unknown;
    try {
      raw = await c.req.json();
    } catch {
      throw badRequest('Body must be valid JSON');
    }
    const doc = parseImportDocument(raw);
    c.header('Cache-Control', 'no-store');
    return c.json(await importDocument(c.env.DB, c.get('userId'), doc));
  },
);
