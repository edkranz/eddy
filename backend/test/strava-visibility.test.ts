// Strava visibility per kind (#27 - Strava visibility per type): strength workouts, mobility sessions, max tests and
// GTG days each show in the feed, are hidden from it (PUT /activities/:id hide_from_home) or are not uploaded.
import { env } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { enqueueFinishedWorkouts, POLLS_AFTER_UPLOAD, processUploads, resetUploadStateForTests } from '../src/strava/uploads';
import { visibilityFor } from '../src/strava/visibility';
import { createTestUser } from './helpers';
import {
  connect, FakeServices, insertExercise, noKeyEnv, push, setAutoUpload, setVisibility, stravaEnv, uploadRow, workoutRows, type SetInput,
} from './strava-helpers';

let fake: FakeServices;
beforeEach(() => {
  resetUploadStateForTests();
  fake = new FakeServices().install();
});
afterEach(() => vi.restoreAllMocks());

/** A connected user with a strength exercise and a mobility one. */
async function connectedUser(visibility?: Record<string, string>) {
  const u = await createTestUser();
  await connect(u.accessToken, u.userId, fake);
  const exerciseId = `ex-${crypto.randomUUID()}`;
  await insertExercise(u.userId, exerciseId, { name: 'Bench Press' });
  const stretchId = `ex-${crypto.randomUUID()}`;
  await insertExercise(u.userId, stretchId, { name: 'Couch stretch', category: 'mobility', tracking: 'hold' });
  if (visibility) await setVisibility(u.userId, visibility);
  return { ...u, exerciseId, stretchId };
}

async function pushed(u: { accessToken: string }, exerciseId: string, sets: SetInput[], more?: { exerciseId: string; sets: SetInput[] }[]) {
  const w = workoutRows({ exerciseId, sets, more });
  expect((await push(u.accessToken, w.changes)).status).toBe(200);
  return w;
}

describe('visibilityFor', () => {
  it('shows every kind in the feed unless set to hidden or off', () => {
    expect(visibilityFor({}, 'gtg')).toBe('feed');
    expect(visibilityFor({ strava_visibility: 'hidden' }, 'gtg')).toBe('feed');
    expect(visibilityFor({ strava_visibility: ['hidden'] }, 'gtg')).toBe('feed');
    expect(visibilityFor({ strava_visibility: { gtg: 'private' } }, 'gtg')).toBe('feed');
    expect(visibilityFor({ strava_visibility: { gtg: 'hidden', strength: 'off' } }, 'gtg')).toBe('hidden');
    expect(visibilityFor({ strava_visibility: { gtg: 'hidden', strength: 'off' } }, 'strength')).toBe('off');
    expect(visibilityFor({ strava_visibility: { gtg: 'hidden' } }, 'max_test')).toBe('feed');
  });
});

