import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { refreshDuplicatesFor } from '../src/activities/dedupe';
import { writeSyncedRow } from '../src/db/server-write';
import kgCsv from './fixtures/hevy-kg.csv?raw';
import { api, authed, createTestUser, jsonBody } from './helpers';
import { syncAs } from './health-helpers';

const WATCH = { source_bundle_id: 'com.apple.health.5B6C2C35', source_name: 'Workout', device_name: 'Apple Watch', device_model: 'Watch' };
const STRAVA = { source_bundle_id: 'com.strava.stravaride', source_name: 'Strava', device_name: 'iPhone', device_model: 'iPhone' };
const HEVY = { source_bundle_id: 'com.hevyapp.hevy', source_name: 'Hevy', device_name: 'iPhone', device_model: 'iPhone' };

let n = 0;
const uuid = () => `0192f000-0000-7000-8000-${String(++n).padStart(12, '0')}`;

function activity(id: string, type: string, start: string, end: string, meta: unknown, extra: Record<string, unknown> = {}) {
  return {
    table: 'activities',
    row: {
      id, hk_uuid: `hk-${id}`, type, started_at: start, ended_at: end, distance_m: null, hr_avg: null, hr_max: null,
      ascent_m: null, descent_m: null, intensity_override: null, meta,
      created_at: '2026-10-01T09:00:00.000Z', updated_at: '2026-10-01T09:00:00.000Z', deleted_at: null, ...extra,
    },
  };
}

function workout(id: string, start: string, end: string | null, extra: Record<string, unknown> = {}) {
  return {
    table: 'workouts',
    row: {
      id, name: 'Push', started_at: start, ended_at: end, routine_id: null, planned_workout_id: null, equipment_profile_id: null,
      source: 'app', notes: null, external_ref: null,
      created_at: '2026-10-01T09:00:00.000Z', updated_at: '2026-10-01T09:00:00.000Z', deleted_at: null, ...extra,
    },
  };
}

async function duplicateOf(userId: string, id: string): Promise<string | null> {
  const row = await env.DB.prepare('SELECT duplicate_of FROM activities WHERE id = ? AND user_id = ?').bind(id, userId).first<{ duplicate_of: string | null }>();
  return row!.duplicate_of;
}

function pulledActivity(json: { changes: { table: string; row: Record<string, unknown> }[] }, id: string) {
  return json.changes.filter((c) => c.table === 'activities' && c.row.id === id).at(-1)?.row;
}

