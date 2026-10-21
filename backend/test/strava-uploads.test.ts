import { createExecutionContext, createScheduledController, env, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { PURGES_PER_CRON } from '../src/account/purges';
import { QUARTER_HOUR_QUERY_BUDGET, STRAVA_CRON } from '../src/cron';
import type { Env } from '../src/env';
import worker from '../src/index';
import { countQueries } from '../src/lib/query-count';
import { startDateLocal } from '../src/strava/activity';
import {
  CLAIM_QUERIES, CRON_BATCH, CRON_QUERY_BUDGET, D1_QUERIES_PER_ROW, enqueueFinishedWorkouts, EXTERNAL_CALLS_PER_ROW, HOOK_BATCH, HOOK_QUERY_BUDGET, LEASE_MS, MAX_ATTEMPTS, POLL_INTERVAL_MS, POLLS_AFTER_UPLOAD,
  PROCESSING_RETRY_MS, processUploads, resetUploadStateForTests, SUBREQUEST_BUDGET,
} from '../src/strava/uploads';
import { GTG_ENQUEUE_QUERIES } from '../src/strava/gtg-days';
import { createTestUser } from './helpers';
import { callJson, connectDirectWith } from './mcp-harness';
import {
  call, connect, FakeServices, insertExercise, noKeyEnv, push, setAutoUpload, setVisibility, stravaEnv, uploadResponse, uploadRow, workoutRows,
} from './strava-helpers';

let fake: FakeServices;
beforeEach(() => {
  resetUploadStateForTests();
  fake = new FakeServices().install();
});
afterEach(() => vi.restoreAllMocks());

async function runCron(cron: string, scheduledTime = Date.now(), e: Env = stravaEnv): Promise<void> {
  const ctrl = createScheduledController({ scheduledTime: new Date(scheduledTime), cron });
  const ctx = createExecutionContext();
  await worker.scheduled(ctrl, e, ctx);
  await waitOnExecutionContext(ctx);
}

/** A connected user with one exercise, ready to push workouts. */
async function connectedUser(link: Parameters<FakeServices['link']>[1] = {}) {
  const u = await createTestUser();
  await connect(u.accessToken, u.userId, fake, link);
  const exerciseId = `ex-${crypto.randomUUID()}`;
  await insertExercise(u.userId, exerciseId, { name: 'Bench Press' });
  return { ...u, exerciseId };
}

describe('upload after sync', () => {
  it('uploads a finished app workout right after the push, as a WeightTraining strength file', async () => {
    const u = await connectedUser();
    await env.DB.prepare("UPDATE user_settings SET timezone = 'Australia/Sydney' WHERE id = ?").bind(u.userId).run();
    const w = workoutRows({ exerciseId: u.exerciseId, name: 'Push day', startedAt: '2099-01-01T21:30:00.000Z',
      endedAt: '2099-01-01T22:30:00.000Z', sets: [{ weight_kg: 60, reps: 8 }, { weight_kg: 60, reps: 8 }, { weight_kg: 60, reps: 8 }] });
    const res = await push(u.accessToken, w.changes);
    expect(res.status).toBe(200);
    expect(fake.creates).toHaveLength(0);
    expect(fake.uploads).toHaveLength(1);
    const { fields, filename, file } = fake.uploads[0]!.upload!;
    expect(fields).toEqual({
      data_type: 'json', name: 'Push day', sport_type: 'WeightTraining', description: 'Bench Press 3×8 @ 60 kg\n\nLogged with Eddy',
      trainer: '1', external_id: `eddy-${w.workoutId}`,
    });
    expect(filename).toBe(`eddy-${w.workoutId}.json`);
    expect(file).toEqual({
      version: '1.0', start_time: '2099-01-01T21:30:00Z', utc_offset: 11 * 3600, elapsed_time: 3600, creator: { name: 'Eddy' },
      sets: [1, 2, 3].map(() => ({ exercise_type: expect.any(String), repetitions: 8, weight: 60 })),
    });
    expect(fake.uploads[0]!.auth).toBe('Bearer access-1');
    // The 64-bit upload id from id_str, polled as given.
    expect(fake.polls.map((c) => c.path)).toEqual(['/api/v3/uploads/9007199254740993']);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', strava_activity_id: '9000000001', attempts: 1, last_error: null, sent_as: 'file',
      strava_upload_id: '9007199254740993', file_error: null,
    });
  });

  it('pushes each workout at most once, whatever is synced again', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes);
    const edited = { ...w.changes[0]!, row: { ...w.changes[0]!.row, name: 'Renamed', updated_at: new Date(Date.now() + 1000).toISOString() } };
    await push(u.accessToken, [edited]);
    await runCron(STRAVA_CRON);
    expect(fake.uploads).toHaveLength(1);
    expect((await env.DB.prepare('SELECT COUNT(*) AS n FROM strava_uploads WHERE workout_id = ?').bind(w.workoutId).first<{ n: number }>())!.n).toBe(1);
  });

  it('two workers never send the same row', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes, noKeyEnv); // synced, not queued (no key)
    expect(await enqueueFinishedWorkouts(env.DB, u.userId, [w.workoutId])).toEqual([w.workoutId]);
    expect(await enqueueFinishedWorkouts(env.DB, u.userId, [w.workoutId])).toEqual([]);
    const reports = await Promise.all([processUploads(stravaEnv), processUploads(stravaEnv)]);
    expect(fake.uploads).toHaveLength(1);
    expect(reports.map((r) => r.uploaded).sort()).toEqual([0, 1]);
  });

  it('does not upload workouts that ended before the user connected (no backfill)', async () => {
    const u = await connectedUser({ connected_at: Math.floor(Date.now() / 1000) - 60 });
    const w = workoutRows({ exerciseId: u.exerciseId, startedAt: new Date(Date.now() - 2 * 3_600_000).toISOString(),
      endedAt: new Date(Date.now() - 3_600_000).toISOString(), sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes);
    expect(fake.sends).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toBeNull();
  });

  it('does not upload for a user who never connected, and makes no gateway call', async () => {
    const u = await createTestUser();
    const exerciseId = `ex-${crypto.randomUUID()}`;
    await insertExercise(u.userId, exerciseId);
    const w = workoutRows({ exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes);
    expect(fake.calls).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toBeNull();
  });

  it('records the workout as skipped while auto-upload is off, and does not upload it once turned on', async () => {
    const u = await connectedUser();
    await setAutoUpload(u.userId, false);
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'skipped', last_error: 'auto_upload_off' });
    await setAutoUpload(u.userId, true);
    await push(u.accessToken, [{ ...w.changes[0]!, row: { ...w.changes[0]!.row, updated_at: new Date(Date.now() + 1000).toISOString() } }]);
    await runCron(STRAVA_CRON);
    expect(fake.sends).toHaveLength(0);
    const next = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, next.changes);
    expect(fake.uploads).toHaveLength(1);
  });

  it('skips a queued upload when auto-upload is turned off before it is sent', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.tokenOverrides.push(() => Response.json({ error: 'strava_unavailable', retry_after: 30 }, { status: 503 }));
    await push(u.accessToken, w.changes);
    await setAutoUpload(u.userId, false);
    await processUploads(stravaEnv, {}, Date.now() + 31_000);
    expect(fake.sends).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'skipped', last_error: 'auto_upload_off' });
  });

  it('never uploads imported, live or deleted workouts, nor Health activities', async () => {
    const u = await connectedUser();
    const hevy = workoutRows({ exerciseId: u.exerciseId, source: 'hevy', sets: [{ weight_kg: 50, reps: 5 }] });
    const live = workoutRows({ exerciseId: u.exerciseId, endedAt: null, sets: [{ weight_kg: 50, reps: 5 }] });
    const deleted = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    deleted.changes[0]!.row.deleted_at = new Date().toISOString();
    const now = new Date().toISOString();
    const healthRun = { table: 'activities', row: {
      id: crypto.randomUUID(), hk_uuid: crypto.randomUUID(), type: 'run', started_at: new Date(Date.now() - 1_800_000).toISOString(),
      ended_at: now, distance_m: 5000, updated_at: now,
    } };
    const res = await push(u.accessToken, [...hevy.changes, ...live.changes, ...deleted.changes, healthRun]);
    expect(res.status).toBe(200);
    expect((await res.json<{ rejected: unknown[] }>()).rejected).toEqual([]);
    expect(fake.sends).toHaveLength(0);
    expect((await env.DB.prepare('SELECT COUNT(*) AS n FROM strava_uploads WHERE user_id = ?').bind(u.userId).first<{ n: number }>())!.n).toBe(0);
  });

  it('never blocks the sync: without the key nothing is queued, and a gateway failure only defers', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    expect((await push(u.accessToken, w.changes, noKeyEnv)).status).toBe(200);
    expect(await uploadRow(w.workoutId)).toBeNull();
    const w2 = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.tokenOverrides.push(() => { throw new TypeError('network down'); });
    expect((await push(u.accessToken, w2.changes)).status).toBe(200);
    expect(await uploadRow(w2.workoutId)).toMatchObject({ status: 'pending', last_error: 'network' });
  });

  it('waits for the cron after a full push (a split push may still be sending sets)', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    const filler = Array.from({ length: 500 - w.changes.length }, () => {
      const id = crypto.randomUUID();
      return { table: 'body_measurements', row: { id, kind: 'weight', value: 80, unit: 'kg', source: 'manual', at: new Date().toISOString(), updated_at: new Date().toISOString() } };
    });
    await push(u.accessToken, [...w.changes, ...filler]);
    expect(fake.sends).toHaveLength(0);
    const row = await uploadRow(w.workoutId);
    expect(row?.status).toBe('pending');
    await runCron(STRAVA_CRON, Date.now() + 6 * 60_000);
    expect(fake.uploads).toHaveLength(1);
  });
});

