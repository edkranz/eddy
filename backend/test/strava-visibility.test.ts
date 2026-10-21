// Strava visibility per kind (#27 - Strava visibility per type): strength workouts, mobility sessions, max tests and
// GTG days each show in the feed, are hidden from it (PUT /activities/:id hide_from_home) or are not uploaded. A row
// records hide_from_home when it is sent to be hidden, and `hidden` ('done' or 'failed') once the hide is settled.
import { createExecutionContext, createScheduledController, env, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { STRAVA_CRON } from '../src/cron';
import worker from '../src/index';
import { enqueueEndedGtgDays } from '../src/strava/gtg-days';
import {
  enqueueFinishedWorkouts, MAX_AGE_MS, MAX_ATTEMPTS, POLLS_AFTER_UPLOAD, processUploads, resetUploadStateForTests,
} from '../src/strava/uploads';
import { visibilityFor } from '../src/strava/visibility';
import { createTestUser } from './helpers';
import {
  call, connect, FakeServices, gtgUploadRows, gtgUser, insertExercise, noKeyEnv, push, setAutoUpload, setVisibility, stravaEnv, uploadRow,
  workoutRows, type SetInput,
} from './strava-helpers';

let fake: FakeServices;
beforeEach(() => {
  resetUploadStateForTests();
  fake = new FakeServices().install();
});
afterEach(() => vi.restoreAllMocks());

/** A connected user with a Bench Press, a Hamstring Stretch (duration) and a Couch stretch (hold). */
async function connectedUser(visibility?: Record<string, string>) {
  const u = await createTestUser();
  await connect(u.accessToken, u.userId, fake);
  const benchId = `ex-${crypto.randomUUID()}`;
  const stretchId = `ex-${crypto.randomUUID()}`;
  const couchId = `ex-${crypto.randomUUID()}`;
  await insertExercise(u.userId, benchId, { name: 'Bench Press' });
  await insertExercise(u.userId, stretchId, { name: 'Hamstring Stretch', category: 'stretch', tracking: 'duration' });
  await insertExercise(u.userId, couchId, { name: 'Couch stretch', category: 'mobility', tracking: 'hold' });
  if (visibility) await setVisibility(u.userId, visibility);
  return { ...u, benchId, stretchId, couchId };
}

const strength = (u: { benchId: string }) => workoutRows({ exerciseId: u.benchId, sets: [{ weight_kg: 60, reps: 8 }] });
const stretch = (u: { stretchId: string }) => workoutRows({ exerciseId: u.stretchId, sets: [{ duration_s: 60 }, { duration_s: 60 }] });

async function pushed(u: { accessToken: string }, exerciseId: string, sets: SetInput[]) {
  const w = workoutRows({ exerciseId, sets });
  expect((await push(u.accessToken, w.changes)).status).toBe(200);
  return w;
}

describe('visibilityFor', () => {
  it('shows every kind in the feed unless set to hidden or off, and ignores values it does not know', () => {
    expect(visibilityFor({}, 'gtg')).toBe('feed');
    expect(visibilityFor({ strava_visibility: 'hidden' }, 'gtg')).toBe('feed');
    expect(visibilityFor({ strava_visibility: ['hidden'] }, 'gtg')).toBe('feed');
    expect(visibilityFor({ strava_visibility: { gtg: 'private' } }, 'gtg')).toBe('feed');
    expect(visibilityFor({ strava_visibility: { gtg: 7 } }, 'gtg')).toBe('feed');
    expect(visibilityFor({ strava_visibility: { gtg: 'hidden', strength: 'off' } }, 'gtg')).toBe('hidden');
    expect(visibilityFor({ strava_visibility: { gtg: 'hidden', strength: 'off' } }, 'strength')).toBe('off');
    expect(visibilityFor({ strava_visibility: { gtg: 'hidden' } }, 'max_test')).toBe('feed');
    expect(visibilityFor({ strava_visibility: { max_test: 'off' } }, 'max_test')).toBe('off');
  });
});

describe('workouts on Strava, by kind', () => {
  it('shows in the feed by default: no hide call', async () => {
    const u = await connectedUser();
    const w = strength(u);
    await push(u.accessToken, w.changes);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', hide_from_home: 0, hidden: null, last_error: null });
  });

  it('feed for strength makes no PUT, whatever the other kinds say', async () => {
    const u = await connectedUser({ strength: 'feed', mobility: 'hidden', max_test: 'hidden', gtg: 'hidden' });
    const w = strength(u);
    await push(u.accessToken, w.changes);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', hide_from_home: 0, hidden: null });
  });

  it('hides a strength workout from the feed once Strava has made the activity, after the polls', async () => {
    const u = await connectedUser({ strength: 'hidden' });
    const w = strength(u);
    await push(u.accessToken, w.changes);
    const activity = fake.activities[0]!;
    expect(fake.hides.map((c) => [c.path, c.json, c.auth])).toEqual([[`/api/v3/activities/${activity.id}`, { hide_from_home: true }, 'Bearer access-1']]);
    expect(fake.calls.indexOf(fake.hides[0]!)).toBeGreaterThan(fake.calls.indexOf(fake.polls.at(-1)!));
    expect(activity.hide_from_home).toBe(true);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', strava_activity_id: String(activity.id), sent_as: 'file', hide_from_home: 1, hidden: 'done', last_error: null,
    });
  });

  it('each kind follows its own setting: strength, mobility and max test', async () => {
    const u = await connectedUser({ strength: 'off', mobility: 'hidden', max_test: 'feed' });
    const lifting = await pushed(u, u.benchId, [{ weight_kg: 60, reps: 8 }]);
    expect(fake.uploads).toHaveLength(0);
    expect(await uploadRow(lifting.workoutId)).toMatchObject({ status: 'skipped', last_error: 'strength_off' });

    const mobility = await pushed(u, u.couchId, [{ hold_s: 60 }]);
    expect(fake.uploads.at(-1)!.upload!.fields.sport_type).toBe('Workout');
    expect(await uploadRow(mobility.workoutId)).toMatchObject({ status: 'done', hide_from_home: 1, hidden: 'done' });

    // The GTG screen's max test: a one-set workout, the set flagged.
    const maxTest = await pushed(u, u.benchId, [{ reps: 14, type: 'failure', is_max_test: true }]);
    expect(await uploadRow(maxTest.workoutId)).toMatchObject({ status: 'done', hide_from_home: 0, hidden: null });
    expect(fake.uploads).toHaveLength(2);
    expect(fake.hides).toHaveLength(1);

    // A max test inside a session (a warm-up does not count) is a strength workout.
    const session = await pushed(u, u.benchId, [{ weight_kg: 40, reps: 10, type: 'warmup' }, { reps: 14, is_max_test: true }, { weight_kg: 60, reps: 8 }]);
    expect(await uploadRow(session.workoutId)).toMatchObject({ status: 'skipped', last_error: 'strength_off' });
    const warmedUp = await pushed(u, u.benchId, [{ weight_kg: 40, reps: 10, type: 'warmup' }, { reps: 14, is_max_test: true }]);
    expect(await uploadRow(warmedUp.workoutId)).toMatchObject({ status: 'done' });
  });

  it('mobility off skips a stretch-only workout but uploads strength', async () => {
    const u = await connectedUser({ mobility: 'off' });
    const mobility = stretch(u);
    const lifting = strength(u);
    await push(u.accessToken, mobility.changes);
    expect(fake.uploads).toHaveLength(0);
    expect(await uploadRow(mobility.workoutId)).toMatchObject({ status: 'skipped', last_error: 'mobility_off' });
    await push(u.accessToken, lifting.changes);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.uploads[0]!.upload!.fields.sport_type).toBe('WeightTraining');
    expect(await uploadRow(lifting.workoutId)).toMatchObject({ status: 'done' });
  });

  it('hidden mobility hides only the stretch workout', async () => {
    const u = await connectedUser({ mobility: 'hidden' });
    await push(u.accessToken, strength(u).changes);
    expect(fake.hides).toHaveLength(0);
    await push(u.accessToken, stretch(u).changes);
    expect(fake.uploads.map((c) => c.upload!.fields.sport_type)).toEqual(['WeightTraining', 'Workout']);
    expect(fake.hides.map((c) => c.path)).toEqual(['/api/v3/activities/9000000002']);
  });

  it('a kind turned off after the workout was queued is skipped when it comes up', async () => {
    const u = await connectedUser();
    const w = strength(u);
    await push(u.accessToken, w.changes, noKeyEnv); // synced, not queued (no key)
    await enqueueFinishedWorkouts(env.DB, u.userId, [w.workoutId]);
    await setVisibility(u.userId, { strength: 'off' });
    await processUploads(stravaEnv);
    expect(fake.sends).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'skipped', last_error: 'strength_off' });
  });

  it('every workout kind off records a new workout as skipped (visibility_off) when it is queued', async () => {
    const u = await connectedUser({ strength: 'off', mobility: 'off', max_test: 'off', gtg: 'hidden' });
    const w = strength(u);
    await push(u.accessToken, w.changes);
    expect(fake.calls.filter((c) => c.host === 'www.strava.com')).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'skipped', last_error: 'visibility_off', next_attempt_at: null });
  });

  it('with a max test still shown, strength and mobility off queue the workout and skip it by its kind', async () => {
    const u = await connectedUser({ strength: 'off', mobility: 'off' });
    const w = strength(u);
    await push(u.accessToken, w.changes);
    expect(fake.uploads).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'skipped', last_error: 'strength_off' });
    const maxTest = await pushed(u, u.benchId, [{ reps: 14, is_max_test: true }]);
    expect(fake.uploads).toHaveLength(1);
    expect(await uploadRow(maxTest.workoutId)).toMatchObject({ status: 'done' });
  });

  it('auto-upload off still wins over a kind shown in the feed', async () => {
    const u = await connectedUser();
    await setAutoUpload(u.userId, false);
    const w = strength(u);
    await push(u.accessToken, w.changes);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'skipped', last_error: 'auto_upload_off' });
  });

  it('a file still processing is hidden by the run that learns its activity, as it was sent', async () => {
    fake.processingPolls = POLLS_AFTER_UPLOAD; // processing at every poll of the first run
    const u = await connectedUser({ strength: 'hidden' });
    const w = strength(u);
    await push(u.accessToken, w.changes);
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({ status: 'pending', last_error: 'strava_processing', hide_from_home: 1, hidden: null });
    expect(fake.hides).toHaveLength(0);
    // Changing the setting now does not change a file Strava already has.
    await setVisibility(u.userId, { strength: 'feed' });
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides).toHaveLength(1);
    expect(fake.activities[0]!.hide_from_home).toBe(true);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', hidden: 'done' });
  });

  it('hides the manual activity a refused file falls back to', async () => {
    fake.fileErrors.push('Unknown exercise_type NOT_A_TYPE');
    const u = await connectedUser({ strength: 'hidden' });
    const w = strength(u);
    await push(u.accessToken, w.changes);
    expect(fake.creates).toHaveLength(1);
    expect(fake.hides.map((c) => c.path)).toEqual(['/api/v3/activities/9000000001']);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', sent_as: 'manual', hide_from_home: 1, hidden: 'done', last_error: null });
  });
});

