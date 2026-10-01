import type { Criterion } from '../../shared/skills';
import type {
  EngineInput,
  EngineSet,
  EngineSkill,
  EngineSkillGoal,
  EngineSkillMeasurement,
  EngineSkillStep,
  SkillSet,
} from '../types';

export const HOUR = 3_600_000;
export const DAY = 86_400_000;
/** 2026-09-30T21:00:00Z, which is 07:00 on 1 October in Australia/Sydney (AEST, UTC+10). */
export const T0 = Date.UTC(2026, 8, 30, 21, 0, 0);

export const HOLD15: Criterion = { type: 'hold', sets: 3, target: 15 };

export function skill(
  id: string,
  steps: Omit<EngineSkillStep, 'skillId'>[],
  o: { straightArm?: boolean; kind?: 'strength' | 'flexibility'; name?: string } = {},
): EngineSkill {
  return {
    id,
    name: o.name ?? id,
    kind: o.kind ?? 'strength',
    straightArm: o.straightArm ?? false,
    description: `${id} ladder`,
    steps: steps.map((s) => ({ ...s, skillId: id })),
  };
}

/** Steps `${id}-s1..n` on exercises `${id}-ex1..n`, each requiring the previous step. */
export function linearSkill(
  id: string,
  n: number,
  criterion: Criterion,
  o: { straightArm?: boolean; kind?: 'strength' | 'flexibility'; name?: string } = {},
): EngineSkill {
  return skill(
    id,
    Array.from({ length: n }, (_, i) => ({
      id: `${id}-s${i + 1}`,
      sort: i + 1,
      exerciseId: `${id}-ex${i + 1}`,
      name: `${id} step ${i + 1}`,
      criterion,
      requires: i === 0 ? [] : [`${id}-s${i}`],
    })),
    o,
  );
}

export function goal(
  sk: EngineSkill,
  currentStepId: string | null,
  o: { id?: string; active?: boolean; startedAt?: number; updatedAt?: number; history?: [string, number][] } = {},
): EngineSkillGoal {
  return {
    id: o.id ?? `goal-${sk.id}`,
    skill: sk,
    currentStepId,
    active: o.active ?? true,
    startedAt: o.startedAt ?? T0 - 60 * DAY,
    updatedAt: o.updatedAt ?? T0 - DAY,
    stepHistory: (o.history ?? []).map(([stepId, at]) => ({ stepId, at })),
  };
}

export function set(o: Partial<SkillSet> & Pick<SkillSet, 'exerciseId' | 'workoutId' | 'at'>): SkillSet {
  return {
    type: 'normal',
    side: null,
    reps: null,
    holdS: null,
    durationS: null,
    weightKg: null,
    addedKg: null,
    rir: null,
    ...o,
  };
}

/** One workout on `exerciseId` starting at `at`, one set per value (as reps or hold seconds). */
export function session(
  exerciseId: string,
  at: number,
  values: readonly number[],
  field: 'reps' | 'holdS' = 'holdS',
  extra: Partial<SkillSet> = {},
): SkillSet[] {
  const workoutId = `w-${exerciseId}-${at}`;
  return values.map((v, i) =>
    set({ exerciseId, workoutId, at: at + i * 60_000, ...(field === 'reps' ? { reps: v } : { holdS: v }), ...extra }),
  );
}

export function measurement(
  skillId: string,
  metric: string,
  value: number,
  at: number,
  o: { id?: string; stepId?: string | null; unit?: string } = {},
): EngineSkillMeasurement {
  return { id: o.id ?? `m-${skillId}-${metric}-${at}`, skillId, stepId: o.stepId ?? null, metric, value, unit: o.unit ?? 'cm', at };
}

export function engineInput(o: Partial<EngineInput> = {}): EngineInput {
  return {
    now: T0,
    timezone: 'Australia/Sydney',
    trainingStatus: 'trained',
    muscles: [],
    exercises: new Map(),
    sets: [],
    gtgSets: [],
    activities: [],
    bodyweightKg: 80,
    hrRest: null,
    hrMax: null,
    sex: null,
    proteinGPerKg: 1.6,
    foodLogs: [],
    skillGoals: [],
    skillMeasurements: [],
    templateTargets: new Map(),
    plateInventory: { barKg: 20, plates: [] },
    ...o,
  };
}

/** Skill tests only populate the SkillSet fields; the cast is confined to fixtures. */
export function asEngineSets(sets: SkillSet[]): EngineSet[] {
  return sets as unknown as EngineSet[];
}
