// Fixtures for the account deletion / export / import tests: one valid row in every user-owned table.
import { env } from 'cloudflare:test';
import { expect } from 'vitest';
import { EXPORT_CONTRACT, exportSections } from '../src/account/format';
import { createApiKey } from '../src/apikeys/service';
import { uuidv7 } from '../src/lib/ids';
import { applyChanges } from '../src/sync/service';
import type { SyncChange } from '../src/sync/protocol';
import { api, authed } from './helpers';

export type Row = Record<string, unknown>;
export type Doc = Record<string, unknown> & { settings: Record<string, unknown> | null; user: Record<string, unknown> };
export interface ExportPageBody { section: string | null; rows: Row[]; next: string | null }

/**
 * Downloads the export the way the app does (docs/export-format.md "Export"): the header, then pages until `next` is
 * null, each page's rows appended to its section in the contract's section order. Also returns every page as sent.
 */
export async function exportOf(
  token: string, opts: { contract?: number | null } = {},
): Promise<{ doc: Doc; pages: ExportPageBody[]; requests: number }> {
  const get = authed(api, token);
  // The current app sends its export contract; null is an app from before contracts (no parameter).
  const contract = opts.contract === undefined ? EXPORT_CONTRACT : opts.contract;
  const head = await get(contract === null ? '/v1/account/export' : `/v1/account/export?contract=${contract}`);
  expect(head.status).toBe(200);
  expect(head.headers.get('cache-control')).toBe('no-store');
  const { document, next } = await head.json<{ document: Doc; next: string }>();
  const sections: Record<string, Row[]> = Object.fromEntries(exportSections(contract ?? 1).map((s) => [s, []]));
  const pages: ExportPageBody[] = [];
  let cursor: string | null = next;
  let requests = 1;
  while (cursor !== null) {
    const res = await get(`/v1/account/export?cursor=${encodeURIComponent(cursor)}`);
    requests++;
    expect(res.status).toBe(200);
    const page = await res.json<ExportPageBody>();
    pages.push(page);
    if (page.section !== null) sections[page.section]!.push(...page.rows);
    cursor = page.next;
  }
  return { doc: { ...document, ...sections } as Doc, pages, requests };
}

const T = (min: number) => new Date(Date.parse('2026-09-01T07:00:00.000Z') + min * 60_000).toISOString();
const doc = { v: 1, rest_s: 90, blocks: [{ kind: 'main', items: [{ exercise_id: 'pushups', sets: [{ type: 'normal', reps_min: 8, reps_max: 12 }] }] }] };

