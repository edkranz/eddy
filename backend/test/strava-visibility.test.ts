import { createExecutionContext, createScheduledController, env, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { STRAVA_CRON } from '../src/cron';
import worker from '../src/index';
import { stravaVisibility } from '../src/strava/connection';
import { enqueueEndedGtgDays } from '../src/strava/gtg-days';
import { processUploads, resetUploadStateForTests } from '../src/strava/uploads';
import { createTestUser } from './helpers';
import {
  connect, FakeServices, gtgUploadRows, gtgUser, insertExercise, push, setStravaVisibility, stravaEnv, uploadRow, workoutRows,
} from './strava-helpers';

let fake: FakeServices;
beforeEach(() => {
  resetUploadStateForTests();
  fake = new FakeServices().install();
});
afterEach(() => vi.restoreAllMocks());

/** A connected user with a Bench Press and a Hamstring Stretch. */
async function connectedUser() {
  const u = await createTestUser();
  await connect(u.accessToken, u.userId, fake);
  const benchId = `ex-${crypto.randomUUID()}`;
  const stretchId = `ex-${crypto.randomUUID()}`;
  await insertExercise(u.userId, benchId, { name: 'Bench Press' });
  await insertExercise(u.userId, stretchId, { name: 'Hamstring Stretch', category: 'stretch', tracking: 'duration' });
  return { ...u, benchId, stretchId };
}

const strength = (u: { benchId: string }) => workoutRows({ exerciseId: u.benchId, sets: [{ weight_kg: 60, reps: 8 }] });
const stretch = (u: { stretchId: string }) => workoutRows({ exerciseId: u.stretchId, sets: [{ duration_s: 60 }, { duration_s: 60 }] });

describe('stravaVisibility', () => {
  it('defaults every kind to feed, and ignores values it does not know', () => {
    expect(stravaVisibility({})).toEqual({ strength: 'feed', mobility: 'feed', gtg: 'feed' });
    expect(stravaVisibility({ strava_visibility: { strength: 'hidden', mobility: 'private', gtg: 7 } }))
      .toEqual({ strength: 'hidden', mobility: 'feed', gtg: 'feed' });
    expect(stravaVisibility({ strava_visibility: 'hidden' })).toEqual({ strength: 'feed', mobility: 'feed', gtg: 'feed' });
    expect(stravaVisibility({ strava_visibility: { gtg: 'off', mobility: 'hidden' } })).toEqual({ strength: 'feed', mobility: 'hidden', gtg: 'off' });
  });
});

describe('Strava visibility per kind', () => {
  it('hidden strength upload calls PUT hide_from_home true after settle', async () => {
    const u = await connectedUser();
    await setStravaVisibility(u.userId, { strength: 'hidden' });
    const w = strength(u);
    await push(u.accessToken, w.changes);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides).toHaveLength(1);
    const hide = fake.hides[0]!;
    expect(hide.path).toBe('/api/v3/activities/9000000001');
    expect(hide.json).toEqual({ hide_from_home: true });
    expect(hide.auth).toBe('Bearer access-1');
    // After the upload was polled to its activity, never before.
    expect(fake.calls.indexOf(hide)).toBeGreaterThan(fake.calls.indexOf(fake.polls.at(-1)!));
    expect(fake.activities[0]!.hide_from_home).toBe(true);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', strava_activity_id: '9000000001', last_error: null, sent_as: 'file' });
  });

  it('feed makes no PUT', async () => {
    const u = await connectedUser();
    await setStravaVisibility(u.userId, { strength: 'feed', mobility: 'hidden', gtg: 'hidden' });
    const w = strength(u);
    await push(u.accessToken, w.changes);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done' });
    // No preference at all is feed too.
    const other = await connectedUser();
    await push(other.accessToken, strength(other).changes);
    expect(fake.uploads).toHaveLength(2);
    expect(fake.hides).toHaveLength(0);
  });

  it('mobility off skips a stretch-only workout but uploads strength', async () => {
    const u = await connectedUser();
    await setStravaVisibility(u.userId, { mobility: 'off' });
    const mobility = stretch(u);
    const lifting = strength(u);
    await push(u.accessToken, mobility.changes);
    expect(fake.uploads).toHaveLength(0);
    expect(await uploadRow(mobility.workoutId)).toMatchObject({ status: 'skipped', last_error: 'visibility_off' });
    await push(u.accessToken, lifting.changes);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.uploads[0]!.upload!.fields.sport_type).toBe('WeightTraining');
    expect(await uploadRow(lifting.workoutId)).toMatchObject({ status: 'done' });
  });

  it('hidden mobility hides only the stretch workout', async () => {
    const u = await connectedUser();
    await setStravaVisibility(u.userId, { mobility: 'hidden' });
    await push(u.accessToken, strength(u).changes);
    expect(fake.hides).toHaveLength(0);
    await push(u.accessToken, stretch(u).changes);
    expect(fake.uploads.map((c) => c.upload!.fields.sport_type)).toEqual(['WeightTraining', 'Workout']);
    expect(fake.hides.map((c) => c.path)).toEqual(['/api/v3/activities/9000000002']);
  });

  it('a hidden workout that fell back to a manual activity is hidden too', async () => {
    const u = await connectedUser();
    await setStravaVisibility(u.userId, { strength: 'hidden' });
    fake.fileErrors.push('exercise_type is not recognised');
    const w = strength(u);
    await push(u.accessToken, w.changes);
    expect(fake.creates).toHaveLength(1);
    expect(fake.hides.map((c) => c.path)).toEqual(['/api/v3/activities/9000000001']);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', sent_as: 'manual', last_error: null });
  });

  it('a failed hide does not re-upload', async () => {
    const u = await connectedUser();
    await setStravaVisibility(u.userId, { strength: 'hidden' });
    fake.hideOverrides.push(() => Response.json({ message: 'Bad Gateway' }, { status: 502 }));
    const w = strength(u);
    await push(u.accessToken, w.changes);
    expect(fake.hides).toHaveLength(1);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', strava_activity_id: '9000000001', last_error: 'hide_failed' });
    await processUploads(stravaEnv);
    await processUploads(stravaEnv, {}, Date.now() + 3_600_000);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.creates).toHaveLength(0);
    expect(fake.hides).toHaveLength(1);
  });

  it('a row resumed from a stored upload id still hides', async () => {
    const u = await connectedUser();
    await setStravaVisibility(u.userId, { strength: 'hidden', mobility: 'feed' });
    fake.processingPolls = 5;   // still processing after the polls right after the upload
    const w = strength(u);
    await push(u.accessToken, w.changes);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'pending', last_error: 'strava_processing' });
    expect(fake.hides).toHaveLength(0);
    fake.processingPolls = 0;
    fake.stravaUploads.forEach((x) => { x.pollsLeft = 0; });
    await processUploads(stravaEnv, {}, Date.now() + 120_000);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides).toHaveLength(1);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done' });
  });
});

