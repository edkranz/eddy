import { Hono } from 'hono';
import { z } from 'zod';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { readJson } from '../lib/http';
import { createApiKey, listApiKeys, revokeApiKey } from './service';

const CreateApiKeyBody = z.object({ name: z.string() });

export const apiKeyRoutes = new Hono<AppEnv>();
apiKeyRoutes.use('*', requireUser);

apiKeyRoutes.get('/', async (c) => {
  c.header('Cache-Control', 'no-store');
  return c.json({ api_keys: await listApiKeys(c.env.DB, c.get('userId')) });
});

/** The plaintext key is in this response only; it is never stored or returned again. */
apiKeyRoutes.post('/', async (c) => {
  const body = await readJson(c, CreateApiKeyBody);
  c.header('Cache-Control', 'no-store');
  return c.json(await createApiKey(c.env.DB, c.get('userId'), body.name), 201);
});

apiKeyRoutes.delete('/:id', async (c) => {
  await revokeApiKey(c.env.DB, c.get('userId'), c.req.param('id'));
  return c.body(null, 204);
});
