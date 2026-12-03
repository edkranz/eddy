import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { loadPreferences } from '../settings/preferences';
import { z } from 'zod';
import { ApiError } from '../lib/errors';
import { LIMITATION_STATUSES } from '../shared/coach';
import { listLimitationsWithCheckIn, upsertLimitation } from './limitations';
import { getWeeklySchedule } from './schedule';
import { listOpenCoachTasks } from './tasks';
import { todayLocal } from './today';

export const coachRoutes = new Hono<AppEnv>();
coachRoutes.use('*', requireUser);

/**
 * GET /v1/coach → the coach's records for the app, read-only there (#40 - Limitations and coach tasks): the weekly
 * schedule, the limitations that are not resolved, the open coach tasks (each with `due`) and coach_notes (null when
 * none). Computed per request; never cached.
 */
coachRoutes.get('/', async (c) => {
  const userId = c.get('userId');
  const [weeklySchedule, limitations, tasks, preferences] = await Promise.all([
    getWeeklySchedule(c.env.DB, userId),
    listLimitationsWithCheckIn(c.env.DB, userId, Date.now()),
    todayLocal(c.env.DB, userId, Date.now()).then((today) => listOpenCoachTasks(c.env.DB, userId, today)),
    loadPreferences(c.env.DB, userId),
  ]);
  c.header('Cache-Control', 'no-store');
  return c.json({
    weekly_schedule: weeklySchedule,
    limitations,
    coach_tasks: tasks,
    coach_notes: typeof preferences.coach_notes === 'string' ? preferences.coach_notes : null,
  });
});

const CheckIn = z.object({ status: z.enum(LIMITATION_STATUSES) });

/**
 * POST /v1/coach/limitations/:id/check-in {status} → the athlete's answer to "how is it going?": keeps the limitation
 * `active`, eases it to `watch` or marks it `resolved`. Either way it counts as updated, so the next check-in is a
 * week away. 404 for a limitation that is not this account's.
 */
coachRoutes.post('/limitations/:id/check-in', async (c) => {
  const parsed = CheckIn.safeParse(await c.req.json().catch(() => null));
  if (!parsed.success) throw new ApiError(400, 'bad_request', `status must be one of ${LIMITATION_STATUSES.join(', ')}`);
  const limitation = await upsertLimitation(c.env.DB, c.get('userId'), { id: c.req.param('id'), status: parsed.data.status }, Date.now());
  c.header('Cache-Control', 'no-store');
  return c.json({ limitation });
});
