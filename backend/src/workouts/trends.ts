import { z } from 'zod';
import { liveRowsWhere, MAX_SYNCED_WRITES, writeSyncedRows, type WireRow } from '../db/server-write';
import { loadCatalog } from '../exercises/catalog';
import { requireExercise } from '../exercises/resolve';
import { ApiError } from '../lib/errors';
import { addDays, daysBetween, zonedDateTimeToEpoch } from '../lib/zoned';
import { loadPlanSettings } from '../plans/settings';
import { LocalDate } from '../shared/plans';

/**
 * Exclude from trends (#41 - Exclude from trends): an exercise entry the athlete leaves out of progress, e1RM, PRs and
 * next targets. Its sets still count toward recovery and weekly volume, because the body did the work.
 * `workout_exercises.exclude_from_trends` is a synced column, so every change goes through `writeSyncedRows`.
 */

export const MAX_TREND_EXCLUSION_IDS = 200;

export const SetTrendExclusionInput = z.object({
  workout_exercise_ids: z.array(z.string().min(1)).min(1).max(MAX_TREND_EXCLUSION_IDS).optional()
    .describe('workout_exercise_id values from get_workout_history'),
  exercise_id: z.string().min(1).optional().describe('Every logged entry of this exercise (catalogue or custom id), optionally within from..to'),
  from: LocalDate.optional().describe('With exercise_id: first local date, inclusive (omit for no lower bound)'),
  to: LocalDate.optional().describe('With exercise_id: last local date, inclusive (omit for no upper bound)'),
  exclude: z.boolean().describe('true leaves the entries out of trends; false counts them again'),
});
export type SetTrendExclusionInput = z.infer<typeof SetTrendExclusionInput>;

const bad = (message: string) => new ApiError(400, 'bad_request', message);

async function entriesForExercise(
  db: D1Database, userId: string, input: { exercise_id: string; from?: string; to?: string },
): Promise<WireRow[]> {
  const { timezone } = await loadPlanSettings(db, userId);
  const clauses: string[] = [];
  const binds: unknown[] = [userId, input.exercise_id];
  if (input.from) {
    clauses.push('AND w.started_at >= ?');
    binds.push(new Date(zonedDateTimeToEpoch(input.from, '00:00', timezone)).toISOString());
  }
  if (input.to) {
    clauses.push('AND w.started_at < ?');
    binds.push(new Date(zonedDateTimeToEpoch(addDays(input.to, 1), '00:00', timezone)).toISOString());
  }
  const { results } = await db
    .prepare(`SELECT we.id FROM workout_exercises we
              JOIN workouts w ON w.id = we.workout_id AND w.user_id = we.user_id
              WHERE we.user_id = ? AND we.exercise_id = ? AND we.deleted_at IS NULL AND w.deleted_at IS NULL ${clauses.join(' ')}`)
    .bind(...binds)
    .all<{ id: string }>();
  return liveRowsWhere(db, userId, 'workout_exercises', 'id', results.map((r) => r.id));
}

/**
 * Sets or clears the flag on the entries named by id, or on every entry of `exercise_id` in the user's-zone date range.
 * Entries already in the requested state are left alone (no sync change), so `updated` counts rows that changed.
 */
export async function setTrendExclusion(
  db: D1Database, userId: string, input: SetTrendExclusionInput, _now: number,
): Promise<{ updated: number }> {
  const ids = input.workout_exercise_ids;
  if (ids === undefined && input.exercise_id === undefined) {
    throw bad('pass workout_exercise_ids or exercise_id (with an optional from/to date range)');
  }
  if (ids !== undefined && input.exercise_id !== undefined) throw bad('pass either workout_exercise_ids or exercise_id, not both');
  if (ids !== undefined && (input.from !== undefined || input.to !== undefined)) {
    throw bad('from and to only apply together with exercise_id');
  }
  if (input.from !== undefined && input.to !== undefined && daysBetween(input.from, input.to) < 0) {
    throw bad(`'to' (${input.to}) is before 'from' (${input.from})`);
  }

  let rows: WireRow[];
  if (ids !== undefined) {
    const unique = [...new Set(ids)];
    rows = await liveRowsWhere(db, userId, 'workout_exercises', 'id', unique);
    const found = new Set(rows.map((r) => r.id));
    const missing = unique.filter((id) => !found.has(id));
    if (missing.length > 0) {
      throw new ApiError(404, 'not_found',
        `workout_exercise_id ${missing.map((m) => `'${m}'`).join(', ')} not found; call get_workout_history(from, to) to list workout_exercise_id values`);
    }
  } else {
    requireExercise(input.exercise_id!, await loadCatalog(db, userId));
    rows = await entriesForExercise(db, userId, { exercise_id: input.exercise_id!, from: input.from, to: input.to });
  }

  const changed = rows.filter((r) => Boolean(r.exclude_from_trends) !== input.exclude);
  for (let i = 0; i < changed.length; i += MAX_SYNCED_WRITES) {
    await writeSyncedRows(db, userId,
      changed.slice(i, i + MAX_SYNCED_WRITES).map((row) => ({ table: 'workout_exercises', row: { ...row, exclude_from_trends: input.exclude } })));
  }
  return { updated: changed.length };
}
