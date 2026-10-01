import type { EngineExercise, EngineInput, EngineSet, MuscleParams } from '../../src/engine/types';
import { HOUR, NOW, engineInput } from '../engine-input';

export { HOUR, NOW };

type Muscles = { muscleId: string; role: 'primary' | 'secondary' }[];
export const ex = (id: string, category: string, trackingType: string, muscles: Muscles): EngineExercise =>
  ({ id, name: id, category, mechanic: null, equipment: [], trackingType, muscles, eccentricHeavy: false, straightArm: false, bwFactor: null }) as unknown as EngineExercise;

export const EXERCISES = new Map<string, EngineExercise>([
  ['half-split-stretch', ex('half-split-stretch', 'stretch', 'hold_per_side', [{ muscleId: 'hamstrings', role: 'primary' }, { muscleId: 'calves', role: 'secondary' }])],
  ['pigeon-stretch', ex('pigeon-stretch', 'stretch', 'hold_per_side', [{ muscleId: 'glutes', role: 'primary' }])],
  ['butterfly-stretch', ex('butterfly-stretch', 'stretch', 'hold', [{ muscleId: 'adductors', role: 'primary' }])],
  ['deep-squat-hold', ex('deep-squat-hold', 'mobility', 'hold', [{ muscleId: 'adductors', role: 'primary' }, { muscleId: 'glutes', role: 'primary' }, { muscleId: 'calves', role: 'primary' }])],
  ['hip-cars', ex('hip-cars', 'mobility', 'reps_per_side', [{ muscleId: 'hip_flexors', role: 'primary' }])],
  ['cat-cow', ex('cat-cow', 'mobility', 'duration', [{ muscleId: 'lower_back', role: 'primary' }])],
  ['romanian-deadlift', ex('romanian-deadlift', 'strength', 'weight_reps', [{ muscleId: 'hamstrings', role: 'primary' }, { muscleId: 'glutes', role: 'secondary' }])],
]);

export const MUSCLES: MuscleParams[] = ['hamstrings', 'glutes', 'calves', 'adductors', 'hip_flexors', 'lower_back', 'chest']
  .map((id) => ({ id, tauH: 30, capacityC: 8, weeklyMin: 10, weeklyMax: 20 }));

let seq = 0;
export const set = (p: Partial<EngineSet> & { exerciseId: string }): EngineSet => {
  seq += 1;
  return {
    id: `s${seq}`, workoutId: 'w1', workoutStartedAt: NOW - 2 * HOUR, at: NOW - HOUR, sort: seq, type: 'normal', side: null,
    weightKg: null, addedKg: null, assistKg: null, reps: null, holdS: null, durationS: null, distanceM: null, rir: null,
    rirEstimated: false, isMaxTest: false, ...p,
  };
};

export const baseInput = (p: Partial<EngineInput> = {}): EngineInput =>
  engineInput({ muscles: MUSCLES, exercises: EXERCISES, ...p });
