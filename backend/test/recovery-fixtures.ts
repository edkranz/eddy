// Row builders for M3 integration tests. Insert straight into local D1 (bypassing sync).
import { env } from 'cloudflare:test';

export const hoursAgo = (h: number, now: number = Date.now()): string =>
  new Date(now - h * 3_600_000).toISOString();

export async function insertExercise(
  userId: string, id: string, muscles: { muscle_id: string; role: 'primary' | 'secondary' }[],
): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO exercises (id, user_id, name, source, category, equipment, mechanic, instructions, tracking_type,
       bw_factor, eccentric_heavy, straight_arm, muscles, media, aliases, created_at, updated_at, server_seq)
     VALUES (?, ?, ?, 'custom', 'strength', '["barbell"]', 'compound', '[]', 'weight_reps',
       NULL, 0, 0, ?, '[]', '[]', ?, ?, 1)`,
  ).bind(id, userId, id, JSON.stringify(muscles), now, now).run();
}

export interface TestSet {
  weightKg?: number; reps?: number; rir?: number | null; type?: string;
  completedAt?: string | null; // undefined → the workout's startedAt; null → NULL
  deleted?: boolean;
}

export async function insertWorkout(
  userId: string,
  w: { startedAt: string; exerciseId: string; sets: TestSet[]; source?: string; routineId?: string; plannedWorkoutId?: string },
): Promise<string> {
  const now = new Date().toISOString();
  const workoutId = crypto.randomUUID();
  const wexId = crypto.randomUUID();
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO workouts (id, name, started_at, ended_at, routine_id, planned_workout_id, source, user_id, created_at, updated_at, server_seq)
       VALUES (?, 'Test', ?, ?, ?, ?, ?, ?, ?, ?, 1)`,
    ).bind(workoutId, w.startedAt, w.startedAt, w.routineId ?? null, w.plannedWorkoutId ?? null, w.source ?? 'app', userId, now, now),
    env.DB.prepare(
      `INSERT INTO workout_exercises (id, workout_id, exercise_id, sort, user_id, created_at, updated_at, server_seq)
       VALUES (?, ?, ?, 0, ?, ?, ?, 1)`,
    ).bind(wexId, workoutId, w.exerciseId, userId, now, now),
    ...w.sets.map((s, i) =>
      env.DB.prepare(
        `INSERT INTO sets (id, workout_exercise_id, sort, type, weight_kg, reps, rir, completed_at,
           user_id, created_at, updated_at, deleted_at, server_seq)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1)`,
      ).bind(
        crypto.randomUUID(), wexId, i, s.type ?? 'normal', s.weightKg ?? null, s.reps ?? null, s.rir ?? null,
        s.completedAt === undefined ? w.startedAt : s.completedAt, userId, now, now, s.deleted ? now : null,
      )),
  ]);
  return workoutId;
}

/** A planned_workouts row for the engine loader tests: `doc` is stored as given (a run or rest plan has no template doc). */
export async function insertPlan(userId: string, id: string, doc: unknown, kind: 'strength' | 'run' | 'rest' = 'strength'): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO planned_workouts (id, date, name, status, created_by, doc, kind, user_id, created_at, updated_at, server_seq)
     VALUES (?, '2026-10-01', 'Test plan', 'started', 'claude', ?, ?, ?, ?, ?, 1)`,
  ).bind(id, JSON.stringify(doc), kind, userId, now, now).run();
}

export async function insertOverride(
  userId: string, muscleId: string,
  v: { tau_h?: number | null; capacity_c?: number | null; weekly_target_min?: number | null; weekly_target_max?: number | null },
  updatedAt: string = new Date().toISOString(),
): Promise<void> {
  await env.DB.prepare(
    `INSERT INTO user_muscle_overrides (id, muscle_id, tau_h, capacity_c, weekly_target_min, weekly_target_max,
       user_id, created_at, updated_at, deleted_at, server_seq)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, 1)`,
  ).bind(crypto.randomUUID(), muscleId, v.tau_h ?? null, v.capacity_c ?? null, v.weekly_target_min ?? null,
    v.weekly_target_max ?? null, userId, updatedAt, updatedAt).run();
}

export async function insertBodyweight(userId: string, kg: number, at: string): Promise<void> {
  await env.DB.prepare(
    `INSERT INTO body_measurements (id, kind, value, unit, source, at, user_id, created_at, updated_at, server_seq)
     VALUES (?, 'weight', ?, 'kg', 'manual', ?, ?, ?, ?, 1)`,
  ).bind(crypto.randomUUID(), kg, at, userId, at, at).run();
}

export async function insertRoutine(userId: string, id: string, doc: unknown): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO routines (id, folder_id, name, notes, doc, sort, user_id, created_at, updated_at, server_seq)
     VALUES (?, NULL, 'Test routine', NULL, ?, 0, ?, ?, ?, 1)`,
  ).bind(id, JSON.stringify(doc), userId, now, now).run();
}