describe('duplicates on /v1/sync', () => {
  it('marks the Strava-app copy of a Watch run in the same push and returns it in the pull', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const watch = uuid();
    const strava = uuid();
    const res = await syncAs(accessToken, {
      cursor: 0,
      changes: [
        activity(strava, 'run', '2026-10-01T06:02:00.000Z', '2026-10-01T06:55:00.000Z', STRAVA),
        activity(watch, 'run', '2026-10-01T06:00:00.000Z', '2026-10-01T06:50:00.000Z', WATCH),
      ],
    });
    expect(res.json.rejected).toEqual([]);
    expect(pulledActivity(res.json, strava)).toMatchObject({ duplicate_of: watch });
    expect(pulledActivity(res.json, watch)).toMatchObject({ duplicate_of: null });
    expect(await duplicateOf(userId, strava)).toBe(watch);
  });

  it('marks a copy that arrives in a later push, and keeps updated_at (only server_seq moves)', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const watch = uuid();
    const strava = uuid();
    await syncAs(accessToken, { cursor: 0, changes: [activity(strava, 'run', '2026-10-01T06:02:00.000Z', '2026-10-01T06:55:00.000Z', STRAVA)] });
    expect(await duplicateOf(userId, strava)).toBeNull();
    const first = await syncAs(accessToken, { cursor: 0, changes: [] });
    const res = await syncAs(accessToken, {
      cursor: first.json.cursor,
      changes: [activity(watch, 'run', '2026-10-01T06:00:00.000Z', '2026-10-01T06:50:00.000Z', WATCH)],
    });
    const pulled = pulledActivity(res.json, strava);
    expect(pulled).toMatchObject({ duplicate_of: watch, updated_at: '2026-10-01T09:00:00.000Z' });
  });

  it('a Strava-recorded activity with no other copy stays shown', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const strava = uuid();
    await syncAs(accessToken, { cursor: 0, changes: [activity(strava, 'cycle', '2026-10-01T06:00:00.000Z', '2026-10-01T08:00:00.000Z', STRAVA)] });
    expect(await duplicateOf(userId, strava)).toBeNull();
  });

  it('promotes the copy when the kept row is deleted', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const watch = uuid();
    const strava = uuid();
    await syncAs(accessToken, {
      cursor: 0,
      changes: [
        activity(watch, 'run', '2026-10-01T06:00:00.000Z', '2026-10-01T06:50:00.000Z', WATCH),
        activity(strava, 'run', '2026-10-01T06:02:00.000Z', '2026-10-01T06:55:00.000Z', STRAVA),
      ],
    });
    expect(await duplicateOf(userId, strava)).toBe(watch);
    const cursor = (await syncAs(accessToken, { cursor: 0, changes: [] })).json.cursor;
    // A tombstone push carries only id, updated_at and deleted_at.
    const res = await syncAs(accessToken, {
      cursor,
      changes: [{ table: 'activities', row: { id: watch, updated_at: '2026-10-02T00:00:00.000Z', deleted_at: '2026-10-02T00:00:00.000Z' } }],
    });
    expect(await duplicateOf(userId, strava)).toBeNull();
    expect(pulledActivity(res.json, strava)).toMatchObject({ duplicate_of: null });
  });

  it('hides a Hevy WeightTraining copy that overlaps an Eddy workout, and shows it again when the workout is deleted', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const hk = uuid();
    const w = uuid();
    await syncAs(accessToken, { cursor: 0, changes: [activity(hk, 'other', '2026-10-01T07:02:00.000Z', '2026-10-01T07:58:00.000Z', HEVY)] });
    expect(await duplicateOf(userId, hk)).toBeNull();
    // The workout arrives in a later push: the activity is re-evaluated.
    await syncAs(accessToken, { cursor: 0, changes: [workout(w, '2026-10-01T07:00:00.000Z', '2026-10-01T08:00:00.000Z')] });
    expect(await duplicateOf(userId, hk)).toBe(w);
    await syncAs(accessToken, {
      cursor: 0,
      changes: [{ table: 'workouts', row: { id: w, updated_at: '2026-10-02T00:00:00.000Z', deleted_at: '2026-10-02T00:00:00.000Z' } }],
    });
    expect(await duplicateOf(userId, hk)).toBeNull();
  });

  it('re-evaluates when a live workout is finished (ended_at set)', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const hk = uuid();
    const w = uuid();
    await syncAs(accessToken, {
      cursor: 0,
      changes: [workout(w, '2026-10-01T07:00:00.000Z', null), activity(hk, 'other', '2026-10-01T07:00:00.000Z', '2026-10-01T07:55:00.000Z', HEVY)],
    });
    expect(await duplicateOf(userId, hk)).toBeNull();
    await syncAs(accessToken, {
      cursor: 0,
      changes: [workout(w, '2026-10-01T07:00:00.000Z', '2026-10-01T08:00:00.000Z', { updated_at: '2026-10-01T10:00:00.000Z' })],
    });
    expect(await duplicateOf(userId, hk)).toBe(w);
  });

  it('a moved workout releases the activity it no longer overlaps', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const hk = uuid();
    const w = uuid();
    await syncAs(accessToken, {
      cursor: 0,
      changes: [workout(w, '2026-10-01T07:00:00.000Z', '2026-10-01T08:00:00.000Z'), activity(hk, 'other', '2026-10-01T07:00:00.000Z', '2026-10-01T08:00:00.000Z', HEVY)],
    });
    expect(await duplicateOf(userId, hk)).toBe(w);
    await syncAs(accessToken, {
      cursor: 0,
      changes: [workout(w, '2026-10-05T07:00:00.000Z', '2026-10-05T08:00:00.000Z', { updated_at: '2026-10-05T10:00:00.000Z' })],
    });
    expect(await duplicateOf(userId, hk)).toBeNull();
  });

  it('never compares rows of two users', async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    const watch = uuid();
    const strava = uuid();
    const hk = uuid();
    await syncAs(a.accessToken, { cursor: 0, changes: [activity(watch, 'run', '2026-10-01T06:00:00.000Z', '2026-10-01T06:50:00.000Z', WATCH)] });
    await syncAs(a.accessToken, { cursor: 0, changes: [workout(uuid(), '2026-10-01T07:00:00.000Z', '2026-10-01T08:00:00.000Z')] });
    await syncAs(b.accessToken, {
      cursor: 0,
      changes: [
        activity(strava, 'run', '2026-10-01T06:02:00.000Z', '2026-10-01T06:55:00.000Z', STRAVA),
        activity(hk, 'other', '2026-10-01T07:00:00.000Z', '2026-10-01T08:00:00.000Z', HEVY),
      ],
    });
    expect(await duplicateOf(b.userId, strava)).toBeNull();
    expect(await duplicateOf(b.userId, hk)).toBeNull();
  });
});

