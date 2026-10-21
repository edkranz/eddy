import { describe, expect, it } from 'vitest';
import { maxTestsState } from '../../src/engine/max-tests';
import { computeTrainingState } from '../../src/engine/state';
import type { ExerciseSettings } from '../../src/shared/exercise-settings';
import { TrainingState } from '../../src/shared/training-state';
import { buildInput, ms, toExercise, toSet, type FixtureSet } from './fixture-input';

const NOW = ms('2026-10-21T02:00:00.000Z'); // 13:00 Wednesday in Australia/Sydney (UTC+11)
const DAY = 86_400_000;
const TZ = 'Australia/Sydney';

function settings(exerciseId: string, maxTestIntervalDays: number | null): ExerciseSettings {
  return {
    exerciseId, repsMin: null, repsMax: null, loadIncrementKg: null, ignoreNextTarget: false, suppressWarnings: [],
    preference: null, maxTestIntervalDays, reason: null,
  };
}
const map = (...s: ExerciseSettings[]) => new Map(s.map((e) => [e.exerciseId, e]));

function maxSet(daysAgo: number, over: Partial<FixtureSet> = {}, index = 0) {
  const at = new Date(NOW - daysAgo * DAY).toISOString();
  return {
    ...toSet({ id: `m${daysAgo}-${index}`, workoutId: `w${daysAgo}`, workoutStartedAt: at, exerciseId: 'squat', weightKg: 100, reps: 5, rir: 0, ...over }, index),
    isMaxTest: true,
  };
}

