import { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import { z } from 'zod';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { ApiError, badRequest } from '../lib/errors';
import { readJson, readJsonWith } from '../lib/http';
import { deleteAccount } from './delete';
import { decodeCursor, exportHead, exportPage, parseContract } from './export';
import { runImportFollowups } from './followups';
import { MAX_IMPORT_BYTES } from './format';
import { importDocument, parseImportDocument } from './import';

/**
 * The signed-in user's account (Settings › Account in the app; docs/export-format.md). Not exposed as MCP tools:
 * deleting, exporting and importing everything are app-only actions.
 *
 *   DELETE /v1/account                 { "confirm": "DELETE" } → 200 AccountDeletion. Permanent.
 *   GET    /v1/account/export          → the document header and the first page cursor (account/export.ts); ?contract=N
 *   GET    /v1/account/export?cursor=… → one page of rows and the next cursor
 *   POST   /v1/account/import          one part of an export document (format.ts limits) → 200 ImportSummary
 *   POST   /v1/account/import/finish   → 200 { done }: works through what the import left for later; call until done
 */
export const accountRoutes = new Hono<AppEnv>();
accountRoutes.use('*', requireUser);
// The account's data and the deletion's answer: never stored by a cache on the way.
accountRoutes.use('*', async (c, next) => {
  await next();
  c.res.headers.set('Cache-Control', 'no-store');
});

const DeleteBody = z.object({ confirm: z.literal('DELETE') });

accountRoutes.delete('/', async (c) => {
  await readJson(c, DeleteBody).catch(() => {
    throw badRequest('To delete the account, send {"confirm":"DELETE"}');
  });
  return c.json(await deleteAccount(c.env, c.get('userId')));
});

accountRoutes.get('/export', async (c) => {
  const cursor = c.req.query('cursor');
  const userId = c.get('userId');
  // Built as text so the payload is the last key: the app copies `document` and `rows` into its file as sent.
  const body = cursor === undefined
    ? await exportHead(c.env.DB, userId, parseContract(c.req.query('contract'))).then((h) => `{"document":${JSON.stringify(h.document)},"next":${JSON.stringify(h.next)}}`)
    : await exportPage(c.env.DB, userId, decodeCursor(cursor))
      .then((p) => `{"section":${JSON.stringify(p.section)},"rows":${JSON.stringify(p.rows)},"next":${JSON.stringify(p.next)}}`);
  return c.body(body, 200, { 'content-type': 'application/json; charset=utf-8' });
});

accountRoutes.post(
  '/import',
  bodyLimit({
    maxSize: MAX_IMPORT_BYTES,
    onError: () => {
      throw new ApiError(413, 'too_large', `The import part is over ${MAX_IMPORT_BYTES / 1024 / 1024} MB; send the file in smaller parts`);
    },
  }),
  async (c) => {
    const doc = await readJsonWith(c, parseImportDocument);
    return c.json(await importDocument(c.env.DB, c.get('userId'), doc));
  },
);

accountRoutes.post('/import/finish', async (c) => {
  const { done } = await runImportFollowups(c.env.DB, c.get('userId'));
  return c.json({ done });
});
