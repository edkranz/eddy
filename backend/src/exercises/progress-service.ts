import { ApiError } from '../lib/errors';
import type { SetType, TrackingType } from '../engine/e1rm';
import { computeProgress, type ProgressResult } from './progress';
import { suggestExercises } from './suggest';

export interface ExerciseProgressResponse extends ProgressResult {
  exercise_id: string;
  tracking_type: TrackingType;
}

const DEFAULT_TIMEZONE = 'Australia/Sydney';
const LB_TO_KG = 0.45359237;

interface SetRow {
  set_id: string;
  workout_id: string;
  started_at: string;
  type: SetType;
  weight_kg: number | null;
  added_kg: number | null;
  assist_kg: number | null;
  reps: number | null;
  hold_s: number | null;
  rir: number | null;
}

export async function getExerciseProgress(db: D1Database, userId: string, exerciseId: string): Promise<ExerciseProgressResponse> {
  const exercise = await db
    .prepare(
      `SELECT id, tracking_type, bw_factor FROM exercises
       WHERE id = ?1 AND (user_id IS NULL OR user_id = ?2) AND deleted_at IS NULL`,
    )
    .bind(exerciseId, userId)
    .first<{ id: string; tracking_type: TrackingType; bw_factor: number | null }>();

  if (!exercise) {
    const { results } = await db
      .prepare(`SELECT id, name FROM exercises WHERE (user_id IS NULL OR user_id = ?1) AND deleted_at IS NULL`)
      .bind(userId)
      .all<{ id: string; name: string }>();
    const suggestions = suggestExercises(results, exerciseId, 3).map((e) => ({ exercise_id: e.id, name: e.name }));
    throw new ApiError(404, 'not_found', `exercise '${exerciseId}' not found`, { suggestions });
  }

  const [settings, weights, sets] = await db.batch([
    db.prepare(`SELECT timezone FROM user_settings WHERE id = ?1`).bind(userId),
    db.prepare(
      `SELECT value, unit, at FROM body_measurements
       WHERE user_id = ?1 AND kind = 'weight' AND deleted_at IS NULL ORDER BY at`,
    ).bind(userId),
    db.prepare(
      `SELECT s.id AS set_id, w.id AS workout_id, w.started_at, s.type, s.weight_kg, s.added_kg, s.assist_kg,
              s.reps, s.hold_s, s.rir
       FROM sets s
       JOIN workout_exercises we ON we.id = s.workout_exercise_id AND we.user_id = s.user_id
       JOIN workouts w ON w.id = we.workout_id AND w.user_id = s.user_id
       WHERE s.user_id = ?1 AND we.exercise_id = ?2 AND we.exclude_from_trends = 0
         AND s.deleted_at IS NULL AND we.deleted_at IS NULL AND w.deleted_at IS NULL
       ORDER BY w.started_at, we.sort, s.sort`,
    ).bind(userId, exerciseId),
  ]);

  const timezone = (settings?.results[0] as { timezone?: string } | undefined)?.timezone ?? DEFAULT_TIMEZONE;
  const bodyweights = ((weights?.results ?? []) as { value: number; unit: string; at: string }[]).map((w) => ({
    at: Date.parse(w.at),
    kg: w.unit === 'lb' ? w.value * LB_TO_KG : w.value,
  }));
  const rows = (sets?.results ?? []) as SetRow[];

  const result = computeProgress({
    trackingType: exercise.tracking_type,
    bwFactor: exercise.bw_factor,
    timezone,
    bodyweights,
    sets: rows.map((r) => ({
      setId: r.set_id, workoutId: r.workout_id, startedAt: r.started_at, type: r.type,
      weightKg: r.weight_kg, addedKg: r.added_kg, assistKg: r.assist_kg, reps: r.reps, holdS: r.hold_s, rir: r.rir,
    })),
  });

  return { exercise_id: exercise.id, tracking_type: exercise.tracking_type, ...result };
}
