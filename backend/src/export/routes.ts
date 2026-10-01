import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { localDate, nowIso } from '../lib/time';
import { buildWorkoutsCsv, type ExportRow } from './csv';

const DEFAULT_TIMEZONE = 'Australia/Sydney';

export const exportRoutes = new Hono<AppEnv>();
exportRoutes.use('*', requireUser);

exportRoutes.get('/workouts.csv', async (c) => {
  const userId = c.get('userId');
  const settings = await c.env.DB.prepare('SELECT timezone FROM user_settings WHERE id = ?1').bind(userId).first<{ timezone: string }>();
  const timezone = settings?.timezone ?? DEFAULT_TIMEZONE;
  const { results } = await c.env.DB.prepare(
    `SELECT w.id AS workout_id, w.name AS title, w.started_at, w.ended_at, w.notes,
            we.id AS workout_exercise_id, COALESCE(e.name, we.exercise_id) AS exercise_title,
            we.superset, we.notes AS exercise_notes,
            s.type AS set_type, s.side, s.weight_kg, s.added_kg, s.assist_kg, s.reps, s.hold_s,
            s.duration_s, s.distance_m, s.rir, s.rir_estimated
     FROM workouts w
     JOIN workout_exercises we ON we.workout_id = w.id AND we.user_id = w.user_id AND we.deleted_at IS NULL
     JOIN sets s ON s.workout_exercise_id = we.id AND s.user_id = w.user_id AND s.deleted_at IS NULL
     LEFT JOIN exercises e ON e.id = we.exercise_id AND (e.user_id IS NULL OR e.user_id = w.user_id)
     WHERE w.user_id = ?1 AND w.deleted_at IS NULL
     ORDER BY w.started_at DESC, w.id, we.sort, s.sort`,
  ).bind(userId).all<ExportRow>();

  const filename = `eddy-workouts-${localDate(nowIso(), timezone)}.csv`;
  return new Response(buildWorkoutsCsv(results, timezone), {
    headers: {
      'content-type': 'text/csv; charset=utf-8',
      'content-disposition': `attachment; filename="${filename}"`,
      'cache-control': 'no-store',
    },
  });
});
