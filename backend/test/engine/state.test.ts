import { describe, expect, it } from 'vitest';
import { computeTrainingState } from '../../src/engine/state';
import type { ExerciseSettings } from '../../src/shared/exercise-settings';
import { TrainingState } from '../../src/shared/training-state';
import fixture from '../../src/engine/__fixtures__/state.json';
import { type FixtureInput, buildInput, ms } from './fixture-input';

describe('computeTrainingState', () => {
  const actual = computeTrainingState(buildInput(fixture.input as FixtureInput));

  it('matches the hand-computed state (ready_at compared separately)', () => {
    const strip = (s: unknown) => ({
      ...(s as TrainingState),
      muscles: (s as TrainingState).muscles.map((m) => ({ ...m, ready_at: m.ready_at === null ? null : 'set' })),
    });
    expect(strip(actual)).toEqual(strip(fixture.expected));
  });

  it('chest ready_at is within 60 s after the hand-solved time', () => {
    const expected = ms(fixture.expected.muscles[0]!.ready_at!);
    const got = ms(actual.muscles[0]!.ready_at!);
    expect(got).toBeGreaterThanOrEqual(expected - 1_000);
    expect(got - expected).toBeLessThanOrEqual(61_000);
  });

  it('is valid against the TrainingState wire schema', () => {
    expect(() => TrainingState.parse(actual)).not.toThrow();
  });

  it('flags deload reasons on exercises', () => {
    // 8 weeks of identical bench sessions → no_deload_8w on every exercise (rule 4).
    const now = '2026-09-30T08:00:00.000Z';
    const sets = Array.from({ length: 8 }, (_, k) => {
      const start = new Date(ms(now) - (k * 7 + 1) * 86_400_000).toISOString();
      return [0, 1, 2].map((i) => ({
        id: `w${k}-${i}`, workoutId: `w${k}`, workoutStartedAt: start, exerciseId: 'barbell-bench-press',
        weightKg: 100, reps: 8, rir: 2,
      }));
    }).flat();
    const state = computeTrainingState(buildInput({ ...(fixture.input as FixtureInput), sets }));
    expect(state.exercises_next[0]!.deload_flag).toEqual({ reasons: ['e1rm_stall', 'no_deload_8w'] });
  });

  describe('per-exercise settings', () => {
    const settings = (over: Partial<ExerciseSettings>): ExerciseSettings => ({
      exerciseId: 'barbell-bench-press', repsMin: null, repsMax: null, loadIncrementKg: null, ignoreNextTarget: false,
      suppressWarnings: [], preference: null, maxTestIntervalDays: null, reason: null, ...over,
    });
    const stateWith = (e: ExerciseSettings) =>
      computeTrainingState(buildInput({ ...(fixture.input as FixtureInput), exerciseSettings: [e] }));
    const bench = (s: TrainingState) => s.exercises_next.find((e) => e.exercise_id === 'barbell-bench-press')!;

    it('ignore_next_target gives next_target null and the reason as next_target_note', () => {
      const entry = bench(stateWith(settings({ ignoreNextTarget: true, reason: 'Follows the GTG policy' })));
      expect(entry.next_target).toBeNull();
      expect(entry.next_target_note).toBe('Follows the GTG policy');
      expect(() => TrainingState.parse(stateWith(settings({ ignoreNextTarget: true, reason: 'x' })))).not.toThrow();
    });

    it('drops e1rm_stall from deload reasons and lists it under suppressed', () => {
      const now = '2026-09-30T08:00:00.000Z';
      const sets = Array.from({ length: 8 }, (_, k) => {
        const start = new Date(ms(now) - (k * 7 + 1) * 86_400_000).toISOString();
        return [0, 1, 2].map((i) => ({
          id: `w${k}-${i}`, workoutId: `w${k}`, workoutStartedAt: start, exerciseId: 'barbell-bench-press',
          weightKg: 100, reps: 8, rir: 2,
        }));
      }).flat();
      const stateOf = (e: ExerciseSettings[]) =>
        computeTrainingState(buildInput({ ...(fixture.input as FixtureInput), sets, exerciseSettings: e }));
      expect(bench(stateOf([])).deload_flag).toEqual({ reasons: ['e1rm_stall', 'no_deload_8w'] });
      expect(bench(stateOf([])).suppressed).toBeUndefined();

      const one = bench(stateOf([settings({ suppressWarnings: ['e1rm_stall'], reason: 'Deliberate maintenance block' })]));
      expect(one.deload_flag).toEqual({ reasons: ['no_deload_8w'] });
      expect(one.suppressed).toEqual([{ code: 'e1rm_stall', reason: 'Deliberate maintenance block' }]);

      const both = bench(stateOf([settings({ suppressWarnings: ['e1rm_stall', 'no_deload_8w'], reason: 'Deliberate maintenance block' })]));
      expect(both).not.toHaveProperty('deload_flag');
      expect(both.suppressed!.map((s) => s.code)).toEqual(['e1rm_stall', 'no_deload_8w']);
      expect(() => TrainingState.parse(stateOf([settings({ suppressWarnings: ['e1rm_stall'], reason: 'r' })]))).not.toThrow();
    });

    it('does not list a suppressed code that did not fire', () => {
      const entry = bench(stateWith(settings({ suppressWarnings: ['rir_drift'], reason: 'r' })));
      expect(entry).not.toHaveProperty('suppressed');
    });

    it('without the switch the target stays and there is no note', () => {
      const entry = bench(stateWith(settings({ repsMin: 5, repsMax: 8, reason: null })));
      expect(entry.next_target).not.toBeNull();
      expect(entry.next_target!.rep_range_source).toBe('exercise_setting');
      expect(entry).not.toHaveProperty('next_target_note');
    });
  });

  describe('exclude from trends (#41 - Exclude from trends)', () => {
    const now = '2026-09-30T08:00:00.000Z';
    const session = (id: string, daysAgo: number, weightKg: number, reps: number, excludeFromTrends = false) =>
      [0, 1, 2].map((i) => ({
        id: `${id}-${i}`, workoutId: id, workoutStartedAt: new Date(ms(now) - daysAgo * 86_400_000).toISOString(),
        exerciseId: 'barbell-bench-press', weightKg, reps, rir: 2, ...(excludeFromTrends ? { excludeFromTrends } : {}),
      }));
    const base = [...session('a', 12, 80, 8), ...session('b', 8, 82.5, 8)];
    // A deliberately light session (a sick day, a deload by choice) that must not drag the progression down.
    const light = session('c', 2, 50, 12, true);
    const stateOf = (sets: ReturnType<typeof session>) =>
      computeTrainingState(buildInput({ ...(fixture.input as FixtureInput), now, sets: sets.map((s) => ({ ...s })) }));
    const bench = (s: TrainingState) => s.exercises_next.find((e) => e.exercise_id === 'barbell-bench-press')!;

    it('an excluded session does not move next_target or e1rm_trend, but moves last_performed_at', () => {
      const without = bench(stateOf(base));
      const withExcluded = bench(stateOf([...base, ...light]));
      const counted = bench(stateOf([...base, ...light.map(({ excludeFromTrends: _x, ...s }) => s)]));
      expect({ ...withExcluded, last_performed_at: without.last_performed_at }).toEqual(without);
      // The athlete did the session, so it is the last time they performed the lift.
      expect(withExcluded.last_performed_at).toBe(counted.last_performed_at);
      expect(counted.last_performed_at).not.toBe(without.last_performed_at);
      // Counted, the same session does change what the engine reads.
      expect(counted.next_target).not.toEqual(without.next_target);
    });

    it('excluded sets still count in weekly_hard_sets and recovery', () => {
      const muscles = (s: TrainingState) => s.muscles.find((m) => m.id === 'chest')!;
      const counted = stateOf([...base, ...light.map(({ excludeFromTrends: _x, ...s }) => s)]);
      const excluded = stateOf([...base, ...light]);
      expect(muscles(excluded)).toEqual(muscles(counted));
      expect(muscles(excluded).weekly_hard_sets).toBeGreaterThan(muscles(stateOf(base)).weekly_hard_sets);
    });

    it('an exercise whose every session is excluded is listed with last_performed_at and no trend, target or deload flag', () => {
      expect(stateOf(light).exercises_next.find((e) => e.exercise_id === 'barbell-bench-press')).toEqual({
        exercise_id: 'barbell-bench-press', last_performed_at: expect.any(String), e1rm_trend: null, next_target: null,
      });
    });
  });
});
