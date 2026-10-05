import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { convertSet, rirFromRpe } from '../src/import/hevy/service';
import type { CommitResult, PreviewResult } from '../src/import/hevy/service';
import { uuidv7 } from '../src/lib/ids';
import { pullChanges } from '../src/sync/service';
import kgCsv from './fixtures/hevy-kg.csv?raw';
import lbsCsv from './fixtures/hevy-lbs.csv?raw';
import { api, authed, createTestUser, jsonBody, type FetchLike } from './helpers';

const csvBody = (text: string): RequestInit => ({ method: 'POST', headers: { 'Content-Type': 'text/csv' }, body: text });

async function preview(call: FetchLike, text: string): Promise<PreviewResult> {
  const res = await call('/v1/import/hevy/preview', csvBody(text));
  expect(res.status).toBe(200);
  return res.json<PreviewResult>();
}

async function commit(call: FetchLike, import_id: string, mappings: Record<string, string>) {
  return call('/v1/import/hevy/commit', jsonBody({ import_id, mappings }));
}

describe('rirFromRpe and convertSet', () => {
  it('converts RPE to RIR', () => {
    expect(rirFromRpe(8)).toEqual({ rir: 2, rir_estimated: 0 });
    expect(rirFromRpe(8.5)).toEqual({ rir: 2, rir_estimated: 0 }); // 1.5 rounds half up
    expect(rirFromRpe(10)).toEqual({ rir: 0, rir_estimated: 0 });
    expect(rirFromRpe(4)).toEqual({ rir: 5, rir_estimated: 0 });
    expect(rirFromRpe(null)).toEqual({ rir: 2, rir_estimated: 1 });
  });
  it('routes weight by tracking type', () => {
    const s = { index: 0, type: 'normal' as const, weight_kg: 10, reps: 5, distance_m: null, duration_s: null, rpe: 8 };
    expect(convertSet(s, { tracking_type: 'weight_reps' }, 'Bench')).toMatchObject({ weight_kg: 10, added_kg: null });
    expect(convertSet(s, { tracking_type: 'bodyweight_reps' }, 'Pull Up (Weighted)')).toMatchObject({ weight_kg: null, added_kg: 10 });
    expect(convertSet(s, { tracking_type: 'bodyweight_reps' }, 'Assisted Pull Up')).toMatchObject({ assist_kg: 10, added_kg: null });
    const hold = { ...s, weight_kg: null, reps: null, duration_s: 45, rpe: null };
    expect(convertSet(hold, { tracking_type: 'hold' }, 'Plank')).toMatchObject({ hold_s: 45, duration_s: null, rir: 2, rir_estimated: 1 });
    const run = { ...s, weight_kg: null, reps: null, distance_m: 5000, duration_s: 1500, rpe: null };
    expect(convertSet(run, { tracking_type: 'distance_duration' }, 'Running')).toMatchObject({ distance_m: 5000, duration_s: 1500, rir: null, rir_estimated: 0 });
  });
});