describe('retries and gateway answers', () => {
  async function pendingAfter(answer: () => Response) {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.tokenOverrides.push(answer);
    const before = Date.now();
    await push(u.accessToken, w.changes);
    return { u, w, before };
  }

  it('honours 503 retry_after without spending an attempt, then the cron uploads it', async () => {
    const { w, before } = await pendingAfter(() => Response.json({ error: 'strava_unavailable', retry_after: 120 }, { status: 503 }));
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({ status: 'pending', attempts: 0, last_error: 'strava_unavailable' });
    expect(row.next_attempt_at!).toBeGreaterThanOrEqual(before + 120_000);
    await runCron(STRAVA_CRON, Date.now() + 60_000); // too early
    expect(fake.sends).toHaveLength(0);
    await runCron(STRAVA_CRON, Date.now() + 125_000);
    expect(fake.uploads).toHaveLength(1);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', attempts: 1 });
  });

  it('honours the gateway 429 retry_after', async () => {
    const { w, before } = await pendingAfter(() => Response.json({ error: 'rate_limited' }, { status: 429, headers: { 'Retry-After': '45' } }));
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({ status: 'pending', last_error: 'rate_limited' });
    expect(row.next_attempt_at!).toBeGreaterThanOrEqual(before + 45_000);
  });

  it('marks 404 not_connected as skipped and asks the app for a reconnect', async () => {
    const { u, w } = await pendingAfter(() => Response.json({ error: 'not_connected' }, { status: 404 }));
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'skipped', last_error: 'not_connected' });
    const conn = await env.DB.prepare('SELECT needs_reconnect, checked_at FROM strava_connections WHERE user_id = ?').bind(u.userId)
      .first<{ needs_reconnect: string; checked_at: number }>();
    expect(conn).toEqual({ needs_reconnect: 'not_connected', checked_at: 0 });
  });

  it('marks 403 insufficient_scope as skipped, and status reports needs_reconnect', async () => {
    const u = await connectedUser();
    fake.link(u.userId, { scopes: ['read'] }); // the athlete reconnected without activity:write
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'skipped', last_error: 'insufficient_scope' });
    expect(await (await call(u.accessToken, '/v1/strava')).json()).toMatchObject({ connected: true, needs_reconnect: true });
  });

  it('backs off on Strava 5xx and gives up after MAX_ATTEMPTS, never falling back to a manual activity', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    for (let i = 0; i < MAX_ATTEMPTS; i++) fake.uploadOverrides.push(() => Response.json({ message: 'Server Error' }, { status: 500 }));
    const start = Date.now();
    await push(u.accessToken, w.changes);
    let row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({ status: 'pending', attempts: 1 });
    expect(row.next_attempt_at! - start).toBeGreaterThanOrEqual(60_000);
    let t = start;
    for (let i = 1; i < MAX_ATTEMPTS; i++) {
      t = row.next_attempt_at! + 1;
      await processUploads(stravaEnv, {}, t);
      row = (await uploadRow(w.workoutId))!;
    }
    expect(row).toMatchObject({ status: 'failed', attempts: MAX_ATTEMPTS, next_attempt_at: null });
    expect(row.last_error).toContain('HTTP 500');
    expect(fake.uploads).toHaveLength(MAX_ATTEMPTS);
    expect(fake.creates).toHaveLength(0);
  });

  it('falls back to a manual activity when Strava refuses the file on the upload (a 4xx)', async () => {
    const u = await connectedUser();
    await env.DB.prepare("UPDATE user_settings SET timezone = 'Australia/Sydney' WHERE id = ?").bind(u.userId).run();
    const w = workoutRows({ exerciseId: u.exerciseId, name: 'Push day', startedAt: '2099-01-01T21:30:00.000Z',
      endedAt: '2099-01-01T22:30:00.000Z', sets: [{ weight_kg: 60, reps: 8 }] });
    fake.uploadOverrides.push(() => Response.json({ message: 'Bad Request', errors: [{ resource: 'Upload', field: 'file', code: 'invalid' }] }, { status: 400 }));
    await push(u.accessToken, w.changes);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.creates).toHaveLength(1);
    expect(Object.fromEntries(fake.creates[0]!.form!)).toEqual({
      name: 'Push day', sport_type: 'WeightTraining', start_date_local: '2099-01-02T08:30:00Z', elapsed_time: '3600',
      description: 'Bench Press 8 @ 60 kg\n\nLogged with Eddy', trainer: '1',
    });
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({ status: 'done', attempts: 1, sent_as: 'manual', strava_upload_id: null, last_error: null });
    expect(row.strava_activity_id).toBe(String(fake.activities[0]!.id));
    expect(row.file_error).toContain('HTTP 400');
  });

  it('fails when Strava refuses the manual activity too (it will not fix itself)', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.uploadOverrides.push(() => Response.json({ message: 'Bad Request' }, { status: 400 }));
    fake.stravaOverrides.push(() => Response.json({ message: 'Bad Request', errors: [{ field: 'sport_type' }] }, { status: 400 }));
    await push(u.accessToken, w.changes);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'failed', attempts: 1, sent_as: 'manual' });
  });

  it('pauses every send on a Strava 429 until the rate-limit window resets', async () => {
    const u = await connectedUser();
    const a = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.uploadOverrides.push(() => new Response('{}', { status: 429, headers: { 'X-RateLimit-Limit': '200,2000', 'X-RateLimit-Usage': '201,300' } }));
    await push(u.accessToken, a.changes);
    const row = (await uploadRow(a.workoutId))!;
    expect(row).toMatchObject({ status: 'pending', attempts: 0, last_error: 'strava_rate_limited', sent_as: null });
    const b = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, b.changes);
    expect(fake.uploads).toHaveLength(1); // b waits too
    await runCron(STRAVA_CRON, row.next_attempt_at! + 1);
    expect(fake.uploads).toHaveLength(3);
    expect(fake.creates).toHaveLength(0);
    expect(await uploadRow(b.workoutId)).toMatchObject({ status: 'done' });
  });

  it('the cron sweep sends due rows of every user; the nightly cron leaves them alone', async () => {
    const a = await connectedUser();
    const b = await connectedUser();
    const wa = workoutRows({ exerciseId: a.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    const wb = workoutRows({ exerciseId: b.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.tokenOverrides.push(() => Response.json({ error: 'strava_unavailable', retry_after: 10 }, { status: 503 }));
    await push(a.accessToken, wa.changes);
    fake.tokenOverrides.push(() => Response.json({ error: 'strava_unavailable', retry_after: 10 }, { status: 503 }));
    await push(b.accessToken, wb.changes);
    // The nightly cron queues snapshots: a no-op producer, since Miniflare would deliver real messages in the background.
    const noQueue = { send: async () => {}, sendBatch: async () => {} } as unknown as Env['SNAPSHOT_QUEUE'];
    await runCron('0 17 * * *', Date.now() + 60_000, { ...stravaEnv, SNAPSHOT_QUEUE: noQueue });
    expect(fake.sends).toHaveLength(0);
    await runCron(STRAVA_CRON, Date.now() + 60_000);
    expect(fake.uploads).toHaveLength(2);
    expect(await uploadRow(wa.workoutId)).toMatchObject({ status: 'done' });
    expect(await uploadRow(wb.workoutId)).toMatchObject({ status: 'done' });
  });

  it('the cron does nothing without the key', async () => {
    const { w } = await pendingAfter(() => Response.json({ error: 'strava_unavailable', retry_after: 1 }, { status: 503 }));
    const calls = fake.calls.length;
    await runCron(STRAVA_CRON, Date.now() + 60_000, noKeyEnv);
    expect(fake.calls).toHaveLength(calls);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'pending' });
  });
});

