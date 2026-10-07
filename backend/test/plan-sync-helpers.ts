// Sync-push helpers for run and rest plan tests (docs/superpowers/specs/2026-10-08-rest-and-run-plans-design.md).
import { env } from 'cloudflare:test';
import { expect } from 'vitest';
import { createTestUser } from './helpers';
import { apiFetch, setUserSettings } from './m4-fixtures';

export type Row = Record<string, unknown>;
export type SyncBody = { cursor: number; rejected: { table: string; id: string; reason: string }[]; changes: { table: string; row: Row }[] };

export const DATE = '2026-10-01';
export const templateDoc = { v: 1, blocks: [{ kind: 'main', items: [] }] };
const T0 = '2026-09-30T20:00:00.000Z';

let seq = 0;
/** Later each call, so a re-push of the same row wins last-writer-wins. */
export function stamp(): string {
  seq += 1;
  return new Date(Date.parse(T0) + seq * 1000).toISOString();
}

export function runPlan(id: string, extra: Row = {}): Row {
  const at = stamp();
  return {
    id, date: DATE, name: 'Easy run', status: 'planned', created_by: 'claude', rationale: null, equipment_profile_id: null,
    variant_group: null, doc: { v: 1, type: 'easy', distance_km: 8 }, engine_warnings: [], start_time: null, remind_before_min: null,
    kind: 'run', activity_id: null, match_locked: 0, created_at: at, updated_at: at, deleted_at: null, ...extra,
  };
}

export function strengthPlan(id: string, extra: Row = {}): Row {
  return runPlan(id, { kind: 'strength', name: 'Push A', doc: templateDoc, ...extra });
}

export function run(id: string, startedAt: string, extra: Row = {}): Row {
  const at = stamp();
  return {
    id, hk_uuid: `hk-${id}`, type: 'run', started_at: startedAt, ended_at: new Date(Date.parse(startedAt) + 40 * 60_000).toISOString(),
    distance_m: 8200, hr_avg: 150, hr_max: 170, ascent_m: null, descent_m: null, intensity_override: null, meta: null,
    created_at: at, updated_at: at, deleted_at: null, ...extra,
  };
}

/** A row as a build before contract 4 sends it: no kind, activity_id or match_locked. */
export function legacy(row: Row): Row {
  const { kind: _k, activity_id: _a, match_locked: _m, ...rest } = row;
  return rest;
}

/** `contract: null` sends no contract (absent = 3). */
export async function push(token: string, changes: { table: string; row: Row }[], contract: number | null = 4): Promise<SyncBody> {
  const body = contract === null ? { cursor: 0, changes } : { cursor: 0, changes, contract };
  const res = await apiFetch('/v1/sync', token, { method: 'POST', body: JSON.stringify(body) });
  expect(res.status).toBe(200);
  return res.json<SyncBody>();
}
export const plans = (...rows: Row[]) => rows.map((row) => ({ table: 'planned_workouts', row }));
export const acts = (...rows: Row[]) => rows.map((row) => ({ table: 'activities', row }));

export async function plan(id: string): Promise<{ status: string; activity_id: string | null; match_locked: number; date: string }> {
  return (await env.DB.prepare('SELECT status, activity_id, match_locked, date FROM planned_workouts WHERE id = ?').bind(id)
    .first<{ status: string; activity_id: string | null; match_locked: number; date: string }>())!;
}

export async function setup(timezone = 'UTC') {
  const u = await createTestUser(env);
  await setUserSettings(u.userId, { timezone, preferredTrainingTime: '07:00' });
  return u;
}