describe('Hevy import', () => {
  it('previews: counts, auto-matches known names, lists the unknown one with suggestions', async () => {
    const u = await createTestUser();
    const p = await preview(authed(api, u.accessToken), kgCsv);
    expect(p.workouts).toBe(4);
    expect(p.sets).toBe(29);
    expect(p.unmatched.map((x) => x.hevy_name)).toEqual(['Cable Woodchopper Deluxe']);
    expect(p.unmatched[0]!.suggestions.length).toBeGreaterThan(0);
    expect(p.unmatched[0]!.suggestions.length).toBeLessThanOrEqual(3);
  });

  it('refuses to commit while a name is unmapped', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const p = await preview(call, kgCsv);
    const res = await commit(call, p.import_id, {});
    expect(res.status).toBe(400);
    expect((await res.json<{ error: { details: unknown } }>()).error.details).toEqual({ missing: ['Cable Woodchopper Deluxe'] });
    const bad = await commit(call, p.import_id, { 'Cable Woodchopper Deluxe': 'no-such-exercise' });
    expect(bad.status).toBe(400);
  });

  it('commits workouts, exercises and sets with converted values, then syncs them down', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const p = await preview(call, kgCsv);
    const res = await commit(call, p.import_id, { 'Cable Woodchopper Deluxe': 'cable-crunch' });
    expect(res.status).toBe(200);
    expect(await res.json<CommitResult>()).toEqual({ imported_workouts: 4, skipped_duplicates: 0, updated_workouts: 0, remapped_exercises: 0 });

    const w = await env.DB.prepare(`SELECT * FROM workouts WHERE user_id = ? AND name = 'Push Day'`).bind(u.userId).first<Record<string, unknown>>();
    expect(w).toMatchObject({
      started_at: '2025-03-09T20:02:00.000Z',
      ended_at: '2025-03-09T21:10:00.000Z',
      source: 'hevy_import',
      notes: 'Felt strong, slept 8h',
      external_ref: 'hevy:2025-03-09T20:02:00.000Z|Push Day',
    });
    const wex = await env.DB.prepare(`SELECT * FROM workout_exercises WHERE workout_id = ? ORDER BY sort`).bind(w!.id).all<Record<string, unknown>>();
    expect(wex.results.map((r) => r.exercise_id)).toEqual([
      'barbell-bench-press-medium-grip', 'incline-dumbbell-press', 'side-lateral-raise', 'dips-triceps-version', 'plank',
    ]);
    expect(wex.results[1]!.superset).toBe('hevy-0');
    expect(wex.results[2]!.superset).toBe('hevy-0');
    expect(wex.results[0]!.superset).toBeNull();
    const bench = await env.DB.prepare(`SELECT * FROM sets WHERE workout_exercise_id = ? ORDER BY sort`).bind(wex.results[0]!.id).all<Record<string, unknown>>();
    expect(bench.results.map((s) => [s.type, s.weight_kg, s.reps, s.rir, s.rir_estimated])).toEqual([
      ['warmup', 60, 10, 2, 1],
      ['normal', 100, 6, 2, 0],
      ['normal', 100, 6, 2, 0],
      ['failure', 100, 5, 0, 0],
    ]);
    const dip = await env.DB.prepare(`SELECT added_kg, weight_kg FROM sets WHERE workout_exercise_id = ?`).bind(wex.results[3]!.id).first();
    expect(dip).toEqual({ added_kg: 10, weight_kg: null });
    const plank = await env.DB.prepare(`SELECT hold_s FROM sets WHERE workout_exercise_id = ?`).bind(wex.results[4]!.id).first();
    expect(plank).toEqual({ hold_s: 60 });

    const pulled = await pullChanges(env.DB, u.userId, 0, 1000);
    expect(pulled.changes.filter((c) => c.table === 'workouts')).toHaveLength(4);
    expect(pulled.changes.filter((c) => c.table === 'sets')).toHaveLength(29);

    const map = await env.DB.prepare(`SELECT exercise_id FROM hevy_exercise_map WHERE user_id = ? AND hevy_name = ?`)
      .bind(u.userId, 'Cable Woodchopper Deluxe')
      .first();
    expect(map).toEqual({ exercise_id: 'cable-crunch' });
    expect(await env.DB.prepare(`SELECT id FROM import_jobs WHERE id = ?`).bind(p.import_id).first()).toBeNull();
  });

  it('is safe to re-run: duplicates are skipped and saved mappings are reused', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const first = await preview(call, kgCsv);
    await commit(call, first.import_id, { 'Cable Woodchopper Deluxe': 'cable-crunch' });
    const second = await preview(call, kgCsv);
    expect(second.unmatched).toEqual([]);
    const res = await commit(call, second.import_id, {});
    expect(await res.json<CommitResult>()).toEqual({ imported_workouts: 0, skipped_duplicates: 4, updated_workouts: 0, remapped_exercises: 0 });
    const n = await env.DB.prepare(`SELECT count(*) AS n FROM workouts WHERE user_id = ?`).bind(u.userId).first<{ n: number }>();
    expect(n!.n).toBe(4);
  });

  it('re-import re-applies the exercise mapping to workouts it already imported, through sync', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    await commit(call, (await preview(call, kgCsv)).import_id, { 'Cable Woodchopper Deluxe': 'cable-crunch' });
    const wexOf = async (workout: string, sort: number) =>
      env.DB.prepare(
        `SELECT we.* FROM workout_exercises we JOIN workouts w ON w.id = we.workout_id WHERE w.user_id = ? AND w.name = ? AND we.sort = ?`,
      ).bind(u.userId, workout, sort).first<{ id: string; exercise_id: string; server_seq: number }>();

    // Simulate an older matcher's mistakes: RDL as a stiff-legged deadlift, and the triceps dip as a (loaded) dip machine.
    const rdl = (await wexOf('Leg Day', 1))!;
    const dip = (await wexOf('Push Day', 3))!;
    await env.DB.batch([
      env.DB.prepare(`UPDATE workout_exercises SET exercise_id = 'stiff-legged-barbell-deadlift' WHERE id = ?`).bind(rdl.id),
      env.DB.prepare(`UPDATE workout_exercises SET exercise_id = 'dip-machine' WHERE id = ?`).bind(dip.id),
      env.DB.prepare(`UPDATE sets SET weight_kg = added_kg, added_kg = NULL WHERE workout_exercise_id = ?`).bind(dip.id),
    ]);
    const before = (await pullChanges(env.DB, u.userId, 0, 1000)).cursor;

    const res = await commit(call, (await preview(call, kgCsv)).import_id, {});
    expect(await res.json<CommitResult>()).toEqual({ imported_workouts: 0, skipped_duplicates: 2, updated_workouts: 2, remapped_exercises: 2 });
    expect((await wexOf('Leg Day', 1))!.exercise_id).toBe('romanian-deadlift');
    expect((await wexOf('Push Day', 3))!.exercise_id).toBe('dips-triceps-version');
    // The tracking type changed (weight → bodyweight), so the Hevy sets were converted again.
    expect(await env.DB.prepare(`SELECT added_kg, weight_kg FROM sets WHERE workout_exercise_id = ?`).bind(dip.id).first()).toEqual({ added_kg: 10, weight_kg: null });

    const pulled = await pullChanges(env.DB, u.userId, before, 1000);
    expect(pulled.changes.filter((c) => c.table === 'workout_exercises').map((c) => c.row.id).sort()).toEqual([rdl.id, dip.id].sort());
    expect(pulled.changes.filter((c) => c.table === 'sets')).toHaveLength(1);
    expect(pulled.changes.filter((c) => c.table === 'workouts')).toHaveLength(0);

    // An explicit new mapping also re-applies; an unchanged mapping is left alone.
    const again = await commit(call, (await preview(call, kgCsv)).import_id, { 'Cable Woodchopper Deluxe': 'cable-seated-crunch' });
    expect(await again.json<CommitResult>()).toEqual({ imported_workouts: 0, skipped_duplicates: 3, updated_workouts: 1, remapped_exercises: 1 });
    expect((await wexOf('Leg Day', 4))!.exercise_id).toBe('cable-seated-crunch');
  });

  it('leaves an imported workout alone when its exercises were edited in the app', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    await commit(call, (await preview(call, kgCsv)).import_id, { 'Cable Woodchopper Deluxe': 'cable-crunch' });
    const leg = await env.DB.prepare(`SELECT id FROM workouts WHERE user_id = ? AND name = 'Leg Day'`).bind(u.userId).first<{ id: string }>();
    await env.DB.batch([
      env.DB.prepare(`UPDATE workout_exercises SET exercise_id = 'stiff-legged-barbell-deadlift' WHERE workout_id = ? AND sort = 1`).bind(leg!.id),
      env.DB.prepare(`UPDATE workout_exercises SET deleted_at = '2026-01-01T00:00:00.000Z' WHERE workout_id = ? AND sort = 0`).bind(leg!.id),
    ]);
    const res = await commit(call, (await preview(call, kgCsv)).import_id, {});
    expect(await res.json<CommitResult>()).toMatchObject({ updated_workouts: 0, skipped_duplicates: 4 });
    const rdl = await env.DB.prepare(`SELECT exercise_id FROM workout_exercises WHERE workout_id = ? AND sort = 1`).bind(leg!.id).first();
    expect(rdl).toEqual({ exercise_id: 'stiff-legged-barbell-deadlift' });
  });

  it('imports a pounds export in kilograms', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const p = await preview(call, lbsCsv);
    expect(p.unmatched).toEqual([]);
    await commit(call, p.import_id, {});
    const s = await env.DB.prepare(
      `SELECT s.weight_kg, s.distance_m FROM sets s JOIN workout_exercises we ON we.id = s.workout_exercise_id
       WHERE s.user_id = ? ORDER BY we.sort`,
    ).bind(u.userId).all();
    expect(s.results).toEqual([
      { weight_kg: 102.06, distance_m: null },
      { weight_kg: null, distance_m: 4989 },
    ]);
  });

  it('uses the user time zone for Hevy local times', async () => {
    const u = await createTestUser();
    await env.DB.prepare(`UPDATE user_settings SET timezone = 'UTC' WHERE id = ?`).bind(u.userId).run();
    const call = authed(api, u.accessToken);
    const p = await preview(call, lbsCsv);
    await commit(call, p.import_id, {});
    const w = await env.DB.prepare(`SELECT started_at FROM workouts WHERE user_id = ?`).bind(u.userId).first();
    expect(w).toEqual({ started_at: '2025-04-02T17:29:00.000Z' });
  });

  it('falls back to start_time when Hevy end_time is empty, so the workout is never open', async () => {
    const u = await createTestUser();
    await env.DB.prepare(`UPDATE user_settings SET timezone = 'UTC' WHERE id = ?`).bind(u.userId).run();
    const call = authed(api, u.accessToken);
    const p = await preview(call, lbsCsv.replaceAll('"2 Apr 2025, 18:40"', '""'));
    await commit(call, p.import_id, {});
    const w = await env.DB.prepare(`SELECT started_at, ended_at FROM workouts WHERE user_id = ?`).bind(u.userId).first();
    expect(w).toEqual({ started_at: '2025-04-02T17:29:00.000Z', ended_at: '2025-04-02T17:29:00.000Z' });
  });

  it('keeps imports private to their owner and expires them', async () => {
    const a = await createTestUser();
    const b = await createTestUser();
    const p = await preview(authed(api, a.accessToken), lbsCsv);
    expect((await commit(authed(api, b.accessToken), p.import_id, {})).status).toBe(404);
    await env.DB.prepare(`UPDATE import_jobs SET created_at = '2000-01-01T00:00:00.000Z' WHERE id = ?`).bind(p.import_id).run();
    expect((await commit(authed(api, a.accessToken), p.import_id, {})).status).toBe(404);
    expect((await commit(authed(api, a.accessToken), uuidv7(), {})).status).toBe(404);
  });

  it('rejects empty and non-Hevy CSVs', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    expect((await call('/v1/import/hevy/preview', csvBody(''))).status).toBe(400);
    const r = await call('/v1/import/hevy/preview', csvBody('"Date","Exercise Name"\n"2025-01-01","Bench"\n'));
    expect(r.status).toBe(400);
    expect((await r.json<{ error: { details: { missing_columns: string[] } } }>()).error.details.missing_columns).toContain('title');
    expect((await api('/v1/import/hevy/preview', csvBody(lbsCsv))).status).toBe(401);
  });

  it('handles a large export (compressed job payload)', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const header = kgCsv.split('\n')[0]!;
    const lines = [header];
    for (let d = 0; d < 300; d++) {
      const day = new Date(Date.UTC(2023, 0, 1 + d));
      const when = `${day.getUTCDate()} ${day.toLocaleString('en-US', { month: 'short', timeZone: 'UTC' })} ${day.getUTCFullYear()}, 07:00`;
      for (let s = 0; s < 20; s++) {
        lines.push(`"Session ${d}","${when}","${when}","","Bench Press (Barbell)",,"",${s},"normal",100,5,,,8`);
      }
    }
    const p = await preview(call, lines.join('\n'));
    expect(p.workouts).toBe(300);
    expect(p.sets).toBe(6000);
    const res = await commit(call, p.import_id, {});
    expect(await res.json<CommitResult>()).toEqual({ imported_workouts: 300, skipped_duplicates: 0, updated_workouts: 0, remapped_exercises: 0 });
  });
});
