/** Direct D1 inserts for history tests. Rows get server_seq 0; these tests never sync them. */
const NOW = '2026-09-30T00:00:00.000Z';

interface DbEnv { DB: D1Database }

export interface SeedSet {
  id: string;
  type?: 'warmup' | 'normal' | 'drop' | 'failure' | 'negative';
  side?: 'left' | 'right' | null;
  weight_kg?: number | null;
  added_kg?: number | null;
  assist_kg?: number | null;
  reps?: number | null;
  hold_s?: number | null;
  duration_s?: number | null;
  distance_m?: number | null;
  rir?: number | null;
  rir_estimated?: 0 | 1;
  deleted_at?: string | null;
}

export interface SeedWorkoutExercise {
  id: string;
  exercise_id: string;
  superset?: string | null;
  notes?: string | null;
  deleted_at?: string | null;
  sets: SeedSet[];
}

export interface SeedWorkout {
  id: string;
  name: string;
  started_at: string;
  ended_at?: string | null;
  notes?: string | null;
  deleted_at?: string | null;
  exercises: SeedWorkoutExercise[];
}

export interface SeedExercise {
  id: string;
  user_id: string | null;
  name: string;
  tracking_type: string;
  bw_factor?: number | null;
  category?: string;
}

export async function seedExercise(env: DbEnv, ex: SeedExercise): Promise<void> {
  await env.DB.prepare(
    `INSERT OR REPLACE INTO exercises (id, user_id, name, source, category, equipment, mechanic, force, level, instructions,
       tracking_type, bw_factor, eccentric_heavy, straight_arm, muscles, media, aliases, ref_version,
       created_at, updated_at, deleted_at, server_seq)
     VALUES (?1, ?2, ?3, ?4, ?5, '[]', NULL, NULL, NULL, '[]', ?6, ?7, 0, 0, '[]', '[]', '[]', NULL, ?8, ?8, NULL, 0)`,
  )
    .bind(ex.id, ex.user_id, ex.name, ex.user_id ? 'custom' : 'curated', ex.category ?? 'strength',
      ex.tracking_type, ex.bw_factor ?? null, NOW)
    .run();
}

export async function seedWorkout(env: DbEnv, userId: string, w: SeedWorkout): Promise<void> {
  const stmts: D1PreparedStatement[] = [
    env.DB.prepare(
      `INSERT INTO workouts (id, name, started_at, ended_at, routine_id, planned_workout_id, equipment_profile_id,
         source, notes, external_ref, user_id, created_at, updated_at, deleted_at, server_seq)
       VALUES (?1, ?2, ?3, ?4, NULL, NULL, NULL, 'app', ?5, NULL, ?6, ?7, ?7, ?8, 0)`,
    ).bind(w.id, w.name, w.started_at, w.ended_at ?? w.started_at, w.notes ?? null, userId, NOW, w.deleted_at ?? null),
  ];
  w.exercises.forEach((we, i) => {
    stmts.push(
      env.DB.prepare(
        `INSERT INTO workout_exercises (id, workout_id, exercise_id, sort, superset, notes,
           user_id, created_at, updated_at, deleted_at, server_seq)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?8, ?9, 0)`,
      ).bind(we.id, w.id, we.exercise_id, i, we.superset ?? null, we.notes ?? null, userId, NOW, we.deleted_at ?? null),
    );
    we.sets.forEach((s, j) => {
      stmts.push(
        env.DB.prepare(
          `INSERT INTO sets (id, workout_exercise_id, sort, type, side, weight_kg, added_kg, assist_kg, reps, hold_s,
             duration_s, distance_m, rir, rir_estimated, completed_at, is_max_test,
             user_id, created_at, updated_at, deleted_at, server_seq)
           VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, NULL, 0, ?15, ?16, ?16, ?17, 0)`,
        ).bind(
          s.id, we.id, j, s.type ?? 'normal', s.side ?? null, s.weight_kg ?? null, s.added_kg ?? null,
          s.assist_kg ?? null, s.reps ?? null, s.hold_s ?? null, s.duration_s ?? null, s.distance_m ?? null,
          s.rir ?? null, s.rir_estimated ?? 0, userId, NOW, s.deleted_at ?? null,
        ),
      );
    });
  });
  await env.DB.batch(stmts);
}

export async function seedBodyweight(env: DbEnv, userId: string, id: string, kg: number, at: string, deletedAt: string | null = null): Promise<void> {
  await env.DB.prepare(
    `INSERT INTO body_measurements (id, kind, value, unit, source, at, user_id, created_at, updated_at, deleted_at, server_seq)
     VALUES (?1, 'weight', ?2, 'kg', 'manual', ?3, ?4, ?5, ?5, ?6, 0)`,
  ).bind(id, kg, at, userId, NOW, deletedAt).run();
}

export async function setTimezone(env: DbEnv, userId: string, timezone: string): Promise<void> {
  await env.DB.prepare(
    `INSERT INTO user_settings (id, timezone, plates, bands, preferences, user_id, created_at, updated_at, server_seq)
     VALUES (?1, ?2, '[]', '[]', '{}', ?1, ?3, ?3, 0)
     ON CONFLICT(id) DO UPDATE SET timezone = excluded.timezone`,
  ).bind(userId, timezone, NOW).run();
}