describe('hiding an activity that was uploaded', () => {
  const START = '2099-03-04T07:15:00.000Z';
  const END = '2099-03-04T08:15:00.000Z';

  /** A hidden-strength user whose upload Strava took but Eddy never heard back: the next attempt looks for the activity. */
  async function lostUpload() {
    const u = await connectedUser({ strength: 'hidden' });
    const w = workoutRows({ exerciseId: u.benchId, name: 'Pull day', startedAt: START, endedAt: END, sets: [{ weight_kg: 50, reps: 5 }] });
    fake.loseNextUpload('network');
    await push(u.accessToken, w.changes);
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({ status: 'pending', strava_upload_id: null, hide_from_home: 1 });
    return { u, w, row };
  }

  it("a duplicate upload makes no PUT: Strava may mean the athlete's own recording", async () => {
    const u = await connectedUser({ strength: 'hidden' });
    const w = strength(u);
    fake.activities.push({
      id: 123, name: 'Weight Training', sport_type: 'WeightTraining', start_date: START, start_date_local: START, elapsed_time: 3000,
      manual: false, external_id: `eddy-${w.workoutId}`,
    });
    await push(u.accessToken, w.changes);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', strava_activity_id: '123', dedupe_check: 'strava_duplicate', last_error: null, hidden: null,
    });
  });

  it("matched with Eddy's external_id still hides, as the lost send was recorded", async () => {
    const { u, w, row } = await lostUpload();
    // The setting changed since: the activity was sent to be hidden, and that is what the match follows.
    await setVisibility(u.userId, { strength: 'feed' });
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.lookups).toHaveLength(1);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides.map((c) => c.path)).toEqual([`/api/v3/activities/${fake.activities[0]!.id}`]);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', dedupe_check: 'matched', last_error: null, hidden: 'done' });
  });

  it("matched with a foreign external_id makes no PUT, and records the hide as failed: the match is not Eddy's", async () => {
    const { w, row } = await lostUpload();
    fake.activities[0]!.external_id = 'garmin_push_123456';   // the same start and name, but not Eddy's upload
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.lookups).toHaveLength(1);
    expect(fake.hides).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', dedupe_check: 'matched', hide_from_home: 1, hidden: 'failed', last_error: "hide failed: match not Eddy's",
    });
  });

  it('matched with no external_id on the listing (a manual activity has none) makes no PUT, and records the hide as failed', async () => {
    const { w, row } = await lostUpload();
    delete fake.activities[0]!.external_id;
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.hides).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', dedupe_check: 'matched', hidden: 'failed', last_error: "hide failed: match not Eddy's",
    });
  });

  it('a match that is not Eddy\'s on a row sent to the feed finishes quietly: nothing was asked', async () => {
    const { u, w, row } = await lostUpload();
    await env.DB.prepare('UPDATE strava_uploads SET hide_from_home = 0 WHERE workout_id = ?').bind(w.workoutId).run();
    await setVisibility(u.userId, { strength: 'feed' });
    delete fake.activities[0]!.external_id;
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.hides).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', dedupe_check: 'matched', hidden: null, last_error: null });
  });

  it('disconnecting ends a row with only its hide left done, the hide failed; other pending rows are skipped', async () => {
    const u = await connectedUser({ strength: 'hidden' });
    fake.hideOverrides.push(() => Response.json({ message: 'Bad Gateway' }, { status: 502 }));
    const hideLeft = strength(u);
    await push(u.accessToken, hideLeft.changes);
    expect(await uploadRow(hideLeft.workoutId)).toMatchObject({ status: 'pending', strava_activity_id: '9000000001' });
    const queued = strength(u);
    await push(u.accessToken, queued.changes, noKeyEnv);
    await enqueueFinishedWorkouts(env.DB, u.userId, [queued.workoutId], { delayMs: 3_600_000 });
    expect(await uploadRow(queued.workoutId)).toMatchObject({ status: 'pending' });
    expect((await call(u.accessToken, '/v1/strava/link', { method: 'DELETE' })).status).toBe(204);
    expect(await uploadRow(hideLeft.workoutId)).toMatchObject({
      status: 'done', strava_activity_id: '9000000001', hidden: 'failed', last_error: 'hide failed: disconnected', next_attempt_at: null,
    });
    expect(await uploadRow(queued.workoutId)).toMatchObject({ status: 'skipped', hidden: null, last_error: 'disconnected', next_attempt_at: null });
  });

  it('a 5xx on the hide is retried on the next sweep, with no new upload, and then hides', async () => {
    const u = await connectedUser({ strength: 'hidden' });
    fake.hideOverrides.push(() => Response.json({ message: 'Bad Gateway' }, { status: 502 }));
    const w = strength(u);
    await push(u.accessToken, w.changes);
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({
      status: 'pending', strava_activity_id: '9000000001', sent_as: 'file', attempts: 1, hide_from_home: 1, hidden: null,
    });
    expect(row.last_error).toMatch(/^hide failed: Strava hide activity failed: HTTP 502/);
    expect(row.next_attempt_at).not.toBeNull();
    expect(fake.hides).toHaveLength(1);
    await processUploads(stravaEnv, {}, row.next_attempt_at! - 1000);   // not due yet
    expect(fake.hides).toHaveLength(1);
    const before = fake.calls.length;
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    // Only the PUT (the token is cached): no upload, no poll, no lookup.
    expect(fake.calls.slice(before).map((c) => `${c.method} ${c.path}`)).toEqual(['PUT /api/v3/activities/9000000001']);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.activities[0]!.hide_from_home).toBe(true);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', strava_activity_id: '9000000001', last_error: null, sent_as: 'file', hidden: 'done',
    });
  });

  it('a 429 on the hide pauses the sweep, and the hide is tried again once the window resets', async () => {
    const u = await connectedUser({ strength: 'hidden' });
    fake.hideOverrides.push(() => Response.json({ message: 'Rate Limit Exceeded' }, { status: 429 }));
    const w = strength(u);
    await push(u.accessToken, w.changes);
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({ status: 'pending', strava_activity_id: '9000000001', attempts: 0, hidden: null });
    expect(row.last_error).toMatch(/^hide failed: /);
    // Every send in this Worker waits for Strava's window.
    const before = fake.calls.length;
    await processUploads(stravaEnv, {}, Date.now() + 1000);
    expect(fake.calls).toHaveLength(before);
    expect(row.next_attempt_at).toBeGreaterThan(Date.now());
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.hides).toHaveLength(2);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', last_error: null, hidden: 'done' });
    expect(fake.uploads).toHaveLength(1);
  });

  it('a 401, 403 or 404 on the hide stops at once: done, hidden failed, no retry, never uploaded again', async () => {
    for (const status of [404, 403, 401]) {
      const u = await connectedUser({ strength: 'hidden' });
      fake.hideOverrides.push(() => Response.json({ message: 'no' }, { status }));
      const hidesBefore = fake.hides.length;
      const uploadsBefore = fake.uploads.length;
      const w = strength(u);
      await push(u.accessToken, w.changes);
      expect(fake.hides).toHaveLength(hidesBefore + 1);
      const row = (await uploadRow(w.workoutId))!;
      expect(row).toMatchObject({ status: 'done', next_attempt_at: null, hide_from_home: 1, hidden: 'failed' });
      expect(row.last_error).toMatch(new RegExp(`^hide failed: Strava hide activity failed: HTTP ${status}`));
      await processUploads(stravaEnv, {}, Date.now() + 3_600_000);
      expect(fake.uploads).toHaveLength(uploadsBefore + 1);
      expect(fake.hides).toHaveLength(hidesBefore + 1);
    }
    expect(fake.creates).toHaveLength(0);
  });

  it('a hide retry whose token the gateway refuses (not_connected) ends done with the hide failed, not skipped', async () => {
    const u = await connectedUser({ strength: 'hidden' });
    fake.hideOverrides.push(() => Response.json({ message: 'Bad Gateway' }, { status: 502 }));
    const w = strength(u);
    await push(u.accessToken, w.changes);
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({ status: 'pending', strava_activity_id: '9000000001' });
    resetUploadStateForTests();   // no cached token: the retry asks the gateway
    fake.tokenOverrides.push(() => Response.json({ error: 'not_connected' }, { status: 404 }));
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', strava_activity_id: '9000000001', hidden: 'failed', last_error: 'hide failed: not_connected', next_attempt_at: null,
    });
    expect(fake.hides).toHaveLength(1);
    expect(fake.uploads).toHaveLength(1);
  });

  it('a hide that keeps failing ends done with the hide failed, never failed, and never uploads again', async () => {
    const u = await connectedUser({ strength: 'hidden' });
    for (let i = 0; i < MAX_ATTEMPTS + 2; i++) fake.hideOverrides.push(() => Response.json({ message: 'Bad Gateway' }, { status: 502 }));
    const w = strength(u);
    await push(u.accessToken, w.changes);
    let now = Date.now();
    for (let i = 0; i < MAX_ATTEMPTS + 2; i++) {
      const row = (await uploadRow(w.workoutId))!;
      if (row.status !== 'pending') break;
      now = Math.max(now, row.next_attempt_at!) + 1;
      await processUploads(stravaEnv, {}, now);
    }
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({
      status: 'done', strava_activity_id: '9000000001', hidden: 'failed', attempts: MAX_ATTEMPTS, next_attempt_at: null,
    });
    expect(row.last_error).toMatch(/^hide failed: Strava hide activity failed: HTTP 502/);
    expect(fake.hides).toHaveLength(MAX_ATTEMPTS);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.creates).toHaveLength(0);
  });

  it('a hide still failing after MAX_AGE_MS ends done with the hide failed', async () => {
    const u = await connectedUser({ strength: 'hidden' });
    fake.hideOverrides.push(() => Response.json({ message: 'Bad Gateway' }, { status: 502 }));
    const w = strength(u);
    await push(u.accessToken, w.changes);
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({ status: 'pending', attempts: 1 });
    await env.DB.prepare('UPDATE strava_uploads SET created_at = ? WHERE workout_id = ?')
      .bind(new Date(row.next_attempt_at! - MAX_AGE_MS - 60_000).toISOString(), w.workoutId).run();
    fake.hideOverrides.push(() => Response.json({ message: 'Bad Gateway' }, { status: 502 }));
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', hidden: 'failed', attempts: 2, next_attempt_at: null });
    expect(fake.hides).toHaveLength(2);
    expect(fake.uploads).toHaveLength(1);
  });

  it('a row main recorded as done with the hide failed (hidden failed, hide_from_home 1) is left alone', async () => {
    const u = await connectedUser({ strength: 'hidden' });
    const w = strength(u);
    await push(u.accessToken, w.changes);
    await env.DB.prepare(`UPDATE strava_uploads SET hidden = 'failed', last_error = 'hide failed: Strava hide activity failed: HTTP 500'
                          WHERE workout_id = ?`).bind(w.workoutId).run();
    const before = fake.calls.length;
    await processUploads(stravaEnv, {}, Date.now() + 3_600_000);
    expect(fake.calls).toHaveLength(before);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', hide_from_home: 1, hidden: 'failed' });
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

  it('a queued GTG day is skipped (gtg_off) when gtg is turned off before it is sent', async () => {
    const u = await gtgUser(fake, { sets: [{ at: nineAm }] });
    await enqueueEndedGtgDays(env.DB, Date.parse('2026-11-02T06:00:00Z'));
    await setVisibility(u.userId, { gtg: 'off' });
    await runCron(Date.parse('2026-11-02T06:00:00Z'));
    expect(fake.uploads).toHaveLength(0);
    expect(await gtgUploadRows(u.userId)).toEqual([expect.objectContaining({ status: 'skipped', last_error: 'gtg_off' })]);
  });

  it('a deleted settings row is not read: its gtg off no longer holds the day back', async () => {
    const u = await gtgUser(fake, { sets: [{ at: nineAm }] });
    await setVisibility(u.userId, { gtg: 'off' });
    await env.DB.prepare('UPDATE user_settings SET deleted_at = ? WHERE id = ?').bind(new Date().toISOString(), u.userId).run();
    await runCron(Date.parse('2026-11-02T06:00:00Z'));
    expect(fake.uploads).toHaveLength(1);
    expect(await gtgUploadRows(u.userId)).toEqual([expect.objectContaining({ status: 'done' })]);
  });

  it('the GTG enqueue reads only a live settings row: a deleted one\'s time zone gives way to the default', async () => {
    const at = '2026-11-01T22:00:00Z';   // 09:00 Mon 2 Nov in Sydney, 12:00 Sun 1 Nov in Honolulu
    const live = await gtgUser(fake, { sets: [{ at }] });
    const deleted = await gtgUser(fake, { sets: [{ at }] });
    await env.DB.batch([
      env.DB.prepare("UPDATE user_settings SET timezone = 'Pacific/Honolulu' WHERE id IN (?, ?)").bind(live.userId, deleted.userId),
      env.DB.prepare('UPDATE user_settings SET deleted_at = ? WHERE id = ?').bind(new Date().toISOString(), deleted.userId),
    ]);
    await enqueueEndedGtgDays(env.DB, Date.parse('2026-11-03T12:00:00Z'));
    expect((await gtgUploadRows(live.userId)).map((r) => r.gtg_day)).toEqual(['2026-11-01']);
    expect((await gtgUploadRows(deleted.userId)).map((r) => r.gtg_day)).toEqual(['2026-11-02']);
  });

  it('hidden gtg uploads the day and hides it', async () => {
    const u = await gtgUser(fake, { sets: [{ at: nineAm }] });
    await setVisibility(u.userId, { gtg: 'hidden' });
    await runCron(Date.parse('2026-11-02T06:00:00Z'));
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides).toHaveLength(1);
    expect(fake.hides[0]!.json).toEqual({ hide_from_home: true });
    expect(await gtgUploadRows(u.userId)).toEqual([expect.objectContaining({ status: 'done', last_error: null, hide_from_home: 1, hidden: 'done' })]);
  });
});