describe('workouts on Strava, by kind', () => {
  it('shows in the feed by default: no hide call', async () => {
    const u = await connectedUser();
    const w = await pushed(u, u.exerciseId, [{ weight_kg: 60, reps: 8 }]);
    expect(fake.uploads).toHaveLength(1);
    expect(fake.hides).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', hide_from_home: 0, hidden: null, last_error: null });
  });

  it('hides a strength workout from the feed once Strava has made the activity', async () => {
    const u = await connectedUser({ strength: 'hidden' });
    const w = await pushed(u, u.exerciseId, [{ weight_kg: 60, reps: 8 }]);
    const activity = fake.activities[0]!;
    expect(fake.hides.map((c) => [c.path, c.json, c.auth])).toEqual([[`/api/v3/activities/${activity.id}`, { hide_from_home: true }, 'Bearer access-1']]);
    expect(activity.hide_from_home).toBe(true);
    expect(await uploadRow(w.workoutId)).toMatchObject({
      status: 'done', strava_activity_id: String(activity.id), hide_from_home: 1, hidden: 'done', last_error: null,
    });
  });

  it('each kind follows its own setting: strength, mobility and max test', async () => {
    const u = await connectedUser({ strength: 'off', mobility: 'hidden', max_test: 'feed' });
    const strength = await pushed(u, u.exerciseId, [{ weight_kg: 60, reps: 8 }]);
    expect(fake.uploads).toHaveLength(0);
    expect(await uploadRow(strength.workoutId)).toMatchObject({ status: 'skipped', last_error: 'strength_off' });

    const mobility = await pushed(u, u.stretchId, [{ hold_s: 60 }]);
    expect(fake.uploads.at(-1)!.upload!.fields.sport_type).toBe('Workout');
    expect(await uploadRow(mobility.workoutId)).toMatchObject({ status: 'done', hidden: 'done' });

    // The GTG screen's max test: a one-set workout, the set flagged.
    const maxTest = await pushed(u, u.exerciseId, [{ reps: 14, type: 'failure', is_max_test: true }]);
    expect(await uploadRow(maxTest.workoutId)).toMatchObject({ status: 'done', hide_from_home: 0, hidden: null });
    expect(fake.uploads).toHaveLength(2);
    expect(fake.hides).toHaveLength(1);

    // A max test inside a session (a warm-up does not count) is a strength workout.
    const session = await pushed(u, u.exerciseId, [{ weight_kg: 40, reps: 10, type: 'warmup' }, { reps: 14, is_max_test: true }, { weight_kg: 60, reps: 8 }]);
    expect(await uploadRow(session.workoutId)).toMatchObject({ status: 'skipped', last_error: 'strength_off' });
    const warmedUp = await pushed(u, u.exerciseId, [{ weight_kg: 40, reps: 10, type: 'warmup' }, { reps: 14, is_max_test: true }]);
    expect(await uploadRow(warmedUp.workoutId)).toMatchObject({ status: 'done' });
  });

  it('a kind turned off after the workout was queued is skipped when it comes up', async () => {
    const u = await connectedUser();
    const w = workoutRows({ exerciseId: u.exerciseId, sets: [{ weight_kg: 60, reps: 8 }] });
    await push(u.accessToken, w.changes, noKeyEnv); // synced, not queued (no key)
    await enqueueFinishedWorkouts(env.DB, u.userId, [w.workoutId]);
    await setVisibility(u.userId, { strength: 'off' });
    await processUploads(stravaEnv);
    expect(fake.sends).toHaveLength(0);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'skipped', last_error: 'strength_off' });
  });

  it('auto-upload off still wins over a kind shown in the feed', async () => {
    const u = await connectedUser();
    await setAutoUpload(u.userId, false);
    const w = await pushed(u, u.exerciseId, [{ weight_kg: 60, reps: 8 }]);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'skipped', last_error: 'auto_upload_off' });
  });

  it('a file still processing is hidden by the run that learns its activity, as it was sent', async () => {
    fake.processingPolls = POLLS_AFTER_UPLOAD; // processing at every poll of the first run
    const u = await connectedUser({ strength: 'hidden' });
    const w = await pushed(u, u.exerciseId, [{ weight_kg: 60, reps: 8 }]);
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({ status: 'pending', hide_from_home: 1, hidden: null });
    expect(fake.hides).toHaveLength(0);
    // Changing the setting now does not change a file Strava already has.
    await setVisibility(u.userId, { strength: 'feed' });
    await processUploads(stravaEnv, {}, row.next_attempt_at! + 1);
    expect(fake.hides).toHaveLength(1);
    expect(fake.activities[0]!.hide_from_home).toBe(true);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', hidden: 'done' });
  });

  it('hides the manual activity a refused file falls back to', async () => {
    fake.fileErrors.push('Unknown exercise_type NOT_A_TYPE');
    const u = await connectedUser({ strength: 'hidden' });
    const w = await pushed(u, u.exerciseId, [{ weight_kg: 60, reps: 8 }]);
    expect(fake.creates).toHaveLength(1);
    expect(fake.hides).toHaveLength(1);
    expect(await uploadRow(w.workoutId)).toMatchObject({ status: 'done', sent_as: 'manual', hidden: 'done' });
  });

  it('a hide Strava refuses leaves the workout done, recorded as not hidden', async () => {
    fake.hideOverrides.push(() => Response.json({ message: 'Server Error' }, { status: 500 }));
    const u = await connectedUser({ strength: 'hidden' });
    const w = await pushed(u, u.exerciseId, [{ weight_kg: 60, reps: 8 }]);
    const row = (await uploadRow(w.workoutId))!;
    expect(row).toMatchObject({ status: 'done', strava_activity_id: String(fake.activities[0]!.id), hidden: 'failed' });
    expect(row.last_error).toMatch(/^hide failed: Strava hide activity failed: HTTP 500/);
    expect(fake.uploads).toHaveLength(1);
  });
});
