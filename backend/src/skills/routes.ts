import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { getSkillProgress } from './service';

export const skillRoutes = new Hono<AppEnv>();
skillRoutes.use('*', requireUser);

skillRoutes.get('/:id/progress', async (c) =>
  c.json(await getSkillProgress(c.env.DB, c.get('userId'), c.req.param('id'), Date.now())),
);