/** One live row per synced table (plus a second workout set and a tombstone), linked to each other like real data. */
export function oneOfEachRow(): SyncChange[] {
  const id = () => uuidv7();
  const ids = {
    profile: id(), exercise: id(), food: id(), folder: id(), routine: id(), workout: id(), wex: id(), activity: id(),
    program: id(),
  };
  const sc = (at: number) => ({ created_at: T(at), updated_at: T(at + 1), deleted_at: null });
  const rows: [string, Row][] = [
    ['equipment_profiles', { id: ids.profile, name: 'Gym', equipment: ['barbell', 'bench'], default_weekdays: [1, 3, 5], sort: 0, ...sc(0) }],
    ['exercises', {
      id: ids.exercise, name: 'Towel row', source: 'custom', category: 'strength', equipment: [], mechanic: null, force: null,
      level: null, instructions: ['Pull'], tracking_type: 'bodyweight_reps', bw_factor: 0.6, eccentric_heavy: false,
      straight_arm: false, muscles: [{ muscle_id: 'lats', role: 'primary' }], media: [], aliases: ['door row'], ref_version: null, ...sc(1),
    }],
    ['foods', { id: ids.food, name: 'Shake', brand: 'Acme', barcode: null, protein_per_100g: 80, kcal_per_100g: 380, servings: [{ label: 'scoop', grams: 30 }], ...sc(2) }],
    ['routine_folders', { id: ids.folder, name: 'Upper', sort: 1, ...sc(3) }],
    ['routines', { id: ids.routine, folder_id: ids.folder, name: 'Push', notes: 'Heavy', doc, sort: 0, ...sc(4) }],
    ['workouts', {
      id: ids.workout, name: 'Push', started_at: T(10), ended_at: T(60), routine_id: ids.routine, planned_workout_id: null,
      equipment_profile_id: ids.profile, source: 'app', notes: null, external_ref: null, ...sc(60),
    }],
    ['workout_exercises', { id: ids.wex, workout_id: ids.workout, exercise_id: ids.exercise, sort: 0, superset: null, notes: 'Slow', ...sc(60) }],
    ...[0, 1].map((i): [string, Row] => ['sets', {
      id: id(), workout_exercise_id: ids.wex, sort: i, type: 'normal', side: null, weight_kg: null, added_kg: 5, assist_kg: null,
      reps: 10 - i, hold_s: null, duration_s: null, distance_m: null, rir: 2, rir_estimated: false, completed_at: T(20 + i),
      is_max_test: false, ...sc(60),
    }]),
    ['body_measurements', { id: id(), kind: 'weight', value: 81.4, unit: 'kg', source: 'manual', at: T(70), ...sc(70) }],
    ['progress_photos', { id: id(), r2_key: '', pose: 'front', at: T(71), ...sc(71) }],
    ['user_muscle_overrides', { id: id(), muscle_id: 'chest', tau_h: 60, capacity_c: null, weekly_target_min: 8, weekly_target_max: 16, ...sc(72) }],
    ['user_skill_goals', { id: id(), skill_id: 'ankle-dorsiflexion', current_step_id: null, active: true, started_at: T(73), step_history: [], ...sc(73) }],
    ['skill_measurements', { id: id(), skill_id: 'ankle-dorsiflexion', step_id: null, metric: 'knee_to_wall', value: 9, unit: 'cm', at: T(74), ...sc(74) }],
    ['activities', {
      id: ids.activity, hk_uuid: `hk-${ids.activity}`, type: 'run', started_at: T(200), ended_at: T(240), distance_m: 8000, hr_avg: 150,
      hr_max: 175, ascent_m: 40, descent_m: 38, intensity_override: null, meta: { source_name: 'Watch' }, ...sc(240),
    }],
    ['planned_workouts', {
      id: id(), date: '2026-09-03', name: 'Push', status: 'planned', created_by: 'claude', rationale: 'Chest is fresh.',
      equipment_profile_id: ids.profile, variant_group: null, doc, engine_warnings: [], start_time: '07:00', remind_before_min: 30,
      kind: 'strength', activity_id: null, match_locked: 0, ...sc(80),
    }],
    ['gtg_programs', {
      id: ids.program, exercise_id: 'pullups', reps_per_set: 5, window_start: '09:00', window_end: '17:00', interval_min: 60,
      weekdays: [1, 2, 3, 4, 5], active: true, current_max: 10, max_tested_at: T(81), paused_until: null, schedule_mode: 'rest',
      min_spacing_min: 30, ...sc(81),
    }],
    ['gtg_sets', { id: id(), program_id: ids.program, exercise_id: 'pullups', reps: 5, status: 'done', at: T(90), prompt_at: T(89), ...sc(90) }],
    ['food_logs', { id: id(), at: T(100), food_id: ids.food, grams: 30, protein_g: 24, kcal: 114, note: null, ...sc(100) }],
    ['saved_meals', { id: id(), name: 'Breakfast', items: [{ food_id: ids.food, grams: 30 }], ...sc(101) }],
    ['user_exercise_settings', {
      id: id(), exercise_id: 'pullups', reps_min: 5, reps_max: 8, load_increment_kg: 1.25, ignore_next_target: true,
      suppress_warnings: ['e1rm_stall'], preference: 'prefer', max_test_interval_days: 21, reason: 'Follows the GTG policy', ...sc(102),
    }],
    // A tombstone: never exported.
    ['routine_folders', { id: id(), name: 'Old', sort: 2, created_at: T(5), updated_at: T(6), deleted_at: T(6) }],
  ];
  return rows.map(([table, row]) => ({ table, row }));
}

