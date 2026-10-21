import { createExecutionContext, createScheduledController, env, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from '../src/env';
import worker from '../src/index';
import { countQueries } from '../src/lib/query-count';
import { PURGES_PER_CRON } from '../src/account/purges';
import { QUARTER_HOUR_QUERY_BUDGET, STRAVA_CRON } from '../src/cron';
import { enqueueEndedGtgDays, GTG_ENQUEUE_QUERIES } from '../src/strava/gtg-days';
import {
  CLAIM_QUERIES, CRON_BATCH, D1_QUERIES_PER_ROW, POLLS_AFTER_UPLOAD, processUploads, resetUploadStateForTests, SUBREQUEST_BUDGET,
} from '../src/strava/uploads';
import {
  FakeServices, gtgUploadRows, gtgUser, insertExercise, insertGtgProgram, insertGtgSets, setAutoUpload, setVisibility, stravaEnv,
} from './strava-helpers';

let fake: FakeServices;
beforeEach(() => {
  resetUploadStateForTests();
  fake = new FakeServices().install();
});
afterEach(() => vi.restoreAllMocks());

// Mon 2 Nov 2026 in Sydney (AEDT, +11): the window 08:00–16:00 closes at 05:00Z, so the day is due from 06:00Z.
const nineAm = '2026-11-01T22:00:00Z';

describe('enqueueEndedGtgDays', () => {
  it('queues each ended GTG day once per user, only for connected users with done sets', async () => {
    const a = await gtgUser(fake, { sets: [{ at: nineAm }, { at: '2026-11-01T23:00:00Z' }] });
    const neverConnected = await gtgUser(fake, { connectedAt: null, sets: [{ at: nineAm }] });
    const noSets = await gtgUser(fake);
    await enqueueEndedGtgDays(env.DB, Date.parse('2026-11-02T05:59:00Z'));
    expect(await gtgUploadRows(a.userId)).toEqual([]);
    await enqueueEndedGtgDays(env.DB, Date.parse('2026-11-02T06:00:00Z'));
    expect(await gtgUploadRows(a.userId)).toEqual([expect.objectContaining({ gtg_day: '2026-11-02', status: 'pending', attempts: 0 })]);
    expect(await gtgUploadRows(neverConnected.userId)).toEqual([]);
    expect(await gtgUploadRows(noSets.userId)).toEqual([]);
    await enqueueEndedGtgDays(env.DB, Date.parse('2026-11-02T06:15:00Z'));
    expect(await gtgUploadRows(a.userId)).toHaveLength(1);
  });

  it('spends at most GTG_ENQUEUE_QUERIES queries however many users are due', async () => {
    for (let i = 0; i < 3; i++) await gtgUser(fake, { sets: [{ at: '2026-11-08T22:00:00Z' }] });   // Mon 9 Nov
    const counted = countQueries(env.DB);
    await enqueueEndedGtgDays(counted.db, Date.parse('2026-11-09T06:00:00Z'));
    expect(counted.queries).toBeLessThanOrEqual(GTG_ENQUEUE_QUERIES);
    const again = countQueries(env.DB);
    await enqueueEndedGtgDays(again.db, Date.parse('2026-11-09T06:15:00Z'));
    expect(again.queries).toBe(1);
  });
});


async function runCron(scheduledTime: number, e: Env = stravaEnv): Promise<void> {
  const ctx = createExecutionContext();
  await worker.scheduled(createScheduledController({ scheduledTime: new Date(scheduledTime), cron: STRAVA_CRON }), e, ctx);
  await waitOnExecutionContext(ctx);
}

/** Rows other tests left pending must not take this run's slots. */
async function quiet(): Promise<void> {
  await env.DB.batch([
    env.DB.prepare("UPDATE strava_uploads SET status = 'skipped', next_attempt_at = NULL WHERE status = 'pending'"),
    env.DB.prepare("UPDATE strava_gtg_uploads SET status = 'skipped', next_attempt_at = NULL WHERE status = 'pending'"),
  ]);
}

/** Pull-ups 6×5 from 09:00 local and push-ups 4×10 from 10:30, on the local day starting at `day`T00 (Sydney, +11). */
async function gtgDay(day: string) {
  const local = (h: number) => new Date(Date.parse(`${day}T00:00:00Z`) - 11 * 3_600_000 + h * 3_600_000).toISOString();
  const u = await gtgUser(fake, { sets: [9, 10, 11, 12, 13, 14].map((h) => ({ at: local(h) })) });
  const pushId = `gtg-push-${crypto.randomUUID()}`;
  await insertExercise(u.userId, pushId, { name: 'Push-up', category: 'calisthenics', tracking: 'bodyweight_reps' });
  await insertGtgProgram(u.userId, { id: `${pushId}-program`, exerciseId: pushId });
  await insertGtgSets(u.userId, `${pushId}-program`, pushId, [10.5, 11.5, 12.5, 13.5].map((h) => ({ at: local(h), reps: 10 })));
  return { ...u, local };
}

describe('GTG days on Strava, from the 15-minute cron', () => {
  it('uploads one WeightTraining strength file per user per local day, 60 s per set', async () => {
    await quiet();
    const u = await gtgDay('2026-11-02');
    await runCron(Date.parse('2026-11-02T05:59:00Z'));
    expect(fake.uploads).toHaveLength(0);
    await runCron(Date.parse('2026-11-02T06:00:00Z'));
    expect(fake.uploads).toHaveLength(1);
    const { fields, filename, file } = fake.uploads[0]!.upload!;
    expect(fields).toEqual({
      data_type: 'json', name: 'Grease the Groove: Pull-up 6×5, Push-up 4×10', sport_type: 'WeightTraining',
      description: 'Pull-up 6×5\nPush-up 4×10\n\nLogged with Eddy', trainer: '1', external_id: 'eddy-gtg-2026-11-02',
    });
    expect(filename).toBe('eddy-gtg-2026-11-02.json');
    expect(file.elapsed_time).toBe(600);
    expect(await gtgUploadRows(u.userId)).toEqual([expect.objectContaining({ status: 'done', sent_as: 'file', attempts: 1 })]);
    // A late set is never added: no second upload.
    await insertGtgSets(u.userId, u.programId, u.exerciseId, [{ at: u.local(18) }]);
    await runCron(Date.parse('2026-11-02T06:15:00Z'));
    await runCron(Date.parse('2026-11-02T08:00:00Z'));
    expect(fake.uploads).toHaveLength(1);
  });

  it('waits 60 min after the latest window end, across local midnight', async () => {
    await quiet();
    await gtgUser(fake, { window: ['21:00', '23:30'], sets: [{ at: '2026-11-09T11:00:00Z' }] });   // 22:00 on Mon 9 Nov
    await runCron(Date.parse('2026-11-09T13:15:00Z'));
    expect(fake.uploads).toHaveLength(0);
    await runCron(Date.parse('2026-11-09T13:30:00Z'));
    expect(fake.uploads).toHaveLength(1);
    expect(fake.uploads[0]!.upload!.fields.external_id).toBe('eddy-gtg-2026-11-09');
  });

  it('auto-upload off records the day as skipped; turning it on later does not upload it', async () => {
    await quiet();
    const u = await gtgUser(fake, { sets: [{ at: '2026-11-15T22:00:00Z' }] });   // 09:00 Mon 16 Nov
    await setAutoUpload(u.userId, false);
    await runCron(Date.parse('2026-11-16T06:00:00Z'));
    expect(await gtgUploadRows(u.userId)).toEqual([expect.objectContaining({ status: 'skipped', last_error: 'auto_upload_off' })]);
    expect(fake.uploads).toHaveLength(0);
    await setAutoUpload(u.userId, true);
    await runCron(Date.parse('2026-11-16T06:30:00Z'));
    expect(fake.uploads).toHaveLength(0);
  });

  it('GTG days hidden from the feed are uploaded, then hidden (#27 - Strava visibility per type)', async () => {
    await quiet();
    const u = await gtgUser(fake, { sets: [{ at: '2026-12-13T22:00:00Z' }] });   // 09:00 Mon 14 Dec
    await setVisibility(u.userId, { gtg: 'hidden', strength: 'off' });
    await runCron(Date.parse('2026-12-14T06:00:00Z'));
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides.map((c) => c.json)).toEqual([{ hide_from_home: true }]);
    expect(fake.activities[0]!.hide_from_home).toBe(true);
    expect(await gtgUploadRows(u.userId)).toEqual([expect.objectContaining({ status: 'done', hide_from_home: 1, hidden: 'done' })]);
  });

  it('GTG days turned off are recorded as skipped and never uploaded', async () => {
    await quiet();
    const u = await gtgUser(fake, { sets: [{ at: '2026-12-20T22:00:00Z' }] });   // 09:00 Mon 21 Dec
    await setVisibility(u.userId, { gtg: 'off' });
    await runCron(Date.parse('2026-12-21T06:00:00Z'));
    expect(await gtgUploadRows(u.userId)).toEqual([expect.objectContaining({ status: 'skipped', last_error: 'gtg_off' })]);
    await setVisibility(u.userId, { gtg: 'feed' });
    await runCron(Date.parse('2026-12-21T06:30:00Z'));
    expect(fake.sends).toHaveLength(0);
  });

  it('no backfill, no row without a connection, no gateway call for a user without GTG sets', async () => {
    await quiet();
    const late = await gtgUser(fake, { connectedAt: '2026-11-23T05:30:00Z', sets: [{ at: '2026-11-22T22:00:00Z' }] });
    await runCron(Date.parse('2026-11-23T06:00:00Z'));
    expect(await gtgUploadRows(late.userId)).toEqual([]);
    await insertGtgSets(late.userId, late.programId, late.exerciseId, [{ at: '2026-11-23T22:00:00Z' }]);   // 09:00 Tue 24 Nov
    await runCron(Date.parse('2026-11-24T06:00:00Z'));
    expect((await gtgUploadRows(late.userId)).map((r) => [r.gtg_day, r.status])).toEqual([['2026-11-24', 'done']]);
    const never = await gtgUser(fake, { connectedAt: null, sets: [{ at: '2026-11-23T22:00:00Z' }] });
    await runCron(Date.parse('2026-11-24T06:15:00Z'));
    expect(await gtgUploadRows(never.userId)).toEqual([]);
    expect(fake.tokenCalls.some((c) => JSON.stringify(c.json ?? {}).includes(never.userId))).toBe(false);
  });

  it('falls back to a manual activity when Strava cannot process the file', async () => {
    await quiet();
    const u = await gtgUser(fake, { sets: [0, 1, 2, 3, 4, 5].map((h) => ({ at: new Date(Date.parse('2026-11-29T22:00:00Z') + h * 3_600_000).toISOString() })) });
    fake.fileErrors.push('Unknown exercise_type NOT_A_TYPE');
    await runCron(Date.parse('2026-11-30T06:00:00Z'));
    expect(Object.fromEntries(fake.creates[0]!.form!)).toMatchObject({
      name: 'Grease the Groove: Pull-up 6×5', sport_type: 'WeightTraining', start_date_local: '2026-11-30T09:00:00Z',
      elapsed_time: '360', trainer: '1',
    });
    expect(await gtgUploadRows(u.userId)).toEqual([expect.objectContaining({ status: 'done', sent_as: 'manual' })]);
  });
});