describe('Claude-logged workouts', () => {
  it('uploads a Claude-logged workout that ended after the user connected, under the same rules', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, source: 'claude', name: 'Evening lift', sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.uploads[0]!.upload!.fields.name).toBe('Evening lift');
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done' });
  });

  it('log_workout over MCP queues the session and sends it after the response; an older session is not backfilled', async () => {
    const u = await connectedUser();
    const ctx = createExecutionContext();
    const client = await connectDirectWith(u.userId, stravaEnv, ctx);
    const res = await callJson<{ workout: { id: string } }>(client, 'log_workout', {
      name: 'Told Claude', started_at: new Date(Date.now() - 50 * 60_000).toISOString(), ended_at: new Date(Date.now() - 5 * 60_000).toISOString(),
      exercises: [{ exercise_id: u.exerciseId, sets: [{ weight_kg: 70, reps: 5 }, { weight_kg: 70, reps: 5 }] }],
    });
    const old = await callJson<{ workout: { id: string } }>(client, 'log_workout', {
      name: 'Last week', started_at: new Date(Date.now() - 7 * 86_400_000).toISOString(),
      ended_at: new Date(Date.now() - 7 * 86_400_000 + 3_600_000).toISOString(),
      exercises: [{ exercise_id: u.exerciseId, sets: [{ weight_kg: 70, reps: 5 }] }],
    });
    await client.close();
    await waitOnExecutionContext(ctx);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.uploads[0]!.upload!.fields).toMatchObject({ name: 'Told Claude', description: 'Bench Press 2×5 @ 70 kg\n\nLogged with Eddy' });
    expect(fake.uploads[0]!.upload!.file.sets).toEqual([1, 2].map(() => ({ exercise_type: expect.any(String), repetitions: 5, weight: 70 })));
    expect(await uploadRow(res.workout.id)).toMatchObject({ status: 'done' });
    expect(await uploadRow(old.workout.id)).toBeNull();
  });

  it('log_workout without a Strava connection calls nothing', async () => {
    const u = await createTestUser();
    const exerciseId = `ex-${crypto.randomUUID()}`;
    await insertExercise(u.userId, exerciseId);
    const ctx = createExecutionContext();
    const client = await connectDirectWith(u.userId, stravaEnv, ctx);
    const res = await callJson<{ workout: { id: string } }>(client, 'log_workout', {
      exercises: [{ exercise_id: exerciseId, sets: [{ weight_kg: 70, reps: 5 }] }],
    });
    await client.close();
    await waitOnExecutionContext(ctx);
    expect(fake.calls).toHaveLength(0);
    expect(await uploadRow(res.workout.id)).toBeNull();
  });
});

