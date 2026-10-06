import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { readJson } from '../lib/http';
import { resolveEquipmentProfile } from '../profiles/service';
import { ValidatePlanRequest } from '../shared/plans';
import { validatePlanForUser } from './validation-service';

export const planRoutes = new Hono<AppEnv>();
planRoutes.use('*', requireUser);

planRoutes.post('/validate', async (c) => {
  const body = await readJson(c, ValidatePlanRequest);
  const userId = c.get('userId');
  const profile = body.equipment_profile_id ? await resolveEquipmentProfile(c.env.DB, userId, body.equipment_profile_id) : null;
  const { warnings } = await validatePlanForUser(c.env.DB, userId, { date: body.date, doc: body.doc, profile, startTime: body.start_time ?? null }, Date.now());
  return c.json({ warnings });
});