describe('GTG uploads and the quarter-hour budgets', () => {
  it('the 15-minute run stays within QUARTER_HOUR_QUERY_BUDGET with a GTG enqueue, a full sweep and the purges', async () => {
    await quiet();
    const users = [];
    for (let i = 0; i <= CRON_BATCH; i++) users.push(await gtgUser(fake, { sets: [{ at: '2026-12-06T22:00:00Z' }] }));   // 09:00 Mon 7 Dec
    // Every row: an upload still processing at the first poll, refused at the last, then a manual create.
    fake.processingPolls = POLLS_AFTER_UPLOAD - 1;
    fake.fileErrors = users.map(() => 'Unknown exercise_type NOT_A_TYPE');
    const gone = `deleted-${crypto.randomUUID()}`;
    const t = Date.parse('2026-12-07T06:00:00Z');
    await env.DB.batch(['strava', 'oauth', 'photos'].slice(0, PURGES_PER_CRON).map((step) => env.DB.prepare(
      'INSERT INTO account_purges (user_id, step, attempts, next_attempt_at, created_at) VALUES (?, ?, 0, ?, ?)',
    ).bind(gone, step, t - 1, new Date(t).toISOString())));
    fake.calls = [];
    const counted = countQueries(env.DB);
    await runCron(t, { ...stravaEnv, DB: counted.db });
    expect(counted.queries).toBeLessThanOrEqual(QUARTER_HOUR_QUERY_BUDGET);
    expect(fake.external.length).toBeLessThanOrEqual(SUBREQUEST_BUDGET);
    expect(fake.creates).toHaveLength(CRON_BATCH);
    const waiting = await env.DB.prepare(
      `SELECT COUNT(*) AS n FROM strava_gtg_uploads WHERE status = 'pending' AND claim_id IS NULL AND gtg_day = '2026-12-07'`,
    ).first<{ n: number }>();
    expect(waiting!.n).toBe(1);
    expect((await env.DB.prepare('SELECT COUNT(*) AS n FROM account_purges WHERE user_id = ?').bind(gone).first<{ n: number }>())!.n).toBe(0);
  });

  it('no GTG row path costs more than D1_QUERIES_PER_ROW', async () => {
    await quiet();
    const u = await gtgUser(fake, { sets: [{ at: '2026-12-13T22:00:00Z' }] });   // 09:00 Mon 14 Dec
    const t = Date.parse('2026-12-14T06:00:00Z');
    await enqueueEndedGtgDays(env.DB, t);
    // A send whose outcome is unknown: the duplicate check, then a file refused after the polls, then the manual create.
    await env.DB.prepare('UPDATE strava_gtg_uploads SET sent_at = 1 WHERE user_id = ?').bind(u.userId).run();
    fake.processingPolls = POLLS_AFTER_UPLOAD - 1;
    fake.fileErrors = ['Unknown exercise_type NOT_A_TYPE'];
    const counted = countQueries(env.DB);
    await processUploads({ ...stravaEnv, DB: counted.db }, {}, t);
    expect(counted.queries - CLAIM_QUERIES).toBe(8);
    expect(8).toBeLessThanOrEqual(D1_QUERIES_PER_ROW);
    expect(await gtgUploadRows(u.userId)).toEqual([expect.objectContaining({ status: 'done', sent_as: 'manual' })]);
  });
});
