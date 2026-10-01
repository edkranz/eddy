import type { EngineActivity, EngineExercise, EngineInput, MuscleParams } from '../src/engine/types';

export const NOW = Date.parse('2026-09-30T08:00:00.000Z');
export const MIN = 60_000;
export const HOUR = 3_600_000;
export const DAY = 86_400_000;

export const TEST_MUSCLES: MuscleParams[] = [
  { id: 'calves', tauH: 24, capacityC: 8, weeklyMin: 10, weeklyMax: 20 },
  { id: 'quads', tauH: 36, capacityC: 8, weeklyMin: 10, weeklyMax: 20 },
  { id: 'hamstrings', tauH: 36, capacityC: 8, weeklyMin: 10, weeklyMax: 20 },
  { id: 'glutes', tauH: 36, capacityC: 8, weeklyMin: 10, weeklyMax: 20 },
  { id: 'hip_flexors', tauH: 30, capacityC: 8, weeklyMin: 10, weeklyMax: 20 },
  { id: 'biceps', tauH: 24, capacityC: 8, weeklyMin: 10, weeklyMax: 20 },
];

export function engineInput(overrides: Partial<EngineInput> = {}): EngineInput {
  return {
    now: NOW,
    timezone: 'Australia/Sydney',
    trainingStatus: 'trained',
    muscles: TEST_MUSCLES,
    exercises: new Map(),
    sets: [],
    gtgSets: [],
    activities: [],
    bodyweightKg: 80,
    hrRest: 55,
    hrMax: 190,
    sex: 'male',
    proteinGPerKg: 1.6,
    foodLogs: [],
    skillGoals: [],
    skillMeasurements: [],
    templateTargets: new Map(),
    plateInventory: { barKg: 20, plates: [] },
    ...overrides,
  };
}

export function activity(
  a: Partial<EngineActivity> & Pick<EngineActivity, 'id' | 'type' | 'startedAt' | 'endedAt'>,
): EngineActivity {
  return {
    distanceM: null, hrAvg: null, hrMax: null, ascentM: null, descentM: null, intensityOverride: null,
    ...a,
  };
}

/** Minimal EngineExercise for rules that only read category and muscles. */
export function exercise(
  id: string,
  category: string,
  muscles: [muscleId: string, role: 'primary' | 'secondary'][],
): EngineExercise {
  return { id, category, muscles: muscles.map(([muscleId, role]) => ({ muscleId, role })) } as unknown as EngineExercise;
}

export interface ActivityJson {
  id: string;
  type: EngineActivity['type'];
  started_at: string;
  ended_at: string;
  distance_m: number | null;
  hr_avg: number | null;
  hr_max: number | null;
  ascent_m: number | null;
  descent_m: number | null;
  intensity_override: EngineActivity['intensityOverride'];
}

export function fromJson(a: ActivityJson): EngineActivity {
  return {
    id: a.id, type: a.type, startedAt: Date.parse(a.started_at), endedAt: Date.parse(a.ended_at),
    distanceM: a.distance_m, hrAvg: a.hr_avg, hrMax: a.hr_max, ascentM: a.ascent_m, descentM: a.descent_m,
    intensityOverride: a.intensity_override,
  };
}
