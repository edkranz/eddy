import { createExecutionContext, createScheduledController, env, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { STRAVA_CRON } from '../src/cron';
import type { Env } from '../src/env';
import worker from '../src/index';
import { enqueueFinishedWorkouts, MAX_ATTEMPTS, processUploads, resetUploadStateForTests } from '../src/strava/uploads';
import { createTestUser } from './helpers';
import {
  call, connect, FakeServices, insertExercise, noKeyEnv, push, setAutoUpload, stravaEnv, uploadRow, workoutRows,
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
  it('uploads a finished app workout right after the push, as a WeightTraining manual activity', async () => {
    const u = await connectedUser();
    await env.DB.prepare("UPDATE user_settings SET timezone = 'Australia/Sydney' WHERE id = ?").bind(u.userId).run();
    const w = workoutRows({ exerciseId: u.exerciseId, name: 'Push day', startedAt: '2099-01-01T21:30:00.000Z',
      endedAt: '2099-01-01T22:30:00.000Z', sets: [{ weight_kg: 60, reps: 8 }, { weight_kg: 60, reps: 8 }, { weight_kg: 60, reps: 8 }] });
    const res = await push(u.accessToken, w.changes);
    expect(res.status).toBe(200);
    expect(fake.creates).toHaveLength(1);
    const form = Object.fromEntries(fake.creates[0]!.form!);
    expect(form).toEqual({
      name: 'Push day', sport_type: 'WeightTraining', start_date_local: '2099-01-02T08:30:00Z', elapsed_time: '3600',
      description: 'Bench Press 3×8 @ 60 kg\n\nLogged with Eddy', trainer: '1',
    });
    expect(fake.creates[0]!.auth).toBe('Bearer access-1');
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', strava_activity_id: '9000000001', attempts: 1, last_error: null });
  });

  it('pushes each workout at most once, whatever is synced again', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes);
    const edited = { ...w.changes[0]!, row: { ...w.changes[0]!.row, name: 'Renamed', updated_at: new Date(Date.now() + 1000).toISOString() } };
    await push(u.accessToken, [edited]);
    await runCron(STRAVA_CRON);
    expect(fake.creates).toHaveLength(1);
    expect((await env.DB.prepare('SELECT COUNT(*) AS n FROM strava_uploads WHERE workout_id = ?').bind(w.workoutId).first<{ n: number }>())!.n).toBe(1);
  });

  it('two workers never send the same row', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes, noKeyEnv); // synced, not queued (no key)
    expect(await enqueueFinishedWorkouts(env.DB, u.userId, [w.workoutId])).toEqual([w.workoutId]);
    expect(await enqueueFinishedWorkouts(env.DB, u.userId, [w.workoutId])).toEqual([]);
    const reports = await Promise.all([processUploads(stravaEnv), processUploads(stravaEnv)]);
    expect(fake.creates).toHaveLength(1);
    expect(reports.map((r) => r.uploaded).sort()).toEqual([0, 1]);
  });

  it('does not upload workouts that ended before the user connected (no backfill)', async () => {
    const u = await connectedUser({ connected_at: Math.floor(Date.now() / 1000) - 60 });
    const w = workoutRows({ exerciseId: u.exerciseId, startedAt: new Date(Date.now() - 2 * 3_600_000).toISOString(),
      endedAt: new Date(Date.now() - 3_600_000).toISOString(), sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, w.changes);
    expect(fake.creates).toHaveLength(0);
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
    expect(fake.creates).toHaveLength(0);
    const next = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, next.changes);
    expect(fake.creates).toHaveLength(1);
  });

  it('skips a queued upload when auto-upload is turned off before it is sent', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.tokenOverrides.push(() => Response.json({ error: 'strava_unavailable', retry_after: 30 }, { status: 503 }));
    await push(u.accessToken, w.changes);
    await setAutoUpload(u.userId, false);
    await processUploads(stravaEnv, {}, Date.now() + 31_000);
    expect(fake.creates).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'skipped', last_error: 'auto_upload_off' });
  });

  it('never uploads imported, Claude-logged, live or deleted workouts, nor Health activities', async () => {
    const u = await connectedUser();
    const hevy = workoutRows({ exerciseId: u.exerciseId, source: 'hevy', sets: [{ weight_kg: 50, reps: 5 }] });
    const claude = workoutRows({ exerciseId: u.exerciseId, source: 'claude', sets: [{ weight_kg: 50, reps: 5 }] });
    const live = workoutRows({ exerciseId: u.exerciseId, endedAt: null, sets: [{ weight_kg: 50, reps: 5 }] });
    const deleted = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    deleted.changes[0]!.row.deleted_at = new Date().toISOString();
    const now = new Date().toISOString();
    const healthRun = { table: 'activities', row: {
      id: crypto.randomUUID(), hk_uuid: crypto.randomUUID(), type: 'run', started_at: new Date(Date.now() - 1_800_000).toISOString(),
      ended_at: now, distance_m: 5000, updated_at: now,
    } };
    const res = await push(u.accessToken, [...hevy.changes, ...claude.changes, ...live.changes, ...deleted.changes, healthRun]);
    expect(res.status).toBe(200);
    expect((await res.json<{ rejected: unknown[] }>()).rejected).toEqual([]);
    expect(fake.creates).toHaveLength(0);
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
    expect(fake.creates).toHaveLength(0);
    const row = await uploadRow(w.workoutId);
    expect(row?.status).toBe('pending');
    await runCron(STRAVA_CRON, Date.now() + 6 * 60_000);
    expect(fake.creates).toHaveLength(1);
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
    expect(fake.creates).toHaveLength(0);
    await runCron(STRAVA_CRON, Date.now() + 125_000);
    expect(fake.creates).toHaveLength(1);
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

  it('backs off on Strava 5xx and gives up after MAX_ATTEMPTS', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    for (let i = 0; i < MAX_ATTEMPTS; i++) fake.stravaOverrides.push(() => Response.json({ message: 'Server Error' }, { status: 500 }));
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
    expect(fake.creates).toHaveLength(MAX_ATTEMPTS);
  });

  it('fails a Strava 4xx at once (it will not fix itself)', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.stravaOverrides.push(() => Response.json({ message: 'Bad Request', errors: [{ field: 'sport_type' }] }, { status: 400 }));
    await push(u.accessToken, w.changes);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'failed', attempts: 1 });
  });

  it('pauses every send on a Strava 429 until the rate-limit window resets', async () => {
    const u = await connectedUser();
    const a = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.stravaOverrides.push(() => new Response('{}', { status: 429, headers: { 'X-RateLimit-Limit': '200,2000', 'X-RateLimit-Usage': '201,300' } }));
    await push(u.accessToken, a.changes);
    const row = (await uploadRow(a.workoutId))!;
    expect(row).toMatchObject({ status: 'pending', attempts: 0, last_error: 'strava_rate_limited' });
    const b = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 50, reps: 5 }] });
    await push(u.accessToken, b.changes);
    expect(fake.creates).toHaveLength(1); // b waits too
    await runCron(STRAVA_CRON, row.next_attempt_at! + 1);
    expect(fake.creates).toHaveLength(3);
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
    await runCron('0 17 * * *', Date.now() + 60_000);
    expect(fake.creates).toHaveLength(0);
    await runCron(STRAVA_CRON, Date.now() + 60_000);
    expect(fake.creates).toHaveLength(2);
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
