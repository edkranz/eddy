import { env } from 'cloudflare:test';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { buildWorkoutActivity, strengthFile, strengthSet, type SummarySet } from '../src/strava/activity';
import { duplicateOf, getUpload, isProcessing, StravaHttpError, uploadActivity, type UploadActivity } from '../src/strava/api';
import { applyChanges } from '../src/sync/service';
import { createTestUser } from './helpers';
import { FakeServices, insertExercise, uploadResponse, workoutRows } from './strava-helpers';

afterEach(() => vi.restoreAllMocks());

const set = (p: Partial<SummarySet>): SummarySet => ({
  type: 'normal', side: null, weight_kg: null, added_kg: null, assist_kg: null, reps: null, hold_s: null, duration_s: null,
  distance_m: null, ...p,
});

describe('strength file', () => {
  it('holds every working set in workout order, in kg, with whole reps and seconds', () => {
    const file = strengthFile([
      { exerciseType: 'BARBELL_BENCH_PRESS', trackingType: 'weight_reps', sets: [
        set({ type: 'warmup', weight_kg: 20, reps: 10 }), set({ weight_kg: 62.5, reps: 8 }), set({ type: 'failure', weight_kg: 62.5, reps: 6 }),
        set({ weight_kg: 0, reps: 12 }), set({ weight_kg: 60 }), // no load: reps only; no reps: nothing to log
      ] },
      { exerciseType: 'DUMBBELL_LUNGE', trackingType: 'reps_per_side', sets: [
        set({ side: 'left', weight_kg: 12.345, reps: 10 }), set({ side: 'right', weight_kg: 12.345, reps: 10 }),
      ] },
      { exerciseType: 'PULL_UP', trackingType: 'bodyweight_reps', sets: [
        set({ reps: 5, added_kg: 20, assist_kg: 5 }), set({ reps: 6, assist_kg: 15 }), set({ reps: 7 }),
      ] },
      { exerciseType: 'PLANK', trackingType: 'hold', sets: [set({ hold_s: 45.6 }), set({ hold_s: 0.2 })] },
      { exerciseType: 'SIDE_PLANK', trackingType: 'hold_per_side', sets: [set({ side: 'left', hold_s: 30 }), set({ side: 'right', hold_s: 28 })] },
      { exerciseType: 'JUMP_ROPE', trackingType: 'duration', sets: [set({ duration_s: 90.4 })] },
      { exerciseType: 'ROWING_MACHINE', trackingType: 'distance_duration', sets: [set({ distance_m: 500, duration_s: 105 }), set({ distance_m: 500 })] },
    ], '2026-01-15T08:30:00.000Z', 3600, 'Australia/Sydney')!;
    expect(file).toEqual({
      version: '1.0', start_time: '2026-01-15T08:30:00Z', utc_offset: 11 * 3600, elapsed_time: 3600, creator: { name: 'Eddy' },
      sets: [
        { exercise_type: 'BARBELL_BENCH_PRESS', repetitions: 8, weight: 62.5 },
        { exercise_type: 'BARBELL_BENCH_PRESS', repetitions: 6, weight: 62.5 },
        { exercise_type: 'BARBELL_BENCH_PRESS', repetitions: 12 },
        { exercise_type: 'DUMBBELL_LUNGE', repetitions: 10, weight: 12.35 },
        { exercise_type: 'PULL_UP', repetitions: 5, weight: 15 },
        { exercise_type: 'PULL_UP', repetitions: 6 },
        { exercise_type: 'PULL_UP', repetitions: 7 },
        { exercise_type: 'PLANK', duration: 46 },
        { exercise_type: 'SIDE_PLANK', duration: 30 },
        { exercise_type: 'JUMP_ROPE', duration: 90 },
        { exercise_type: 'ROWING_MACHINE', duration: 105 },
      ],
    });
    for (const s of file.sets) {
      if (s.repetitions !== undefined) expect(Number.isInteger(s.repetitions)).toBe(true);
      if (s.duration !== undefined) expect(Number.isInteger(s.duration)).toBe(true);
      expect(s).not.toHaveProperty('start_time');
    }
    // JSON keeps no undefined keys and stays a plain object Strava can read.
    expect(JSON.parse(JSON.stringify(file))).toEqual(file);
  });

  it('a weighted hold sends its weight; an unloaded hold sends only its time', () => {
    expect(strengthSet(set({ hold_s: 40.2, weight_kg: 16 }), 'hold_per_side', 'FARMERS_CARRY')).toEqual({ exercise_type: 'FARMERS_CARRY', duration: 40, weight: 16 });
    expect(strengthSet(set({ hold_s: 40, weight_kg: 12.345 }), 'hold', 'X')).toEqual({ exercise_type: 'X', duration: 40, weight: 12.35 });
    expect(strengthSet(set({ hold_s: 40, weight_kg: 0 }), 'hold', 'X')).toEqual({ exercise_type: 'X', duration: 40 });
    expect(strengthSet(set({ hold_s: 40 }), 'hold', 'PLANK')).toEqual({ exercise_type: 'PLANK', duration: 40 });
  });

  it('gives the UTC offset in force at the start, in seconds (negative west of UTC)', () => {
    const one = [{ exerciseType: 'CURL_GENERIC', trackingType: 'weight_reps', sets: [set({ weight_kg: 10, reps: 10 })] }];
    expect(strengthFile(one, '2026-07-15T08:30:00Z', 600, 'Australia/Sydney')!.utc_offset).toBe(10 * 3600);
    expect(strengthFile(one, '2026-01-15T16:30:00Z', 600, 'America/Los_Angeles')!.utc_offset).toBe(-8 * 3600);
    expect(strengthFile(one, '2026-01-15T16:30:00Z', 600, 'Asia/Kolkata')!.utc_offset).toBe(5.5 * 3600);
  });

  it('is null when no working set has a value Strava logs (it needs at least one set)', () => {
    expect(strengthFile([
      { exerciseType: 'ROWING_MACHINE', trackingType: 'distance_duration', sets: [set({ distance_m: 2000 })] },
      { exerciseType: 'BENCH_PRESS_GENERIC', trackingType: 'weight_reps', sets: [set({ type: 'warmup', weight_kg: 20, reps: 10 })] },
    ], '2026-01-15T08:30:00Z', 600, 'UTC')).toBeNull();
    expect(strengthSet(set({ reps: 0 }), 'weight_reps', 'X')).toBeNull();
  });

  // Which exercise_type an exercise gets is exercise-types.ts's job (and its tests'): here it only has to be one.
  it('is built from the workout, with a Strava exercise_type for every set', async () => {
    const u = await createTestUser();
    const exerciseId = `ex-${crypto.randomUUID()}`;
    const muscles = [{ muscle_id: 'chest', role: 'primary' }, { muscle_id: 'triceps', role: 'secondary' }];
    await insertExercise(u.userId, exerciseId, { name: 'Bench Press', category: 'strength', muscles, equipment: ['barbell', 'bench'] });
    const w = workoutRows({ exerciseId, startedAt: '2026-01-15T08:30:00.000Z', endedAt: '2026-01-15T09:00:00.000Z',
      sets: [{ weight_kg: 60, reps: 8, completed_at: '2026-01-15T08:35:00.000Z' }] });
    const res = await applyChanges(env.DB, u.userId, w.changes);
    expect(res.rejected).toEqual([]);
    const prepared = (await buildWorkoutActivity(env.DB, u.userId, w.workoutId))!;
    expect(prepared.file).toEqual({
      version: '1.0', start_time: '2026-01-15T08:30:00Z', utc_offset: expect.any(Number), elapsed_time: 1800, creator: { name: 'Eddy' },
      sets: [{ exercise_type: expect.any(String), repetitions: 8, weight: 60 }],
    });
    expect(prepared.file!.sets[0]!.exercise_type).toMatch(/^[A-Z0-9_]+$/);
    expect(prepared.activity).toMatchObject({ name: 'Push day', sport_type: 'WeightTraining', elapsed_time: 1800, trainer: true });
  });
});