describe('maxTestsState', () => {
  it('opted-in squat never tested is due', () => {
    expect(maxTestsState(map(settings('squat', 14)), [], NOW, { timezone: TZ })).toEqual([
      { exercise_id: 'squat', interval_days: 14, last_tested_at: null, last: null, due: true },
    ]);
  });

  it('tested 10 days ago with a 14-day interval is not due', () => {
    const [entry] = maxTestsState(map(settings('squat', 14)), [maxSet(10)], NOW, { timezone: TZ });
    expect(entry!.due).toBe(false);
    expect(entry!.last_tested_at).toBe(new Date(NOW - 10 * DAY).toISOString());
  });

  it('tested 15 days ago is due', () => {
    expect(maxTestsState(map(settings('squat', 14)), [maxSet(15)], NOW, { timezone: TZ })[0]!.due).toBe(true);
  });

  it('is due on the interval day itself, counted in local days', () => {
    expect(maxTestsState(map(settings('squat', 14)), [maxSet(14)], NOW, { timezone: TZ })[0]!.due).toBe(true);
    // 13 days and 23 h ago is 14 local days back in Sydney (the test was late the previous evening).
    const lateLastNight = { ...maxSet(14), at: ms('2026-10-06T13:30:00.000Z') }; // 00:30 on 7 Oct local, 14 days before 21 Oct
    expect(maxTestsState(map(settings('squat', 14)), [lateLastNight], NOW, { timezone: TZ })[0]!.due).toBe(true);
    const earlier = { ...maxSet(14), at: ms('2026-10-07T13:30:00.000Z') }; // 00:30 on 8 Oct local, 13 days before
    expect(maxTestsState(map(settings('squat', 14)), [earlier], NOW, { timezone: TZ })[0]!.due).toBe(false);
  });

  it('not opted in is absent', () => {
    const out = maxTestsState(map(settings('squat', null), settings('bench', 28)), [maxSet(3)], NOW, { timezone: TZ });
    expect(out.map((e) => e.exercise_id)).toEqual(['bench']);
  });

  it('last carries weight, reps and e1rm of the newest max-test set', () => {
    const older = maxSet(20, { weightKg: 90, reps: 6 });
    const newer = maxSet(8, { weightKg: 100, reps: 5, rir: 0 }, 1);
    const [entry] = maxTestsState(map(settings('squat', 14)), [newer, older], NOW, { timezone: TZ });
    // Epley with RIR 0: 100 * (1 + 5/30) = 116.67
    expect(entry!.last).toEqual({ weight_kg: 100, reps: 5, e1rm: 116.7 });
  });

  it('ignores ordinary sets, other exercises, future sets and entries excluded from trends', () => {
    const ordinary = { ...maxSet(2), isMaxTest: false };
    const other = maxSet(2, { exerciseId: 'bench' });
    const excluded = { ...maxSet(2), excludeFromTrends: true };
    const out = maxTestsState(map(settings('squat', 14)), [ordinary, other, excluded], NOW, { timezone: TZ });
    expect(out[0]).toMatchObject({ last_tested_at: null, last: null, due: true });
  });

  it('ignores a future set and a warm-up set marked max test', () => {
    const future = { ...maxSet(0), at: NOW + DAY };
    const warmup = maxSet(2, { type: 'warmup' });
    const out = maxTestsState(map(settings('squat', 14)), [future, warmup], NOW, { timezone: TZ });
    expect(out[0]).toMatchObject({ last_tested_at: null, last: null, due: true });
  });

  it('a hold max test reports hold_s', () => {
    const hold = maxSet(3, { weightKg: null, reps: null, holdS: 62, rir: null });
    const exercises = new Map([['plank', toExercise({ id: 'plank', trackingType: 'hold', muscles: [] })]]);
    const [entry] = maxTestsState(map(settings('plank', 14)), [{ ...hold, exerciseId: 'plank' }], NOW, { timezone: TZ, exercises });
    expect(entry!.last).toEqual({ weight_kg: null, reps: 0, e1rm: null, hold_s: 62 });
    expect(entry!.due).toBe(false);
  });

  it('a weighted pull-up reports the effective weight, consistent with e1rm', () => {
    const set = maxSet(3, { weightKg: null, addedKg: 10, reps: 5, rir: 0, exerciseId: 'pull-up' });
    const exercises = new Map([['pull-up', toExercise({ id: 'pull-up', category: 'calisthenics', trackingType: 'bodyweight_reps', bwFactor: 1, muscles: [] })]]);
    const [entry] = maxTestsState(map(settings('pull-up', 14)), [set], NOW, { timezone: TZ, exercises, bodyweightKg: 80 });
    // 80 kg body weight + 10 kg added = 90 kg; Epley with RIR 0: 90 * (1 + 5/30) = 105
    expect(entry!.last).toEqual({ weight_kg: 90, reps: 5, e1rm: 105 });
  });

  it('an assisted pull-up reports the effective (reduced) load', () => {
    const set = maxSet(3, { weightKg: null, assistKg: 20, reps: 5, rir: 0, exerciseId: 'pull-up' });
    const exercises = new Map([['pull-up', toExercise({ id: 'pull-up', category: 'calisthenics', trackingType: 'bodyweight_reps', bwFactor: 1, muscles: [] })]]);
    const [entry] = maxTestsState(map(settings('pull-up', 14)), [set], NOW, { timezone: TZ, exercises, bodyweightKg: 80 });
    expect(entry!.last!.weight_kg).toBe(60);
  });

  it('a max set without an e1rm (over 10 reps) still reports weight and reps', () => {
    const [entry] = maxTestsState(map(settings('squat', 14)), [maxSet(3, { weightKg: 40, reps: 20 })], NOW, { timezone: TZ });
    expect(entry!.last).toEqual({ weight_kg: 40, reps: 20, e1rm: null });
  });

  it('orders entries by exercise id', () => {
    const out = maxTestsState(map(settings('squat', 14), settings('bench', 14)), [], NOW, { timezone: TZ });
    expect(out.map((e) => e.exercise_id)).toEqual(['bench', 'squat']);
  });
});

describe('training state max_tests', () => {
  it('is [] without settings and parses against the wire schema', () => {
    const state = computeTrainingState(buildInput({ now: '2026-10-21T02:00:00.000Z', exercises: [], sets: [] }));
    expect(state.max_tests).toEqual([]);
    expect(() => TrainingState.parse(state)).not.toThrow();
  });

  it('lists an opted-in exercise', () => {
    const state = computeTrainingState(buildInput({
      now: '2026-10-21T02:00:00.000Z', exercises: [], sets: [], exerciseSettings: [settings('squat', 28)],
    }));
    expect(state.max_tests).toEqual([{ exercise_id: 'squat', interval_days: 28, last_tested_at: null, last: null, due: true }]);
  });

  it('decodes a state from before max_tests existed, as []', () => {
    const { max_tests: _omit, ...old } = computeTrainingState(buildInput({ now: '2026-10-21T02:00:00.000Z', exercises: [], sets: [] }));
    expect(TrainingState.parse(old).max_tests).toEqual([]);
  });
});