/** Pushes `oneOfEachRow()` (and settings) for `userId` and fills every server-only table. Returns the pushed changes. */
export async function seedEverything(userId: string): Promise<SyncChange[]> {
  const changes = oneOfEachRow();
  const settings: SyncChange = {
    table: 'user_settings',
    row: { id: userId, units: 'imperial', timezone: 'Europe/Berlin', default_rest_s: 150, preferences: { tracks_rir: true },
      // Newer than the default row the account was created with.
      updated_at: new Date(Date.now() + 1000).toISOString() },
  };
  const { rejected } = await applyChanges(env.DB, userId, [settings, ...changes], { contract: 4 });
  expect(rejected).toEqual([]);
  const now = new Date().toISOString();
  await createApiKey(env.DB, userId, 'Claude');
  await env.DB.batch([
    env.DB.prepare('INSERT INTO recovery_snapshots (id, user_id, at, params_version, state) VALUES (?, ?, ?, 1, ?)').bind(uuidv7(), userId, now, '{}'),
    env.DB.prepare('INSERT INTO hevy_exercise_map (user_id, hevy_name, exercise_id) VALUES (?, ?, ?)').bind(userId, 'Bench Press (Barbell)', 'barbell-bench-press-medium-grip'),
    env.DB.prepare('INSERT INTO import_jobs (id, user_id, payload, created_at) VALUES (?, ?, ?, ?)').bind(uuidv7(), userId, '{}', now),
    env.DB.prepare('INSERT INTO import_followups (user_id, from_ms, to_ms, updated_at) VALUES (?, 0, 0, ?)').bind(userId, now),
    env.DB.prepare(
      `INSERT INTO strava_uploads (id, user_id, workout_id, status, attempts, created_at, updated_at) VALUES (?, ?, ?, 'done', 1, ?, ?)`,
    ).bind(uuidv7(), userId, changes.find((c) => c.table === 'workouts')!.row.id, now, now),
    env.DB.prepare(
      `INSERT INTO strava_gtg_uploads (id, user_id, gtg_day, status, attempts, created_at, updated_at) VALUES (?, ?, '2026-10-19', 'done', 1, ?, ?)`,
    ).bind(uuidv7(), userId, now, now),
    env.DB.prepare(
      `INSERT INTO bug_reports (id, user_id, source, title, description, telemetry, status, attempts, created_at)
       VALUES (?, ?, 'app', 'Crash', 'It crashed', '{}', 'queued', 0, ?)`,
    ).bind(uuidv7(), userId, now),
    env.DB.prepare(
      `INSERT INTO weekly_schedule_slots (id, user_id, weekday, kind, routine_id, run, start_time, note, sort, created_at, updated_at)
       VALUES (?, ?, 2, 'run', NULL, ?, '06:30', 'Easy', 0, ?, ?)`,
    ).bind(uuidv7(), userId, '{"type":"easy","distance_km":6}', now, now),
    env.DB.prepare(
      `INSERT INTO limitations (id, user_id, area, muscle_ids, exercise_ids, status, rule, started_on, resolved_on, created_at, updated_at)
       VALUES (?, ?, 'lower back', ?, ?, 'active', 'No loaded spinal flexion', '2026-10-01', NULL, ?, ?)`,
    ).bind(uuidv7(), userId, '["erectors"]', '["deadlift"]', now, now),
    env.DB.prepare(
      `INSERT INTO coach_tasks (id, user_id, title, due_on, condition, status, outcome, done_at, created_at, updated_at)
       VALUES (?, ?, 'Retest pull-up max', '2026-11-01', NULL, 'open', NULL, NULL, ?, ?)`,
    ).bind(uuidv7(), userId, now, now),
    env.DB.prepare(
      `INSERT INTO strava_connections (user_id, athlete_id, athlete_name, scopes, connected_at, checked_at, updated_at)
       VALUES (?, '42', 'Eddie', 'activity:write', ?, 0, ?)`,
    ).bind(userId, now, now),
  ]);
  return changes;
}

/** Every table with a user_id column, from the live schema (not from the code under test). */
export async function tablesWithUserId(): Promise<string[]> {
  const { results } = await env.DB.prepare(
    `SELECT m.name AS name FROM sqlite_master m JOIN pragma_table_info(m.name) p
     WHERE m.type = 'table' AND p.name = 'user_id' AND m.name NOT LIKE 'sqlite_%' AND m.name NOT LIKE '_cf_%' AND m.name <> 'd1_migrations'
     ORDER BY m.name`,
  ).all<{ name: string }>();
  return results.map((r) => r.name);
}

/** Rows each table holds for `userId` (users counted by id). */
export async function rowCounts(userId: string): Promise<Record<string, number>> {
  const out: Record<string, number> = {};
  for (const table of await tablesWithUserId()) {
    const row = await env.DB.prepare(`SELECT COUNT(*) AS n FROM ${table} WHERE user_id = ?`).bind(userId).first<{ n: number }>();
    out[table] = row!.n;
  }
  out.users = (await env.DB.prepare('SELECT COUNT(*) AS n FROM users WHERE id = ?').bind(userId).first<{ n: number }>())!.n;
  return out;
}

export const deleteBody = (confirm: unknown = 'DELETE'): RequestInit => ({
  method: 'DELETE', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ confirm }),
});