describe('refreshDuplicatesFor', () => {
  it('does nothing for no ids, and reports how many rows changed', async () => {
    const { userId, accessToken } = await createTestUser(env);
    expect(await refreshDuplicatesFor(env.DB, userId, {})).toBe(0);
    const watch = uuid();
    const strava = uuid();
    await syncAs(accessToken, {
      cursor: 0,
      changes: [
        activity(watch, 'run', '2026-10-01T06:00:00.000Z', '2026-10-01T06:50:00.000Z', WATCH),
        activity(strava, 'run', '2026-10-01T06:02:00.000Z', '2026-10-01T06:55:00.000Z', STRAVA),
      ],
    });
    // Already up to date: nothing is rewritten.
    expect(await refreshDuplicatesFor(env.DB, userId, { activityIds: [watch, strava] })).toBe(0);
    await env.DB.prepare('UPDATE activities SET duplicate_of = NULL WHERE id = ?').bind(strava).run();
    expect(await refreshDuplicatesFor(env.DB, userId, { activityIds: [watch] })).toBe(1);
    expect(await duplicateOf(userId, strava)).toBe(watch);
  });

  it('handles a first import of many rows in one push', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const changes = [];
    const stravaIds: string[] = [];
    for (let d = 0; d < 120; d++) {
      const day = new Date(Date.parse('2026-01-01T06:00:00.000Z') + d * 86_400_000);
      const end = new Date(day.getTime() + 40 * 60_000);
      const s = uuid();
      stravaIds.push(s);
      changes.push(activity(uuid(), 'run', day.toISOString(), end.toISOString(), WATCH));
      changes.push(activity(s, 'run', new Date(day.getTime() + 60_000).toISOString(), end.toISOString(), STRAVA));
    }
    const res = await syncAs(accessToken, { cursor: 0, changes });
    expect(res.json.rejected).toEqual([]);
    const { results } = await env.DB.prepare('SELECT id FROM activities WHERE user_id = ? AND duplicate_of IS NOT NULL').bind(userId).all<{ id: string }>();
    expect(results.map((r) => r.id).sort()).toEqual([...stravaIds].sort());
    // Every rewritten row has its own seq, and the counter covers them (a pull pages by seq).
    const seqs = await env.DB.prepare('SELECT COUNT(*) AS n, COUNT(DISTINCT server_seq) AS d, MAX(server_seq) AS hi FROM activities WHERE user_id = ?')
      .bind(userId).first<{ n: number; d: number; hi: number }>();
    expect(seqs!.d).toBe(seqs!.n);
    const counter = await env.DB.prepare('SELECT value FROM sync_counters WHERE user_id = ?').bind(userId).first<{ value: number }>();
    expect(seqs!.hi).toBe(counter!.value);
  });
});

describe('duplicates on server-side writes', () => {
  it('a Hevy import hides the Health copy of an imported session', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const hk = uuid();
    // Hevy's "Push Day" in the fixture runs 2025-03-09T20:02Z..21:10Z; Hevy wrote a copy to Health.
    await syncAs(accessToken, { cursor: 0, changes: [activity(hk, 'other', '2025-03-09T20:03:00.000Z', '2025-03-09T21:09:00.000Z', HEVY)] });
    expect(await duplicateOf(userId, hk)).toBeNull();
    const call = authed(api, accessToken);
    const preview = await call('/v1/import/hevy/preview', { method: 'POST', headers: { 'Content-Type': 'text/csv' }, body: kgCsv });
    const { import_id } = await preview.json<{ import_id: string }>();
    const res = await call('/v1/import/hevy/commit', jsonBody({ import_id, mappings: { 'Cable Woodchopper Deluxe': 'cable-crunch' } }));
    expect(res.status).toBe(200);
    const w = await env.DB.prepare(`SELECT id FROM workouts WHERE user_id = ? AND name = 'Push Day'`).bind(userId).first<{ id: string }>();
    expect(await duplicateOf(userId, hk)).toBe(w!.id);
  });

  it('writeSyncedRow on workouts and activities re-applies the rule (MCP writes)', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const hk = uuid();
    const w = uuid();
    await syncAs(accessToken, { cursor: 0, changes: [activity(hk, 'other', '2026-10-01T07:00:00.000Z', '2026-10-01T08:00:00.000Z', HEVY)] });
    const wRow = workout(w, '2026-10-01T07:00:00.000Z', '2026-10-01T08:00:00.000Z').row;
    await writeSyncedRow(env.DB, userId, 'workouts', wRow);
    expect(await duplicateOf(userId, hk)).toBe(w);
    await writeSyncedRow(env.DB, userId, 'workouts', { ...wRow, deleted_at: '2026-10-02T00:00:00.000Z' });
    expect(await duplicateOf(userId, hk)).toBeNull();

    // An activity written on the server keeps its server-owned duplicate_of, and is itself evaluated.
    const watch = uuid();
    const strava = uuid();
    await syncAs(accessToken, { cursor: 0, changes: [activity(watch, 'run', '2026-10-03T06:00:00.000Z', '2026-10-03T06:50:00.000Z', WATCH)] });
    const stravaRow = activity(strava, 'run', '2026-10-03T06:02:00.000Z', '2026-10-03T06:55:00.000Z', STRAVA).row;
    await writeSyncedRow(env.DB, userId, 'activities', stravaRow);
    expect(await duplicateOf(userId, strava)).toBe(watch);
    await writeSyncedRow(env.DB, userId, 'activities', { ...stravaRow, intensity_override: 'hard' });
    expect(await duplicateOf(userId, strava)).toBe(watch);
  });
});
