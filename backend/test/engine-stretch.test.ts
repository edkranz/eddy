import { describe, expect, it } from 'vitest';
import { setEvents } from '../src/engine/set-events';
import { computeTrainingState } from '../src/engine/state';
import { MAX_STRETCH_SET_S, isStretchExercise, stretchMinutes7d, stretchSecondsForSet } from '../src/engine/stretch';
import { EXERCISES, HOUR, NOW, baseInput, set } from './fixtures/engine-stretch';

const E = (id: string) => EXERCISES.get(id)!;

describe('isStretchExercise', () => {
  it('is true only for stretch and mobility', () => {
    expect(isStretchExercise(E('half-split-stretch'))).toBe(true);
    expect(isStretchExercise(E('deep-squat-hold'))).toBe(true);
    expect(isStretchExercise(E('romanian-deadlift'))).toBe(false);
    expect(isStretchExercise({ category: 'cardio' })).toBe(false);
    expect(isStretchExercise(undefined)).toBe(false);
  });
});

describe('stretchSecondsForSet', () => {
  it.each([
    ['per-side hold logged per side', 'half-split-stretch', { holdS: 60, side: 'left' }, 60],
    ['per-side hold logged once with side NULL counts both sides', 'half-split-stretch', { holdS: 60, side: null }, 120],
    ['bilateral hold', 'butterfly-stretch', { holdS: 60, side: null }, 60],
    ['duration drill', 'cat-cow', { durationS: 45 }, 45],
    ['reps_per_side with duration and side NULL', 'hip-cars', { reps: 5, durationS: 30, side: null }, 60],
    ['reps only (no time) counts nothing', 'hip-cars', { reps: 5, side: 'left' }, 0],
    ['hold_s 0 falls back to duration_s', 'butterfly-stretch', { holdS: 0, durationS: 30 }, 30],
    ['typo 3600 s is capped per set', 'butterfly-stretch', { holdS: 3600 }, MAX_STRETCH_SET_S],
    ['negative is ignored', 'butterfly-stretch', { holdS: -5 }, 0],
    ['strength sets never count', 'romanian-deadlift', { reps: 8, holdS: 60 }, 0],
  ] as const)('%s', (_label, exId, fields, expected) => {
    expect(stretchSecondsForSet(set({ exerciseId: exId, ...fields }), E(exId))).toBe(expected);
  });
});

describe('stretchMinutes7d', () => {
  it('sums primary-muscle stretch time over the rolling 7 days, rounded to 0.1 min', () => {
    const input = baseInput({
      sets: [
        set({ exerciseId: 'half-split-stretch', holdS: 60, side: 'left' }),
        set({ exerciseId: 'half-split-stretch', holdS: 60, side: 'right' }),
        set({ exerciseId: 'pigeon-stretch', holdS: 45, side: null }),
        set({ exerciseId: 'butterfly-stretch', holdS: 40, type: 'warmup' }),
        set({ exerciseId: 'butterfly-stretch', holdS: 600, at: NOW - 7 * 24 * HOUR }),
        set({ exerciseId: 'butterfly-stretch', holdS: 600, at: NOW + 1 }),
        set({ exerciseId: 'deep-squat-hold', holdS: 30, at: NOW }),
      ],
    });
    const mins = stretchMinutes7d(input);
    expect(mins.get('hamstrings')).toBe(2);
    expect(mins.get('glutes')).toBe(2); // pigeon 90 s + deep squat 30 s
    expect(mins.get('adductors')).toBe(1.2); // butterfly 40 s (warm-up still counts) + deep squat 30 s = 70 s
    expect(mins.get('calves')).toBe(0.5); // deep squat primary only; half-split lists calves as secondary
    expect(mins.has('chest')).toBe(false);
  });
});

describe('guards: stretch and mobility sets are fatigue-neutral (spec 7.1, 7.2)', () => {
  it('produces no fatigue events for stretch or mobility sets, even at RIR 0 or type failure', () => {
    const input = baseInput({
      sets: [
        set({ exerciseId: 'half-split-stretch', holdS: 60, side: 'left', rir: 0 }),
        set({ exerciseId: 'deep-squat-hold', holdS: 60, rir: 0, type: 'failure' }),
      ],
    });
    expect(setEvents(input)).toEqual([]);
  });

  it('still produces events for strength sets alongside them', () => {
    const input = baseInput({
      sets: [
        set({ exerciseId: 'romanian-deadlift', weightKg: 100, reps: 8, rir: 1 }),
        set({ exerciseId: 'butterfly-stretch', holdS: 60, rir: 0 }),
      ],
    });
    const muscles = new Set(setEvents(input).map((e) => e.muscleId));
    expect(muscles.has('hamstrings')).toBe(true);
    expect(muscles.has('adductors')).toBe(false);
  });

  it('adds no weekly hard sets and leaves recovery at 100%', () => {
    const state = computeTrainingState(baseInput({
      sets: [set({ exerciseId: 'butterfly-stretch', holdS: 60, rir: 0 }), set({ exerciseId: 'half-split-stretch', holdS: 60, side: 'left', rir: 1 })],
    }));
    for (const id of ['adductors', 'hamstrings']) {
      const m = state.muscles.find((x) => x.id === id)!;
      expect(m.weekly_hard_sets).toBe(0);
      expect(m.recovery_pct).toBe(100);
    }
  });
});