describe('duplicate check after an ambiguous send', () => {
  const START = '2099-03-04T07:15:00.000Z';
  const END = '2099-03-04T08:15:00.000Z';
  async function lostOnce(how: Parameters<FakeServices['loseNextUpload']>[0], link: Parameters<FakeServices['link']>[1] = {}) {
    const u = await connectedUser(link);
    const w = workoutRows({ exerciseId: u.exerciseId, name: 'Pull day', startedAt: START, endedAt: END, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.loseNextUpload(how);
    await push(u.accessToken, w.changes);
    const row = (await uploadRow(w.workoutId))!;
    return { u, w, row };
  }

  for (const how of ['network', 'timeout', 502, 'no_id'] as const) {
    it(`finds the activity Strava made when the upload's answer was lost (${how}) and does not upload again`, async () => {
      const { w, row } = await lostOnce(how);
      expect(row).toMatchObject({ status: 'pending', attempts: 1, strava_upload_id: null });
      expect(row.sent_at).not.toBeNull();
      expect(fake.activities).toHaveLength(1);
      expect(fake.lookups).toHaveLength(0); // a first attempt never looks
      expect(fake.polls).toHaveLength(0);

      await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
      expect(fake.uploads).toHaveLength(1);
      expect(fake.lookups).toHaveLength(1);
      const q = fake.lookups[0]!.query;
      const start = Date.parse(START) / 1000;
      expect(Number(q.get('after'))).toBeLessThanOrEqual(start - 60);
      expect(Number(q.get('before'))).toBeGreaterThanOrEqual(start + 60);
      expect(q.get('per_page')).toBe('200');
      expect(fake.lookups[0]!.auth).toMatch(/^Bearer access-/);
      expect(await uploadRow(w.workoutId)).toMatchObject({
        status: 'done', strava_activity_id: String(fake.activities[0]!.id), dedupe_check: 'matched', sent_as: 'file',
      });
    });
  }

  it('matches when the athlete’s Strava time zone is not the one set in Eddy', async () => {
    fake.athleteTimeZone = 'America/Los_Angeles';
    const { w, row } = await lostOnce('network');
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.uploads).toHaveLength(1);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', dedupe_check: 'matched' });
  });

  it('sends again when the check finds nothing (the lost request never reached Strava)', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, name: 'Pull day', startedAt: START, endedAt: END, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.uploadOverrides.push(() => { throw new TypeError('Network connection lost'); });
    await push(u.accessToken, w.changes);
    const row = (await uploadRow(w.workoutId))!;
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.lookups).toHaveLength(1);
    expect(fake.uploads).toHaveLength(2);
    expect(fake.activities).toHaveLength(1);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', dedupe_check: 'not_found', strava_activity_id: String(fake.activities[0]!.id),
    });
  });

  it('does not take another activity at the same time for this one', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, name: 'Pull day', startedAt: START, endedAt: END, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.uploadOverrides.push(() => { throw new TypeError('Network connection lost'); });
    await push(u.accessToken, w.changes);
    fake.activities.push({ id: 41, name: 'Morning Run', sport_type: 'Run', start_date: '2099-03-04T07:15:00Z',
      start_date_local: startDateLocal(START, 'Australia/Sydney'), elapsed_time: 1800, manual: false });
    const row = (await uploadRow(w.workoutId))!;
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.uploads).toHaveLength(2);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', dedupe_check: 'not_found', strava_activity_id: String(fake.activities[1]!.id),
    });
  });

  it('matches on the same start and sport type when the athlete renamed the activity on Strava', async () => {
    const { w, row } = await lostOnce(502);
    fake.activities[0]!.name = 'Back and biceps';
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.uploads).toHaveLength(1);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', dedupe_check: 'matched' });
  });

  it('without activity:read it cannot check: it uploads again, and Strava answers with its duplicate', async () => {
    const { w, row } = await lostOnce('network', { scopes: ['read', 'activity:write'] });
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.lookups).toHaveLength(0);
    expect(fake.uploads).toHaveLength(2);
    expect(fake.uploads[1]!.upload!.fields.external_id).toBe(fake.uploads[0]!.upload!.fields.external_id);
    expect(fake.creates).toHaveLength(0);
    expect(fake.activities).toHaveLength(1);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', dedupe_check: 'strava_duplicate', strava_activity_id: String(fake.activities[0]!.id), sent_as: 'file',
    });
  });

  it('waits instead of sending blind when the check itself fails, then finds the activity', async () => {
    const { w, row } = await lostOnce('network');
    fake.listOverrides.push(() => Response.json({ message: 'Server Error' }, { status: 500 }));
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.uploads).toHaveLength(1);
    const after = (await uploadRow(w.workoutId))!;
    expect(after).toMatchObject({ status: 'pending', attempts: 2 });
    expect(after.last_error).toContain('HTTP 500');
    await processUploads(stravaEnv, {}, after.next_attempt_at! + 1);
    expect(fake.uploads).toHaveLength(1);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', dedupe_check: 'matched' });
  });

  it('a Strava 429 on the check waits for the read window, without spending an attempt', async () => {
    const { w, row } = await lostOnce('network');
    fake.listOverrides.push(() => new Response('{}', { status: 429, headers: {
      'X-RateLimit-Limit': '600,6000', 'X-RateLimit-Usage': '20,300', 'X-ReadRateLimit-Limit': '300,3000', 'X-ReadRateLimit-Usage': '20,3000',
    } }));
    const t = row.next_attempt_at! + 1;
    await processUploads(stravaEnv, {}, t);
    expect(fake.uploads).toHaveLength(1);
    const after = (await uploadRow(w.workoutId))!;
    expect(after).toMatchObject({ status: 'pending', attempts: 1, last_error: 'strava_rate_limited' });
    expect(after.next_attempt_at).toBe(Math.floor(t / 86_400_000) * 86_400_000 + 86_400_000 + 5_000);
  });

  it('a definite refusal needs no check: after a Strava 429 the retry uploads without looking', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.uploadOverrides.push(() => new Response('{}', { status: 429 }));
    await push(u.accessToken, w.changes);
    const row = (await uploadRow(w.workoutId))!;
    expect(row.sent_at).toBeNull();
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.lookups).toHaveLength(0);
    expect(fake.uploads).toHaveLength(2);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', dedupe_check: null });
  });

  it('a worker cut off after sending (no outcome recorded) leaves the row to be checked, not sent twice', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, name: 'Legs', startedAt: START, endedAt: END, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes, noKeyEnv);
    await enqueueFinishedWorkouts(env.DB, u.userId, [w.workoutId]);
    // What a worker leaves behind when it stops after Strava answered but before it wrote the upload id or "done".
    const t = Date.now();
    await env.DB.prepare('UPDATE strava_uploads SET attempts = 1, sent_at = ?, next_attempt_at = ? WHERE workout_id = ?')
      .bind(t, t + LEASE_MS, w.workoutId).run();
    fake.activities.push({ id: 42, name: 'Legs', sport_type: 'WeightTraining', start_date: '2099-03-04T07:15:00Z',
      start_date_local: startDateLocal(START, 'Australia/Sydney'), elapsed_time: 3600, manual: false });
    await processUploads(stravaEnv, {}, t + 1000);
    expect(fake.lookups).toHaveLength(0); // still leased
    await processUploads(stravaEnv, {}, t + LEASE_MS + 1);
    expect(fake.sends).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', strava_activity_id: '42', dedupe_check: 'matched' });
  });
});

