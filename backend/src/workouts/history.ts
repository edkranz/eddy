import { loadCatalog } from '../exercises/catalog';
import { requireExercise } from '../exercises/resolve';
import { ApiError } from '../lib/errors';
import { addDays, daysBetween, zonedDateTimeToEpoch } from '../lib/zoned';
import { loadPlanSettings } from '../plans/settings';
import { TemplateDoc } from '../shared/template-doc';
import { athleteNotes, omitNulls, summarizeHistory, type PlanItemNotes, type SummaryWorkout } from './history-summary';

export const MAX_HISTORY_DAYS = 92;

export interface HistorySet {
  id: string; type: string; side: string | null; weight_kg: number | null; added_kg: number | null; assist_kg: number | null;
  reps: number | null; hold_s: number | null; duration_s: number | null; distance_m: number | null;
  rir: number | null; rir_estimated: boolean; completed_at: string | null;
}
export interface HistoryExercise { workout_exercise_id: string; exercise_id: string; name: string; superset: string | null; notes: string | null;
  /** The plan or routine item's cue the app copied at start; never the athlete's own words (that is `notes`). */
  plan_notes: string | null;
  /** true: the athlete left this entry out of progress, e1RM, PRs and next targets (set_trend_exclusion). */
  excluded: boolean; sets: HistorySet[] }
export interface HistoryWorkout {
  id: string; name: string; started_at: string; ended_at: string | null; source: string; routine_id: string | null;
  planned_workout_id: string | null; equipment_profile_id: string | null; notes: string | null; exercises: HistoryExercise[];
}

type SetRow = Omit<HistorySet, 'rir_estimated'> & { workout_exercise_id: string; rir_estimated: number };
type WexRow = { id: string; workout_id: string; exercise_id: string; superset: string | null; notes: string | null; plan_notes: string | null; exclude_from_trends: number };

export async function getWorkoutHistory(
  db: D1Database, userId: string, q: { from: string; to: string; exerciseId?: string },
): Promise<{ from: string; to: string; timezone: string; workouts: HistoryWorkout[] }> {
  const span = daysBetween(q.from, q.to);
  if (span < 0) throw new ApiError(400, 'bad_request', `'to' (${q.to}) is before 'from' (${q.from})`);
  if (span >= MAX_HISTORY_DAYS) throw new ApiError(400, 'bad_request', `date range too large: at most ${MAX_HISTORY_DAYS} days; split the request`);
  const catalog = await loadCatalog(db, userId);
  if (q.exerciseId) requireExercise(q.exerciseId, catalog);
  const { timezone } = await loadPlanSettings(db, userId);
  const start = new Date(zonedDateTimeToEpoch(q.from, '00:00', timezone)).toISOString();
  const end = new Date(zonedDateTimeToEpoch(addDays(q.to, 1), '00:00', timezone)).toISOString();

  const workouts = (
    await db.prepare(`SELECT id, name, started_at, ended_at, source, routine_id, planned_workout_id, equipment_profile_id, notes
                      FROM workouts WHERE user_id = ? AND deleted_at IS NULL AND started_at >= ? AND started_at < ? ORDER BY started_at`)
      .bind(userId, start, end).all<Omit<HistoryWorkout, 'exercises'>>()
  ).results;
  const wexes = (
    await db.prepare(`SELECT we.id, we.workout_id, we.exercise_id, we.superset, we.notes, we.plan_notes, we.exclude_from_trends FROM workout_exercises we
                      JOIN workouts w ON w.id = we.workout_id AND w.user_id = we.user_id
                      WHERE w.user_id = ? AND w.deleted_at IS NULL AND we.deleted_at IS NULL AND w.started_at >= ? AND w.started_at < ?
                      ORDER BY we.sort`)
      .bind(userId, start, end).all<WexRow>()
  ).results;
  const sets = (
    await db.prepare(`SELECT s.id, s.workout_exercise_id, s.type, s.side, s.weight_kg, s.added_kg, s.assist_kg, s.reps, s.hold_s, s.duration_s,
                             s.distance_m, s.rir, s.rir_estimated, s.completed_at
                      FROM sets s
                      JOIN workout_exercises we ON we.id = s.workout_exercise_id AND we.user_id = s.user_id
                      JOIN workouts w ON w.id = we.workout_id AND w.user_id = s.user_id
                      WHERE w.user_id = ? AND w.deleted_at IS NULL AND we.deleted_at IS NULL AND s.deleted_at IS NULL
                        AND w.started_at >= ? AND w.started_at < ? ORDER BY s.sort, s.created_at`)
      .bind(userId, start, end).all<SetRow>()
  ).results;

  const setsByWex = new Map<string, HistorySet[]>();
  for (const { workout_exercise_id, rir_estimated, ...s } of sets) {
    const list = setsByWex.get(workout_exercise_id) ?? [];
    list.push({ ...s, rir_estimated: Boolean(rir_estimated) });
    setsByWex.set(workout_exercise_id, list);
  }
  const exByWorkout = new Map<string, HistoryExercise[]>();
  for (const we of wexes) {
    if (q.exerciseId && we.exercise_id !== q.exerciseId) continue;
    const list = exByWorkout.get(we.workout_id) ?? [];
    list.push({
      workout_exercise_id: we.id, exercise_id: we.exercise_id, name: catalog.get(we.exercise_id)?.name ?? we.exercise_id,
      superset: we.superset, notes: we.notes, plan_notes: we.plan_notes, excluded: we.exclude_from_trends === 1, sets: setsByWex.get(we.id) ?? [],
    });
    exByWorkout.set(we.workout_id, list);
  }
  const out = workouts
    .map((w) => ({ ...w, exercises: exByWorkout.get(w.id) ?? [] }))
    .filter((w) => !q.exerciseId || w.exercises.length > 0);
  return { from: q.from, to: q.to, timezone, workouts: out };
}