describe('GTG days', () => {
  const nineAm = '2026-11-01T22:00:00Z';   // 09:00 Mon 2 Nov in Sydney; the day is due from 06:00Z

  async function runCron(scheduledTime: number): Promise<void> {
    const ctx = createExecutionContext();
    await worker.scheduled(createScheduledController({ scheduledTime: new Date(scheduledTime), cron: STRAVA_CRON }), stravaEnv, ctx);
    await waitOnExecutionContext(ctx);
  }

  beforeEach(async () => {
    await env.DB.batch([
      env.DB.prepare("UPDATE strava_uploads SET status = 'skipped', next_attempt_at = NULL WHERE status = 'pending'"),
      env.DB.prepare("UPDATE strava_gtg_uploads SET status = 'skipped', next_attempt_at = NULL WHERE status = 'pending'"),
    ]);
  });

  it('off for gtg enqueues no GTG day', async () => {
    const off = await gtgUser(fake, { sets: [{ at: nineAm }] });
    const on = await gtgUser(fake, { sets: [{ at: nineAm }] });
    await setStravaVisibility(off.userId, { gtg: 'off', strength: 'feed' });
    await enqueueEndedGtgDays(env.DB, Date.parse('2026-11-02T06:00:00Z'));
    expect(await gtgUploadRows(off.userId)).toEqual([]);
    expect(await gtgUploadRows(on.userId)).toHaveLength(1);
  });

  it('a queued GTG day is skipped when gtg is turned off before it is sent', async () => {
    const u = await gtgUser(fake, { sets: [{ at: nineAm }] });
    await enqueueEndedGtgDays(env.DB, Date.parse('2026-11-02T06:00:00Z'));
    await setStravaVisibility(u.userId, { gtg: 'off' });
    await runCron(Date.parse('2026-11-02T06:00:00Z'));
    expect(fake.uploads).toHaveLength(0);
    expect(await gtgUploadRows(u.userId)).toEqual([expect.objectContaining({ status: 'skipped', last_error: 'visibility_off' })]);
  });

  it('hidden gtg uploads the day and hides it', async () => {
    const u = await gtgUser(fake, { sets: [{ at: nineAm }] });
    await setStravaVisibility(u.userId, { gtg: 'hidden' });
    await runCron(Date.parse('2026-11-02T06:00:00Z'));
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides).toHaveLength(1);
    expect(fake.hides[0]!.json).toEqual({ hide_from_home: true });
    expect(await gtgUploadRows(u.userId)).toEqual([expect.objectContaining({ status: 'done', last_error: null })]);
  });
});