describe('strength file processing', () => {
  async function pushed(sets = [{ weight_kg: 50, reps: 5 }]) {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets });
    await push(u.accessToken, w.changes);
    return { u, w, row: (await uploadRow(w.workoutId))! };
  }

  it('a file still processing after the polls stays pending, uncounted, and the next run polls instead of uploading', async () => {
    fake.processingPolls = POLLS_AFTER_UPLOAD; // processing at every poll of the first run
    const before = Date.now();
    const { w, row } = await pushed();
    expect(fake.polls).toHaveLength(POLLS_AFTER_UPLOAD);
    expect(row).toMatchObject({ status: 'pending', attempts: 0, last_error: 'strava_processing', strava_upload_id: '9007199254740993' });
    expect(row.sent_at).not.toBeNull();
    expect(row.next_attempt_at!).toBeGreaterThanOrEqual(before + PROCESSING_RETRY_MS);
    await processUploads(stravaEnv, {}, row.next_attempt_at! - 1); // not yet
    expect(fake.polls).toHaveLength(POLLS_AFTER_UPLOAD);
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.polls).toHaveLength(POLLS_AFTER_UPLOAD + 1);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.lookups).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', attempts: 1, strava_activity_id: String(fake.activities[0]!.id), sent_as: 'file', last_error: null,
    });
  });

  it('a file being processed is seen through even when auto-upload is turned off meanwhile', async () => {
    fake.processingPolls = POLLS_AFTER_UPLOAD; // processing at every poll of the first run
    const { u, w, row } = await pushed();
    await setAutoUpload(u.userId, false);
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', sent_as: 'file' });
  });

  it('a processing error naming an activity means the workout is on Strava already: done, nothing sent again', async () => {
    fake.fileErrors.push('eddy-x.json duplicate of activity 21234316');
    const { w } = await pushed();
    expect(fake.creates).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', strava_activity_id: '21234316', dedupe_check: 'strava_duplicate', sent_as: 'file', file_error: null,
    });
  });

  it('a duplicate Strava reports on the upload itself (a 400 upload status, with HTML) is done too', async () => {
    fake.uploadOverrides.push(() => uploadResponse({
      id: '77', error: "eddy-x.json duplicate of <a href='/activities/5550001' target='_blank'>activity 5550001</a>",
      status: 'There was an error processing your activity.',
    }, 400));
    const { w } = await pushed();
    expect(fake.polls).toHaveLength(0);
    expect(fake.creates).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', strava_activity_id: '5550001', dedupe_check: 'strava_duplicate' });
  });

  it('falls back to a manual activity, once, when Strava cannot process the file', async () => {
    fake.fileErrors.push('Unknown exercise_type NOT_A_TYPE');
    const { w } = await pushed();
    expect(fake.uploads).toHaveLength(1);
    expect(fake.creates).toHaveLength(1);
    expect(fake.creates[0]!.form!.get('description')).toBe('Bench Press 5 @ 50 kg\n\nLogged with Eddy');
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', sent_as: 'manual', file_error: 'Unknown exercise_type NOT_A_TYPE', strava_upload_id: null,
      strava_activity_id: String(fake.activities[0]!.id),
    });
  });

  it('a fallback create whose answer was lost is checked, never uploaded again, and not created twice', async () => {
    fake.fileErrors.push('Unknown exercise_type NOT_A_TYPE');
    fake.loseNextCreate('network');
    const { w, row } = await pushed();
    expect(row).toMatchObject({ status: 'pending', sent_as: 'manual', strava_upload_id: null });
    expect(row.sent_at).not.toBeNull();
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.creates).toHaveLength(1);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', sent_as: 'manual', dedupe_check: 'matched' });
  });

  it('a workout without a set the file can hold goes as a manual activity', async () => {
    const u = await connectedUser();
    const runId = `ex-${crypto.randomUUID()}`;
    await insertExercise(u.userId, runId, { name: 'Treadmill', category: 'cardio', tracking: 'distance_duration' });
    const w = workoutRows({ exerciseId: runId, sets: [{ distance_m: 2000 }] });
    await push(u.accessToken, w.changes);
    expect(fake.uploads).toHaveLength(0);
    expect(fake.creates).toHaveLength(1);
    expect(fake.creates[0]!.form!.get('description')).toBe('Treadmill 2 km\n\nLogged with Eddy');
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', sent_as: 'manual', file_error: 'no set the strength file can hold' });
  });

  it('a 401 on the upload retries the file, never the manual activity', async () => {
    fake.uploadOverrides.push(() => Response.json({ message: 'Authorization Error' }, { status: 401 }));
    const { w, row } = await pushed();
    expect(fake.creates).toHaveLength(0);
    expect(row).toMatchObject({ status: 'pending', attempts: 1, sent_as: null, sent_at: null });
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.tokenCalls).toHaveLength(2); // the cached token was dropped
    expect(fake.uploads).toHaveLength(2);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', sent_as: 'file' });
  });

  it('a Strava 429 on a poll pauses the sends; the next run polls the stored upload', async () => {
    fake.pollOverrides.push(() => new Response('{}', { status: 429 }));
    const { w, row } = await pushed();
    expect(row).toMatchObject({ status: 'pending', attempts: 0, last_error: 'strava_rate_limited', strava_upload_id: '9007199254740993' });
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.polls).toHaveLength(2);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', sent_as: 'file' });
  });

  it('a failed poll keeps the upload (counted); one Strava does not know is forgotten, checked and sent again', async () => {
    fake.pollOverrides.push(() => Response.json({ message: 'Server Error' }, { status: 500 }));
    const { w, row } = await pushed();
    expect(row).toMatchObject({ status: 'pending', attempts: 1, strava_upload_id: '9007199254740993' });
    fake.pollOverrides.push(() => Response.json({ message: 'Record Not Found' }, { status: 404 }));
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    const after = (await uploadRow(w.workoutId))!;
    expect(after).toMatchObject({ status: 'pending', attempts: 2, strava_upload_id: null });
    expect(after.sent_at).not.toBeNull();
    await processUploads(stravaEnv, {}, after.next_attempt_at! + 1);
    expect(fake.lookups).toHaveLength(1);
    expect(fake.uploads).toHaveLength(2);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', dedupe_check: 'not_found', sent_as: 'file' });
  });

  it('sends every working set in order: kilograms, whole reps and seconds, one row per side, no warm-ups', async () => {
    const u = await connectedUser();
    await env.DB.prepare("UPDATE user_settings SET units = 'imperial' WHERE id = ?").bind(u.userId).run();
    const ids = { lunge: `ex-${crypto.randomUUID()}`, dip: `ex-${crypto.randomUUID()}`, plank: `ex-${crypto.randomUUID()}` };
    await insertExercise(u.userId, ids.lunge, { name: 'Lunge', tracking: 'reps_per_side' });
    await insertExercise(u.userId, ids.dip, { name: 'Dip', tracking: 'bodyweight_reps', category: 'calisthenics' });
    await insertExercise(u.userId, ids.plank, { name: 'Side plank', tracking: 'hold_per_side' });
    const w = workoutRows({
      exerciseId: u.exerciseId, sets: [{ type: 'warmup', weight_kg: 20, reps: 10 }, { weight_kg: 62.5, reps: 8 }],
      more: [
        { exerciseId: ids.lunge, sets: [{ side: 'left', weight_kg: 12, reps: 10 }, { side: 'right', weight_kg: 12, reps: 10 }] },
        { exerciseId: ids.dip, sets: [{ reps: 8, added_kg: 10 }, { reps: 6, assist_kg: 15 }, { reps: 5 }] },
        { exerciseId: ids.plank, sets: [{ side: 'left', hold_s: 30.4 }, { side: 'right', hold_s: 30.4 }] },
      ],
    });
    await push(u.accessToken, w.changes);
    const { file } = fake.uploads[0]!.upload!;
    expect(file.sets.map(({ exercise_type: _t, ...rest }) => rest)).toEqual([
      { repetitions: 8, weight: 62.5 },
      { repetitions: 10, weight: 12 },
      { repetitions: 8, weight: 10 },
      { repetitions: 6 },
      { repetitions: 5 },
      { duration: 30 },
    ]);
    expect(file.sets.every((s) => typeof s.exercise_type === 'string' && s.exercise_type.length > 0)).toBe(true);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', sent_as: 'file' });
  });
});

