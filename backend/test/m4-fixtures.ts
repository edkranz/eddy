import { env, SELF } from 'cloudflare:test';
import { uuidv7 } from '../src/lib/ids';

/** Origin every M4 test uses. It matches the OAuth resource that Task 11 configures. */
export function BASE(): string {
  return env.PUBLIC_BASE_URL.replace(/\/+$/, '');
}

/** The one place that sends a request into the Worker under test. */
export function workerFetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
  return SELF.fetch(input, init);
}

/** Calls a REST path with a session access token. */
export function apiFetch(path: string, token: string, init: RequestInit = {}): Promise<Response> {
  const headers = new Headers(init.headers);
  headers.set('Authorization', `Bearer ${token}`);
  if (init.body !== undefined && !headers.has('Content-Type')) headers.set('Content-Type', 'application/json');
  return workerFetch(`${BASE()}${path}`, { ...init, headers });
}

export interface TestExerciseIds { bench: string; squat: string; pushup: string; fly: string }

/** Inserts four custom exercises owned by `userId`. Ids are suffixed per user so users never collide. */
export async function seedTestExercises(userId: string): Promise<TestExerciseIds> {
  const s = userId.replace(/-/g, '').slice(-8);
  const ids: TestExerciseIds = { bench: `t-bench-${s}`, squat: `t-squat-${s}`, pushup: `t-pushup-${s}`, fly: `t-fly-${s}` };
  const rows = [
    { id: ids.bench, name: `Test Barbell Bench Press ${s}`, category: 'strength', equipment: ['barbell'], tracking: 'weight_reps', bw: null,
      muscles: [{ muscle_id: 'chest', role: 'primary' }, { muscle_id: 'triceps', role: 'secondary' }, { muscle_id: 'front_delts', role: 'secondary' }], aliases: ['flat bench'] },
    { id: ids.squat, name: `Test Barbell Squat ${s}`, category: 'strength', equipment: ['barbell'], tracking: 'weight_reps', bw: null,
      muscles: [{ muscle_id: 'quads', role: 'primary' }, { muscle_id: 'glutes', role: 'primary' }], aliases: [] },
    { id: ids.pushup, name: `Test Push-up ${s}`, category: 'calisthenics', equipment: [], tracking: 'bodyweight_reps', bw: 0.64,
      muscles: [{ muscle_id: 'chest', role: 'primary' }, { muscle_id: 'triceps', role: 'secondary' }], aliases: [] },
    { id: ids.fly, name: `Test Cable Fly ${s}`, category: 'strength', equipment: ['cable'], tracking: 'weight_reps', bw: null,
      muscles: [{ muscle_id: 'chest', role: 'primary' }], aliases: [] },
  ];
  const now = new Date().toISOString();
  const stmt = env.DB.prepare(
    `INSERT OR REPLACE INTO exercises (id, user_id, name, source, category, equipment, mechanic, force, level, instructions,
       tracking_type, bw_factor, eccentric_heavy, straight_arm, muscles, media, aliases, ref_version, created_at, updated_at, deleted_at, server_seq)
     VALUES (?, ?, ?, 'custom', ?, ?, NULL, NULL, NULL, '[]', ?, ?, 0, 0, ?, '[]', ?, NULL, ?, ?, NULL, 1)`,
  );
  await env.DB.batch(rows.map((r) => stmt.bind(r.id, userId, r.name, r.category, JSON.stringify(r.equipment), r.tracking, r.bw,
    JSON.stringify(r.muscles), JSON.stringify(r.aliases), now, now)));
  return ids;
}


export async function setUserSettings(
  userId: string,
  s: { timezone?: string; preferredTrainingTime?: string; preferences?: Record<string, unknown> } = {},
): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT OR REPLACE INTO user_settings (id, units, timezone, sex, birth_year, training_status, preferred_training_time, hr_rest, hr_max,
       protein_g_per_kg, bar_kg, plates, bands, default_rest_s, preferences, user_id, created_at, updated_at, deleted_at, server_seq)
     VALUES (?, 'metric', ?, NULL, NULL, 'trained', ?, NULL, NULL, 1.6, 20, '[]', '[]', 120, ?, ?, ?, ?, NULL, 0)`,
  ).bind(userId, s.timezone ?? 'UTC', s.preferredTrainingTime ?? '07:00', JSON.stringify(s.preferences ?? {}), userId, now, now).run();
}

export interface FixtureSet { reps: number; rir: number | null; type?: string; weightKg?: number }

/** Inserts a finished one-exercise workout. Sets complete 3 minutes apart starting 3 minutes after `startedAt`. */
export async function insertWorkout(userId: string, w: { startedAt: string; exerciseId: string; sets: FixtureSet[] }): Promise<string> {
  const now = new Date().toISOString();
  const workoutId = uuidv7();
  const weId = uuidv7();
  const start = Date.parse(w.startedAt);
  await env.DB.batch([
    env.DB.prepare(`INSERT INTO workouts (id, name, started_at, ended_at, source, user_id, created_at, updated_at, server_seq)
                    VALUES (?, 'Test workout', ?, ?, 'app', ?, ?, ?, 1)`)
      .bind(workoutId, w.startedAt, new Date(start + 3_600_000).toISOString(), userId, now, now),
    env.DB.prepare(`INSERT INTO workout_exercises (id, workout_id, exercise_id, sort, user_id, created_at, updated_at, server_seq)
                    VALUES (?, ?, ?, 0, ?, ?, ?, 1)`).bind(weId, workoutId, w.exerciseId, userId, now, now),
    ...w.sets.map((s, i) =>
      env.DB.prepare(`INSERT INTO sets (id, workout_exercise_id, sort, type, weight_kg, reps, rir, rir_estimated, completed_at, is_max_test,
                        user_id, created_at, updated_at, server_seq) VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, 0, ?, ?, ?, 1)`)
        .bind(uuidv7(), weId, i, s.type ?? 'normal', s.weightKg ?? 60, s.reps, s.rir, new Date(start + (i + 1) * 180_000).toISOString(), userId, now, now)),
  ]);
  return workoutId;
}

export async function insertEquipmentProfile(userId: string, p: { name: string; equipment: string[]; defaultWeekdays?: number[] }): Promise<string> {
  const id = uuidv7();
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO equipment_profiles (id, name, equipment, default_weekdays, sort, user_id, created_at, updated_at, deleted_at, server_seq)
     VALUES (?, ?, ?, ?, 0, ?, ?, ?, NULL, 1)`,
  ).bind(id, p.name, JSON.stringify(p.equipment), JSON.stringify(p.defaultWeekdays ?? []), userId, now, now).run();
  return id;
}

/** A one-exercise TemplateDoc with `sets` working sets at `rir`. */
export function planDoc(exerciseId: string, sets: number, rir = 2) {
  return {
    v: 1 as const,
    blocks: [{ kind: 'main' as const, items: [{ exercise_id: exerciseId, sets: Array.from({ length: sets }, () => ({ type: 'normal' as const, reps_min: 6, reps_max: 10, rir_target: rir })) }] }],
  };
}
