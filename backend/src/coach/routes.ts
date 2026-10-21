import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { loadPreferences } from '../settings/preferences';
import { listLimitations } from './limitations';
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
    listLimitations(c.env.DB, userId, { includeResolved: false }),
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
