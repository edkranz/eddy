import { uuidv7 } from '../src/lib/ids';
import { api, authed } from './helpers';

export const DAY = 86_400_000;
export const iso = (ms: number): string => new Date(ms).toISOString();

export interface Change {
  table: string;
  row: Record<string, unknown>;
}
export interface SyncResult {
  cursor: number;
  has_more: boolean;
  changes: Change[];
  rejected: { table: string; id: string; reason: string }[];
}

export async function sync(token: string, changes: Change[], cursor = 0): Promise<SyncResult> {
  const res = await authed(api, token)('/v1/sync', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ cursor, changes }),
  });
  if (res.status !== 200) throw new Error(`sync failed ${res.status}: ${await res.text()}`);
  return (await res.json()) as SyncResult;
}

export function authedGet(token: string, path: string): Promise<Response> {
  return authed(api, token)(path);
}

export function goalChange(o: {
  id?: string;
  skill_id: string;
  current_step_id: string | null;
  started_at: number;
  history?: [string, number][];
  active?: boolean;
  updated_at?: number;
}): Change {
  const updated = iso(o.updated_at ?? Date.now());
  return {
    table: 'user_skill_goals',
    row: {
      id: o.id ?? uuidv7(),
      skill_id: o.skill_id,
      current_step_id: o.current_step_id,
      active: o.active ?? true,
      started_at: iso(o.started_at),
      step_history: (o.history ?? []).map(([step_id, at]) => ({ step_id, at: iso(at) })),
      created_at: updated,
      updated_at: updated,
      deleted_at: null,
    },
  };
}

export function measurementChange(o: { skill_id: string; metric: string; value: number; unit: string; at: number; step_id?: string | null }): Change {
  const t = iso(o.at);
  return {
    table: 'skill_measurements',
    row: {
      id: uuidv7(),
      skill_id: o.skill_id,
      step_id: o.step_id ?? null,
      metric: o.metric,
      value: o.value,
      unit: o.unit,
      at: t,
      created_at: t,
      updated_at: t,
      deleted_at: null,
    },
  };
}

export interface SetSpec {
  type?: 'warmup' | 'normal' | 'drop' | 'failure' | 'negative';
  reps?: number;
  hold_s?: number;
  rir?: number;
  side?: 'left' | 'right';
  added_kg?: number;
  duration_s?: number;
}

/** One finished workout at `at` with one exercise and the given sets. */
export function workoutChanges(o: { at: number; exercise_id: string; sets: SetSpec[] }): Change[] {
  const workoutId = uuidv7();
  const wexId = uuidv7();
  const t = iso(o.at);
  const base = { created_at: t, updated_at: t, deleted_at: null };
  return [
    { table: 'workouts', row: { id: workoutId, name: 'Skills', started_at: t, ended_at: iso(o.at + 3_600_000), source: 'app', ...base } },
    { table: 'workout_exercises', row: { id: wexId, workout_id: workoutId, exercise_id: o.exercise_id, sort: 0, ...base } },
    ...o.sets.map((s, i) => ({
      table: 'sets',
      row: {
        id: uuidv7(),
        workout_exercise_id: wexId,
        sort: i,
        type: s.type ?? 'normal',
        side: s.side ?? null,
        reps: s.reps ?? null,
        hold_s: s.hold_s ?? null,
        duration_s: s.duration_s ?? null,
        added_kg: s.added_kg ?? null,
        rir: s.rir ?? null,
        rir_estimated: s.rir === undefined,
        is_max_test: false,
        completed_at: iso(o.at + (i + 1) * 120_000),
        ...base,
      },
    })),
  ];
}