export type HistoryFormat = 'summary' | 'full';

/** Per linked plan: its items' notes by exercise_id, from one query over the plans the workouts point at. */
export async function loadPlanItemNotes(db: D1Database, userId: string, workouts: HistoryWorkout[]): Promise<PlanItemNotes> {
  const ids = [...new Set(workouts.map((w) => w.planned_workout_id).filter((id): id is string => id !== null))];
  const out: PlanItemNotes = new Map();
  for (let i = 0; i < ids.length; i += 90) {
    const chunk = ids.slice(i, i + 90);
    const rows = (await db.prepare(`SELECT id, doc FROM planned_workouts WHERE user_id = ? AND id IN (${chunk.map(() => '?').join(',')})`)
      .bind(userId, ...chunk).all<{ id: string; doc: string }>()).results;
    for (const row of rows) {
      let raw: unknown;
      try { raw = JSON.parse(row.doc); } catch { continue; }
      const doc = TemplateDoc.safeParse(raw); // run and rest plans carry no item notes
      if (!doc.success) continue;
      const byExercise = new Map<string, string>();
      for (const block of doc.data.blocks) for (const item of block.items) if (item.notes?.trim() && !byExercise.has(item.exercise_id)) byExercise.set(item.exercise_id, item.notes);
      if (byExercise.size > 0) out.set(row.id, byExercise);
    }
  }
  return out;
}

/** What get_workout_history returns: the compact summary by default, or the full rows with null fields left out. */
export async function getWorkoutHistoryView(
  db: D1Database, userId: string, q: { from: string; to: string; exerciseId?: string; format?: HistoryFormat },
): Promise<{ from: string; to: string; timezone: string; workouts: SummaryWorkout[] | HistoryWorkout[] }> {
  const history = await getWorkoutHistory(db, userId, q);
  const planNotes = await loadPlanItemNotes(db, userId, history.workouts);
  if ((q.format ?? 'summary') === 'summary') {
    return { ...history, workouts: summarizeHistory(history.workouts, planNotes, history.timezone) };
  }
  const workouts = history.workouts.map((w) => ({
    ...w, exercises: w.exercises.map((e) => ({ ...e, notes: athleteNotes(w, e, planNotes) })),
  }));
  return omitNulls({ ...history, workouts });
}
