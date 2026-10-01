import { describe, expect, it } from 'vitest';
import { defaultStretchTracking } from '../src/mobility';
import { inferTrackingType } from '../src/transform';
import type { FedbExercise } from '../src/types';

const s = (name: string, tracking_type = 'weight_reps', category = 'stretch') => ({ name, category, tracking_type });

describe('defaultStretchTracking', () => {
  it.each([
    ['Hamstring Stretch', 'hold'],
    ["Child's Pose", 'hold'],
    ['Side Neck Stretch', 'hold'],
    ['Calves-SMR', 'duration'],
    ['Iliotibial Tract-SMR', 'duration'],
    ['Arm Circles', 'bodyweight_reps'],
    ['Front Leg Raises', 'bodyweight_reps'],
    ['Inchworm', 'bodyweight_reps'],
    ['Crossover Reverse Lunge', 'bodyweight_reps'],
    ['Torso Rotation', 'bodyweight_reps'],
    ['Dynamic Chest Stretch', 'bodyweight_reps'],
  ])('%s → %s', (name, expected) => {
    expect(defaultStretchTracking(s(name))).toBe(expected);
  });

  it('keeps a tracking type that is already timed or rep-based for stretches', () => {
    expect(defaultStretchTracking(s('Pigeon Stretch', 'hold_per_side'))).toBe('hold_per_side');
    expect(defaultStretchTracking(s('Hip CARs', 'reps_per_side', 'mobility'))).toBe('reps_per_side');
  });

  it('never touches non-stretch categories', () => {
    expect(defaultStretchTracking(s('Barbell Bench Press', 'weight_reps', 'strength'))).toBe('weight_reps');
    expect(defaultStretchTracking(s('Arm Circles', 'weight_reps', 'cardio'))).toBe('weight_reps');
  });
});

describe('free-exercise-db stretches get the name-based tracking type', () => {
  const fedb = (name: string): FedbExercise => ({
    id: name.replace(/\W+/g, '_'), name, force: 'static', level: 'beginner', mechanic: null, equipment: null,
    primaryMuscles: ['hamstrings'], secondaryMuscles: [], instructions: ['Do it.'], category: 'stretching', images: [],
  });

  it.each([
    ['Hamstring Stretch', 'hold'],
    ['Calves-SMR', 'duration'],
    ['Arm Circles', 'bodyweight_reps'],
  ])('%s → %s', (name, expected) => {
    expect(inferTrackingType(fedb(name), 'stretch', [])).toBe(expected);
  });
});
