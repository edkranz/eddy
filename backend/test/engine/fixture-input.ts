import type { ExerciseSettings } from '../../src/shared/exercise-settings';
import type {
  EngineExercise, EngineInput, EngineSet, FatigueEvent, MuscleParams, PlateInventory, SetType, TemplateTarget,
  TrainingStatus,
} from '../../src/engine/types';

export const ms = (iso: string): number => Date.parse(iso);

export interface FixtureExercise {
  id: string; category?: EngineExercise['category']; mechanic?: EngineExercise['mechanic'];
  equipment?: string[]; trackingType?: EngineExercise['trackingType']; bwFactor?: number | null;
  eccentricHeavy?: boolean; muscles: EngineExercise['muscles'];
}
export interface FixtureSet {
  id: string; workoutId: string; workoutStartedAt: string; exerciseId: string; at?: string; sort?: number;
  type?: SetType; side?: 'left' | 'right' | null; weightKg?: number | null; addedKg?: number | null;
  assistKg?: number | null; reps?: number | null; holdS?: number | null; rir?: number | null; rirEstimated?: boolean;
  excludeFromTrends?: boolean;
}
export interface FixtureInput {
  now: string; status?: TrainingStatus; muscles?: MuscleParams[]; exercises: FixtureExercise[]; sets: FixtureSet[];
  bodyweightKg?: number | null; templateTargets?: Record<string, TemplateTarget>; plateInventory?: PlateInventory;
  exerciseSettings?: ExerciseSettings[];
}
export interface FixtureEvent { at: string; muscleId: string; poolA: number; poolB: number; hardSets: number }

export function toExercise(f: FixtureExercise): EngineExercise {
  return {
    id: f.id, name: f.id, category: f.category ?? 'strength', mechanic: f.mechanic ?? 'compound',
    equipment: f.equipment ?? [], equipmentAlternatives: [], trackingType: f.trackingType ?? 'weight_reps', bwFactor: f.bwFactor ?? null,
    eccentricHeavy: f.eccentricHeavy ?? false, straightArm: false, muscles: f.muscles,
  };
}

export function toSet(f: FixtureSet, index: number): EngineSet {
  return {
    id: f.id, workoutId: f.workoutId, workoutStartedAt: ms(f.workoutStartedAt), exerciseId: f.exerciseId,
    at: ms(f.at ?? f.workoutStartedAt), sort: f.sort ?? index, type: f.type ?? 'normal', side: f.side ?? null,
    weightKg: f.weightKg ?? null, addedKg: f.addedKg ?? null, assistKg: f.assistKg ?? null, reps: f.reps ?? null,
    holdS: f.holdS ?? null, durationS: null, distanceM: null, rir: f.rir ?? null,
    rirEstimated: f.rirEstimated ?? false, isMaxTest: false,
    ...(f.excludeFromTrends ? { excludeFromTrends: true } : {}),
  };
}

export function toEvent(f: FixtureEvent): FatigueEvent {
  return { ...f, at: ms(f.at) };
}

export function buildInput(f: FixtureInput): EngineInput {
  return {
    now: ms(f.now), timezone: 'Australia/Sydney', trainingStatus: f.status ?? 'trained',
    muscles: f.muscles ?? [], exercises: new Map(f.exercises.map((e) => [e.id, toExercise(e)])),
    sets: f.sets.map(toSet), gtgSets: [], activities: [], bodyweightKg: f.bodyweightKg ?? null,
    hrRest: null, hrMax: null, sex: null, proteinGPerKg: 1.6, foodLogs: [], skillGoals: [], skillMeasurements: [],
    templateTargets: new Map(Object.entries(f.templateTargets ?? {})),
    plateInventory: f.plateInventory ?? { barKg: 20, plates: [{ kg: 25, count: 4 }, { kg: 10, count: 2 }, { kg: 1.25, count: 2 }] },
    exerciseSettings: new Map((f.exerciseSettings ?? []).map((e) => [e.exerciseId, e])),
  };
}
