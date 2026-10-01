import { describe, expect, it } from 'vitest';
import { setEvents } from '../src/engine/set-events';
import { computeTrainingState } from '../src/engine/state';
import {
  FLEX_SKILL_MUSCLES, MAX_STRETCH_SET_S, isStretchExercise, resolveFlexGoalMuscles, stretchMinutes7d, stretchSecondsForSet,
  withStretchMinutes,
} from '../src/engine/stretch';
import { TrainingState } from '../src/shared/training-state';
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

describe('resolveFlexGoalMuscles', () => {
  it('uses the curated map for known skill ids', () => {
    expect(resolveFlexGoalMuscles(['front-splits-left'], [], EXERCISES)).toEqual([...FLEX_SKILL_MUSCLES['front-splits-left']!].sort());
  });
  it('adds primary muscles of exercises referenced by the skill steps', () => {
    expect(resolveFlexGoalMuscles(['custom-skill'], [{ skillId: 'custom-skill', exerciseId: 'half-split-stretch' }], EXERCISES)).toEqual(['hamstrings']);
  });
  it("unions, dedupes and sorts across goals, ignoring unknown exercises and other skills' steps", () => {
    expect(resolveFlexGoalMuscles(
      ['pancake', 'custom-skill'],
      [{ skillId: 'custom-skill', exerciseId: 'deep-squat-hold' }, { skillId: 'custom-skill', exerciseId: 'nope' }, { skillId: 'other', exerciseId: 'cat-cow' }],
      EXERCISES,
    )).toEqual(['adductors', 'calves', 'glutes', 'hamstrings', 'lower_back']);
  });
  it('returns nothing for an unknown skill without exercise steps', () => {
    expect(resolveFlexGoalMuscles(['mystery'], [], EXERCISES)).toEqual([]);
  });
});

describe('stretch_min_7d in TrainingState', () => {
  const sets = [
    set({ exerciseId: 'half-split-stretch', holdS: 60, side: 'left' }),
    set({ exerciseId: 'half-split-stretch', holdS: 60, side: 'right' }),
  ];

  it('is present only for flexibility-goal muscles, 0 when none was done', () => {
    const state = computeTrainingState(baseInput({ sets, flexibilityGoalMuscles: ['hamstrings', 'adductors'] }));
    const by = new Map(state.muscles.map((m) => [m.id, m]));
    expect(by.get('hamstrings')!.stretch_min_7d).toBe(2);
    expect(by.get('adductors')!.stretch_min_7d).toBe(0);
    expect(by.get('glutes')).not.toHaveProperty('stretch_min_7d');
    expect(by.get('chest')).not.toHaveProperty('stretch_min_7d');
    expect(() => TrainingState.parse(state)).not.toThrow();
  });

  it('is absent everywhere when there is no active flexibility goal', () => {
    for (const goals of [undefined, []]) {
      const state = computeTrainingState(baseInput({ sets, flexibilityGoalMuscles: goals }));
      expect(state.muscles.some((m) => 'stretch_min_7d' in m)).toBe(false);
    }
  });

  it('withStretchMinutes leaves the muscle objects otherwise untouched', () => {
    const muscles = [{ id: 'hamstrings', recovery_pct: 90 }, { id: 'chest', recovery_pct: 80 }];
    expect(withStretchMinutes(muscles, baseInput({ sets, flexibilityGoalMuscles: ['hamstrings'] }))).toEqual([
      { id: 'hamstrings', recovery_pct: 90, stretch_min_7d: 2 },
      { id: 'chest', recovery_pct: 80 },
    ]);
  });
});
