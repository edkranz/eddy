import { env, SELF } from 'cloudflare:test';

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
