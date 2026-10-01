import { authed as withToken, api } from './helpers';
import { sync, type Change, type SyncResult } from './skills-helpers';

export type { Change, SyncResult };
export const PROGRAM_ID = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8d01';
export const SET_ID = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c8d02';

/** M5's in-process `/v1/sync` helper (the app, not SELF). */
export function syncRows(token: string, changes: Change[], cursor = 0): Promise<SyncResult> {
  return sync(token, changes, cursor);
}

/** GET (or any request) through the in-process app with a bearer token. */
export function authedFetch(token: string, path: string, init?: RequestInit): Promise<Response> {
  return withToken(api, token)(path, init);
}

export function wireProgram(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  const t = '2026-10-02T00:00:00.000Z';
  return {
    id: PROGRAM_ID, exercise_id: 'pullups', reps_per_set: 5, window_start: '09:00', window_end: '17:00',
    interval_min: 60, weekdays: [1, 2, 3, 4, 5], active: true, current_max: 10, max_tested_at: t,
    created_at: t, updated_at: t, deleted_at: null, ...overrides,
  };
}

export function wireGtgSet(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  const t = '2026-10-02T00:00:00.000Z';
  return {
    id: SET_ID, program_id: PROGRAM_ID, exercise_id: 'pullups', reps: 5, status: 'done', at: t,
    created_at: t, updated_at: t, deleted_at: null, ...overrides,
  };
}
