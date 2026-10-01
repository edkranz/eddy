import { describe, expect, it } from 'vitest';
import { computeTrainingState } from '../../src/engine/state';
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
});
