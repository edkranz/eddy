import type { EngineExercise, EngineInput, MuscleParams } from '../src/engine/types';
import { engineInput } from './engine-input';

/** 2026-10-02 09:00 Friday in Australia/Sydney (AEST, +10). */
export const T0 = Date.parse('2026-10-01T23:00:00.000Z');
export const HOUR = 3_600_000;
export const DAY = 24 * HOUR;

export const MUSCLES: MuscleParams[] = [
  { id: 'lats', tauH: 30, capacityC: 8, weeklyMin: 10, weeklyMax: 20 },
  { id: 'biceps', tauH: 24, capacityC: 8, weeklyMin: 10, weeklyMax: 20 },
  { id: 'chest', tauH: 30, capacityC: 8, weeklyMin: 10, weeklyMax: 20 },
  { id: 'triceps', tauH: 24, capacityC: 8, weeklyMin: 10, weeklyMax: 20 },
  { id: 'quads', tauH: 36, capacityC: 8, weeklyMin: 10, weeklyMax: 20 },
];

export function ex(id: string, muscles: [string, 'primary' | 'secondary'][], category = 'calisthenics'): EngineExercise {
  return {
    id, name: id, category, mechanic: 'compound', equipment: [], equipmentAlternatives: [], trackingType: 'bodyweight_reps', bwFactor: 1,
    eccentricHeavy: false, straightArm: false, muscles: muscles.map(([muscleId, role]) => ({ muscleId, role })),
  } as EngineExercise;
}

/** M6's `engineInput()` with GTG-friendly muscles and exercises at T0. */
export function makeInput(overrides: Partial<EngineInput> = {}): EngineInput {
  return engineInput({
    now: T0,
    muscles: MUSCLES,
    exercises: new Map([
      ['pullups', ex('pullups', [['lats', 'primary'], ['biceps', 'secondary']])],
      ['pushups', ex('pushups', [['chest', 'primary'], ['triceps', 'secondary']])],
      ['barbell-squat', ex('barbell-squat', [['quads', 'primary']], 'strength')],
    ]),
    ...overrides,
  });
}