describe('Strava upload API', () => {
  const upload: UploadActivity = {
    file: '{"version":"1.0"}', name: 'Push day', sport_type: 'WeightTraining', description: 'Bench Press 3×8 @ 60 kg',
    trainer: true, external_id: 'eddy-w1',
  };
  const stub = (answer: () => Response) => vi.spyOn(globalThis, 'fetch').mockImplementation(async () => answer());
  const thrown = async (p: Promise<unknown>) => (await p.catch((e: unknown) => e)) as StravaHttpError;

  it('posts the file and its fields as multipart form data, and returns the upload id from id_str', async () => {
    const fake = new FakeServices().install();
    const status = await uploadActivity('tok', upload);
    expect(status).toEqual({ id: '9007199254740993', activityId: null, error: null, status: 'Your activity is still being processed.', duplicate: false });
    expect(isProcessing(status)).toBe(true);
    const c = fake.uploads[0]!;
    expect(c.auth).toBe('Bearer tok');
    expect(c.upload).toEqual({
      fields: { data_type: 'json', name: 'Push day', sport_type: 'WeightTraining', description: 'Bench Press 3×8 @ 60 kg', trainer: '1', external_id: 'eddy-w1' },
      filename: 'eddy-w1.json', file: { version: '1.0' },
    });
  });

  it('reads 64-bit ids digit for digit, even without id_str', async () => {
    stub(() => new Response('{"id": 18446744073709551615, "error": null, "status": "Your activity is ready.", "activity_id": 12345678901234567890}'));
    expect(await getUpload('tok', '1')).toMatchObject({ id: '18446744073709551615', activityId: '12345678901234567890', duplicate: false });
  });

  it('flags the outcomes where Strava may have taken the file anyway', async () => {
    const outcome = async (answer: () => Response) => {
      vi.restoreAllMocks();
      stub(answer);
      return thrown(uploadActivity('tok', upload));
    };
    expect((await outcome(() => { throw new TypeError('lost'); })).ambiguous).toBe(true);
    expect((await outcome(() => new Response('{}', { status: 502 }))).ambiguous).toBe(true);
    expect((await outcome(() => new Response('', { status: 201 }))).ambiguous).toBe(true);
    expect((await outcome(() => new Response('{"status": "ok"}', { status: 201 }))).ambiguous).toBe(true);
    const limited = await outcome(() => new Response('{}', { status: 429 }));
    expect([limited.status, limited.ambiguous]).toEqual([429, false]);
    expect(limited.retryAt).toBeGreaterThan(Date.now());
    expect((await outcome(() => new Response('{}', { status: 401 }))).ambiguous).toBe(false);
    const refused = await outcome(() => Response.json({ message: 'Bad Request', errors: [{ field: 'file', code: 'invalid' }] }, { status: 400 }));
    expect([refused.status, refused.ambiguous]).toEqual([400, false]);
    expect(refused.message).toContain('HTTP 400');
  });

  it('returns a refusal Strava gives as an upload status, with the duplicate it names', async () => {
    stub(() => uploadResponse({ id: '5', error: 'eddy-w1.json duplicate of activity 21234316', status: 'There was an error processing your activity.' }, 400));
    const status = await uploadActivity('tok', upload);
    expect(status).toMatchObject({ id: '5', activityId: '21234316', duplicate: true });
    expect(isProcessing(status)).toBe(false);
  });

  it('polls GET /uploads/:id: ready, a processing error, deleted since, and failures that are never ambiguous', async () => {
    const fake = new FakeServices().install();
    fake.pollOverrides.push(() => uploadResponse({ id: '9', status: 'Your activity is ready.', activity_id: 77 }));
    expect(await getUpload('tok', '9')).toEqual({ id: '9', activityId: '77', error: null, status: 'Your activity is ready.', duplicate: false });
    expect(fake.polls[0]!.path).toBe('/api/v3/uploads/9');
    fake.pollOverrides.push(() => uploadResponse({ id: '9', error: 'Unknown exercise_type FOO', status: 'There was an error processing your activity.' }));
    const bad = await getUpload('tok', '9');
    expect(bad).toMatchObject({ activityId: null, error: 'Unknown exercise_type FOO', duplicate: false });
    expect(isProcessing(bad)).toBe(false);
    fake.pollOverrides.push(() => uploadResponse({ id: '9', status: 'The created activity has been deleted.' }));
    expect(isProcessing(await getUpload('tok', '9'))).toBe(false);
    fake.pollOverrides.push(() => Response.json({ message: 'Record Not Found' }, { status: 404 }));
    const missing = await thrown(getUpload('tok', '9'));
    expect([missing.status, missing.ambiguous]).toEqual([404, false]);
    vi.restoreAllMocks();
    stub(() => { throw new TypeError('lost'); });
    const lost = await thrown(getUpload('tok', '9'));
    expect([lost.status, lost.ambiguous]).toEqual([0, false]);
  });

  it('reads the duplicate activity out of the Strava error, plain or as an HTML link', () => {
    expect(duplicateOf('Test_Walk.gpx duplicate of activity 21234316')).toEqual({ activityId: '21234316' });
    expect(duplicateOf("eddy-w1.json duplicate of <a href='/activities/42' target='_blank'>activity 42</a>")).toEqual({ activityId: '42' });
    expect(duplicateOf('eddy-w1.json duplicate of &lt;a href=&#39;/activities/43&#39;&gt;activity 43&lt;/a&gt;')).toEqual({ activityId: '43' });
    expect(duplicateOf('eddy-w1.json duplicate of an activity')).toEqual({ activityId: null });
    expect(duplicateOf('Unknown exercise_type FOO')).toBeNull();
  });
});