describe('concurrency and limits', () => {
  it('a worker whose lease ran out does not send a row another worker has since taken', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes, noKeyEnv);
    await enqueueFinishedWorkouts(env.DB, u.userId, [w.workoutId]);
    let second: Awaited<ReturnType<typeof processUploads>> | undefined;
    // Worker A stalls in its token call until its lease has run out; worker B claims the row and sends it.
    fake.tokenOverrides.push(async () => {
      second = await processUploads(stravaEnv, {}, Date.now() + LEASE_MS + 1_000);
      return Response.json({ access_token: 'access-A', expires_at: Math.floor(Date.now() / 1000) + 3600, athlete_id: 777,
        scopes: ['read', 'activity:read', 'activity:write'] });
    });
    const first = await processUploads(stravaEnv);
    expect(second).toMatchObject({ uploaded: 1 });
    expect(first).toMatchObject({ uploaded: 0, deferred: 1 });
    expect(fake.sends).toHaveLength(1);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done' });
  });

  it('the budgets cover the costliest row, and the polls stay at least a second apart', () => {
    expect(SUBREQUEST_BUDGET).toBeLessThanOrEqual(50);
    // token, duplicate check, upload, the polls, the manual fallback, the hide from the feed
    expect(EXTERNAL_CALLS_PER_ROW).toBe(5 + POLLS_AFTER_UPLOAD);
    expect(CRON_BATCH * EXTERNAL_CALLS_PER_ROW).toBeLessThanOrEqual(SUBREQUEST_BUDGET);
    expect(HOOK_BATCH * EXTERNAL_CALLS_PER_ROW).toBeLessThanOrEqual(SUBREQUEST_BUDGET);
    // D1: the claim, then every row at its costliest; the purges after the sweep keep their share of the 15-minute run.
    // The cron also queues ended GTG days and claims twice (workouts, then GTG days).
    expect(GTG_ENQUEUE_QUERIES + CLAIM_QUERIES + CRON_BATCH * D1_QUERIES_PER_ROW).toBeLessThanOrEqual(CRON_QUERY_BUDGET);
    expect(CRON_QUERY_BUDGET + 1 + PURGES_PER_CRON).toBeLessThanOrEqual(QUARTER_HOUR_QUERY_BUDGET);
    expect(1 + HOOK_BATCH * D1_QUERIES_PER_ROW).toBeLessThanOrEqual(HOOK_QUERY_BUDGET);
    expect(CRON_BATCH).toBeGreaterThanOrEqual(1);
    expect(HOOK_BATCH).toBeGreaterThanOrEqual(1);
    expect(POLL_INTERVAL_MS).toBeGreaterThanOrEqual(1_000);
    // The waits of the send after a sync (1 s, 2 s, … per row) leave most of waitUntil's 30 s for the calls.
    const waits = HOOK_BATCH * POLL_INTERVAL_MS * ((POLLS_AFTER_UPLOAD * (POLLS_AFTER_UPLOAD + 1)) / 2);
    expect(waits).toBeLessThanOrEqual(10_000);
  });

  it('no path costs a row more than D1_QUERIES_PER_ROW queries, and the costliest costs exactly that', async () => {
    let n = 0;
    async function due(sentAt = false, visibility?: Record<string, string>) {
      const u = await connectedUser();
      if (visibility) await setVisibility(u.userId, visibility);
      // The fake Strava is one account: distinct starts keep each duplicate check from matching another row's activity.
      const w = workoutRows({ exerciseId: u.exerciseId, startedAt: new Date(Date.now() - 100 * 60_000 + n++ * 5 * 60_000).toISOString(),
        sets: [{ weight_kg: 50, reps: 5 }] });
      await push(u.accessToken, w.changes, noKeyEnv);
      await enqueueFinishedWorkouts(env.DB, u.userId, [w.workoutId]);
      if (sentAt) await env.DB.prepare('UPDATE strava_uploads SET sent_at = 1 WHERE workout_id = ?').bind(w.workoutId).run();
      return { u, w };
    }
    /** Queries one processUploads run makes for this row, less its one claim. */
    async function rowQueries(d: { u: { userId: string }; w: { workoutId: string } }, at = Date.now()): Promise<number> {
      const counted = countQueries(env.DB);
      const report = await processUploads({ ...stravaEnv, DB: counted.db }, { userId: d.u.userId, workoutIds: [d.w.workoutId] }, at);
      expect(Object.values(report).reduce((a, b) => a + b)).toBe(1);
      return counted.queries - 1;
    }
    const at = async (d: { w: { workoutId: string } }) => (await uploadRow(d.w.workoutId))!.next_attempt_at! + 1;
    const cost: Record<string, number> = {};
    fake.processingPolls = POLLS_AFTER_UPLOAD - 1;
    cost.readyAfterPolls = await rowQueries(await due());
    cost.checkThenUpload = await rowQueries(await due(true));
    fake.fileErrors.push('Unknown exercise_type NOT_A_TYPE');
    cost.refusedThenManual = await rowQueries(await due());
    fake.fileErrors.push('Unknown exercise_type NOT_A_TYPE');
    cost.checkRefusedThenManual = await rowQueries(await due(true));
    // Hidden from the feed: the costliest path costs no more (see below).
    fake.fileErrors.push('Unknown exercise_type NOT_A_TYPE');
    cost.refusedThenManualHidden = await rowQueries(await due(false, { strength: 'hidden' }));
    fake.processingPolls = POLLS_AFTER_UPLOAD;
    const slow = await due();
    cost.stillProcessing = await rowQueries(slow);
    cost.resumedPoll = await rowQueries(slow, await at(slow));
    fake.fileErrors.push('Unknown exercise_type NOT_A_TYPE');
    const refused = await due();
    await rowQueries(refused);
    cost.resumedPollThenManual = await rowQueries(refused, await at(refused));
    // Hidden from the feed: the hide adds no query. hide_from_home rides on the mark before the send, `hidden` on the
    // outcome, and a resumed row hides from its stored hide_from_home without reading the preferences or the workout.
    fake.fileErrors.push('Unknown exercise_type NOT_A_TYPE');
    const hiddenSlow = await due(false, { strength: 'hidden', mobility: 'feed' });
    await rowQueries(hiddenSlow);
    cost.resumedPollThenManualHidden = await rowQueries(hiddenSlow, await at(hiddenSlow));
    // A hide that failed (a 5xx) leaves the row pending with its activity: the retry only hides, and records the outcome.
    fake.processingPolls = 0;
    fake.hideOverrides.push(() => Response.json({ message: 'Bad Gateway' }, { status: 502 }));
    const hideLeft = await due(false, { strength: 'hidden' });
    cost.readyThenHideFailed = await rowQueries(hideLeft);
    fake.hideOverrides.push(() => Response.json({ message: 'Bad Gateway' }, { status: 502 }));
    cost.hideRetryFailed = await rowQueries(hideLeft, await at(hideLeft));
    cost.hideRetry = await rowQueries(hideLeft, await at(hideLeft));
    expect(await uploadRow(hideLeft.w.workoutId)).toMatchObject({ status: 'done', hidden: 'done' });
    expect(cost).toEqual({
      readyAfterPolls: 6, checkThenUpload: 6, refusedThenManual: 8, checkRefusedThenManual: 8, stillProcessing: 6, resumedPoll: 2,
      resumedPollThenManual: 6, refusedThenManualHidden: 8, resumedPollThenManualHidden: 6, readyThenHideFailed: 6,
      hideRetryFailed: 1, hideRetry: 1,
    });
    expect(Math.max(...Object.values(cost))).toBe(D1_QUERIES_PER_ROW);
  });

  it('a cron sweep stays within the Workers free plan subrequest limit, even when every row takes the costliest path', async () => {
    const ids: string[] = [];
    for (let i = 0; i < CRON_BATCH + 3; i++) {
      const u = await connectedUser();
      await setVisibility(u.userId, { strength: 'hidden' });   // the costliest row also hides its activity
      // The fake Strava is one account: keep each session distinct so no check matches another user's activity.
      const w = workoutRows({ exerciseId: u.exerciseId, name: `Session ${i}`,
        startedAt: new Date(Date.now() - 100 * 60_000 + i * 3 * 60_000).toISOString(), sets: [{ weight_kg: 50, reps: 5 }] });
      await push(u.accessToken, w.changes, noKeyEnv);
      await enqueueFinishedWorkouts(env.DB, u.userId, [w.workoutId]);
      ids.push(w.workoutId);
    }
    const marks = ids.map(() => '?').join(', ');
    await env.DB.prepare(`UPDATE strava_uploads SET sent_at = 1, attempts = 1 WHERE workout_id IN (${marks})`).bind(...ids).run();
    // Storage is shared across this file's tests: rows other tests left pending must not take this sweep's slots.
    await env.DB.prepare(`UPDATE strava_uploads SET status = 'skipped', next_attempt_at = NULL WHERE status = 'pending' AND workout_id NOT IN (${marks})`)
      .bind(...ids).run();
    // Every row: a duplicate check, an upload still processing at the first poll, refused at the last, then a manual
    // create, then the hide from the feed.
    fake.processingPolls = POLLS_AFTER_UPLOAD - 1;
    fake.fileErrors = ids.map(() => 'Unknown exercise_type NOT_A_TYPE');
    // The deletion purges share the run: a full set of due steps runs after the sweep.
    const gone = `deleted-${crypto.randomUUID()}`;
    const t = Date.now();
    await env.DB.batch(['strava', 'oauth', 'photos'].slice(0, PURGES_PER_CRON).map((step) => env.DB.prepare(
      'INSERT INTO account_purges (user_id, step, attempts, next_attempt_at, created_at) VALUES (?, ?, 0, ?, ?)',
    ).bind(gone, step, t - 1, new Date(t).toISOString())));
    fake.calls = [];
    const counted = countQueries(env.DB);
    await runCron(STRAVA_CRON, t + 1000, { ...stravaEnv, DB: counted.db });
    expect(counted.queries).toBeLessThanOrEqual(QUARTER_HOUR_QUERY_BUDGET);
    expect(fake.external.length).toBeLessThanOrEqual(SUBREQUEST_BUDGET);
    expect(fake.lookups).toHaveLength(CRON_BATCH);
    expect(fake.uploads).toHaveLength(CRON_BATCH);
    expect(fake.polls).toHaveLength(CRON_BATCH * POLLS_AFTER_UPLOAD);
    expect(fake.creates).toHaveLength(CRON_BATCH);
    expect(fake.hides).toHaveLength(CRON_BATCH);
    expect(fake.calls.filter((c) => c.host === 'www.strava.com' || c.path === '/v1/token')).toHaveLength(CRON_BATCH * EXTERNAL_CALLS_PER_ROW);
    expect((await env.DB.prepare('SELECT COUNT(*) AS n FROM account_purges WHERE user_id = ?').bind(gone).first<{ n: number }>())!.n).toBe(0);
    const done = await env.DB.prepare(`SELECT COUNT(*) AS n FROM strava_uploads WHERE status = 'done' AND sent_as = 'manual' AND workout_id IN (${marks})`)
      .bind(...ids).first<{ n: number }>();
    expect(done!.n).toBe(CRON_BATCH);
    // The rows past CRON_BATCH were never claimed: still due, not leased, for the next sweep.
    const waiting = await env.DB.prepare(`SELECT COUNT(*) AS n FROM strava_uploads WHERE status = 'pending' AND claim_id IS NULL AND workout_id IN (${marks})`)
      .bind(...ids).first<{ n: number }>();
    expect(waiting!.n).toBe(3);
  });

  it('a sync push and the send after it stay within the Workers free plan D1 limit, every row on the costliest path', async () => {
    const u = await connectedUser();
    const ws = Array.from({ length: HOOK_BATCH + 1 }, (_, i) => workoutRows({ exerciseId: u.exerciseId,
      startedAt: new Date(Date.now() - 100 * 60_000 + i * 5 * 60_000).toISOString(), sets: [{ weight_kg: 50, reps: 5 }] }));
    fake.processingPolls = POLLS_AFTER_UPLOAD - 1;
    fake.fileErrors = ws.map(() => 'Unknown exercise_type NOT_A_TYPE');
    const counted = countQueries(env.DB);
    expect((await push(u.accessToken, ws.flatMap((w) => w.changes), { ...stravaEnv, DB: counted.db })).status).toBe(200);
    expect(fake.creates).toHaveLength(HOOK_BATCH);
    expect(counted.queries).toBeLessThanOrEqual(50);
  });

  it('the send after a sync handles a few workouts and leaves the rest to the cron', async () => {
    const u = await connectedUser();
    const ws = Array.from({ length: HOOK_BATCH + 2 }, () => workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] }));
    await push(u.accessToken, ws.flatMap((w) => w.changes));
    expect(fake.uploads).toHaveLength(HOOK_BATCH);
    await runCron(STRAVA_CRON, Date.now() + 1000);
    expect(fake.uploads).toHaveLength(HOOK_BATCH + 2);
  });
});
