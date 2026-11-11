import { describe, expect, it } from 'vitest';
import { allEvents } from '../src/engine';
import { DEFAULT_PLANNED_RIR, planToEngineSets } from '../src/engine/plan-sets';
import type { EngineInput, FatigueEvent, MuscleParams } from '../src/engine/types';
import {
  avoidedExerciseRule, equipmentMissingRule, loadUnavailableRule, overWeeklyMaxRule, PLAN_RULES, projectEvents, trainedMuscles, underRecoveredRule,
  validatePlan, type PlanExercise, type PlanRuleContext,
} from '../src/engine/validate-plan';
import type { ExerciseSettings } from '../src/shared/exercise-settings';
import { T0, makeInput } from './engine-gtg-fixtures';
import { gtgFatigueRule } from '../src/engine/gtg-rule';
import { limitationRule } from '../src/engine/limitation-rule';
import { interferenceRule } from '../src/engine/interference';
import { skillStepJumpRule, straightArmSpacingRule } from '../src/engine/skill-rules';
import type { TemplateDoc } from '../src/shared/template-doc';

const AT = Date.parse('2026-10-01T07:00:00.000Z');
const HOUR = 3_600_000;
const chest: MuscleParams = { id: 'chest', tauH: 30, capacityC: 8, weeklyMin: 10, weeklyMax: 20 };

const exercises = new Map<string, PlanExercise>([
  ['bench', { id: 'bench', name: 'Bench Press', equipment: ['barbell'], muscles: [{ muscle_id: 'chest', role: 'primary' }, { muscle_id: 'triceps', role: 'secondary' }], straightArm: false }],
  ['pushup', { id: 'pushup', name: 'Push-up', equipment: [], muscles: [{ muscle_id: 'chest', role: 'primary' }], straightArm: false }],
  ['curl', { id: 'curl', name: 'Curl', equipment: ['dumbbell'], muscles: [{ muscle_id: 'biceps', role: 'primary' }], straightArm: false }],
]);

const doc: TemplateDoc = {
  v: 1,
  blocks: [
    { kind: 'warmup', items: [{ exercise_id: 'curl', sets: [{ type: 'warmup', reps_max: 10 }] }] },
    { kind: 'main', items: [
      { exercise_id: 'bench', sets: [{ type: 'normal', reps_min: 6, reps_max: 10, rir_target: 1 }, { type: 'failure', reps_max: 8 }] },
      { exercise_id: 'pushup', sets: [{ type: 'normal', reps_min: 10 }] },
    ] },
  ],
};

function ctx(over: Partial<PlanRuleContext>): PlanRuleContext {
  return {
    engine: { trainingStatus: 'trained', muscles: [chest], sets: [] } as unknown as EngineInput,
    exercises, profile: null, plan: { id: 'p', doc, at: AT }, earlierPlans: [], timezone: 'UTC',
    eventsBefore: [], eventsWithPlan: [], trainedMuscles: new Set(['chest']), muscleParams: new Map([['chest', chest]]),
    ...over,
  };
}
const ev = (hoursBefore: number, poolA: number, hardSets: number): FatigueEvent => ({ at: AT - hoursBefore * HOUR, muscleId: 'chest', poolA, poolB: 0, hardSets });

describe('planToEngineSets', () => {
  it('makes one synthetic set per template set at the plan time', () => {
    const sets = planToEngineSets(doc, AT, 'plan-1');
    expect(sets).toHaveLength(4);
    expect(sets.every((s) => s.at === AT)).toBe(true);
    expect(sets[1]).toMatchObject({ id: 'plan-1:1', workoutId: 'plan-1', workoutStartedAt: AT, sort: 1, exerciseId: 'bench', type: 'normal', reps: 10, rir: 1, rirEstimated: false });
    expect(sets[2]).toMatchObject({ type: 'failure', rir: 0 });
    expect(sets[3]).toMatchObject({ exerciseId: 'pushup', reps: 10, rir: DEFAULT_PLANNED_RIR, rirEstimated: true });
  });
});

describe('trainedMuscles', () => {
  it('uses primary muscles of items with at least one non-warm-up set', () => {
    expect([...trainedMuscles(doc, exercises)]).toEqual(['chest']);
  });

  it('skips stretch and mobility items: stretching a muscle does not need it recovered (M7)', () => {
    const withStretch = new Map(exercises).set('pec-stretch', {
      id: 'pec-stretch', name: 'Doorway Pec Stretch', category: 'stretch', equipment: [], straightArm: false,
      muscles: [{ muscle_id: 'chest', role: 'primary' }],
    }).set('hip-cars', {
      id: 'hip-cars', name: 'Hip CARs', category: 'mobility', equipment: [], straightArm: false,
      muscles: [{ muscle_id: 'hip_flexors', role: 'primary' }],
    });
    const stretchDoc: TemplateDoc = { v: 1, guided: true, blocks: [{ kind: 'main', items: [
      { exercise_id: 'pec-stretch', sets: [{ type: 'normal', hold_s: 45 }] },
      { exercise_id: 'hip-cars', sets: [{ type: 'normal', reps_min: 5, duration_s: 30 }] },
    ] }] };
    expect([...trainedMuscles(stretchDoc, withStretch)]).toEqual([]);
  });
});

describe('underRecoveredRule', () => {
  it('warns when a trained muscle is projected below 85%', () => {
    const w = underRecoveredRule(ctx({ eventsBefore: [ev(1, 7, 6)] }));
    expect(w).toHaveLength(1);
    expect(w[0]!).toMatchObject({ code: 'under_recovered', muscle_id: 'chest' });
    expect(w[0]!.message).toMatch(/chest projected \d+% recovered at Thu, 1 Oct, 07:00 \(below 85%\)/);
  });
  it('stays quiet when the muscle has recovered', () => {
    expect(underRecoveredRule(ctx({ eventsBefore: [ev(240, 7, 6)] }))).toEqual([]);
  });
});

describe('overWeeklyMaxRule', () => {
  it('warns when history plus the plan exceed the weekly max', () => {
    const history = [ev(24, 1, 9), ev(48, 1, 9)];
    const planned: FatigueEvent = { at: AT, muscleId: 'chest', poolA: 1, poolB: 0, hardSets: 4 };
    const w = overWeeklyMaxRule(ctx({ eventsBefore: history, eventsWithPlan: [...history, planned] }));
    expect(w).toEqual([{ code: 'over_weekly_max', muscle_id: 'chest', message: 'chest would reach 22 hard sets in the 7 days to this session (weekly max 20; 18 before this plan)' }]);
  });
  it('ignores sets older than 7 days', () => {
    const history = [ev(24 * 8, 1, 30)];
    const planned: FatigueEvent = { at: AT, muscleId: 'chest', poolA: 1, poolB: 0, hardSets: 4 };
    expect(overWeeklyMaxRule(ctx({ eventsBefore: history, eventsWithPlan: [...history, planned] }))).toEqual([]);
  });
});

describe('equipmentMissingRule', () => {
  it('flags exercises whose equipment is not in the profile, ignoring body-weight work', () => {
    const w = equipmentMissingRule(ctx({ profile: { id: 'home', name: 'Home', equipment: ['dumbbell'] } }));
    expect(w).toEqual([{ code: 'equipment_missing', exercise_id: 'bench', message: 'Home has no barbell. Add it to the profile if the gym has one, or pick another exercise.' }]);
  });
  it('does nothing without a profile', () => {
    expect(equipmentMissingRule(ctx({ profile: null }))).toEqual([]);
  });
});

describe('extension points', () => {
  it('start with the M4 rules, then the M5 skill rules, then M6 interference, then M8 GTG fatigue, then avoided exercises, then limitations', () => {
    expect(PLAN_RULES).toEqual([underRecoveredRule, overWeeklyMaxRule, equipmentMissingRule, straightArmSpacingRule, skillStepJumpRule, interferenceRule, gtgFatigueRule, avoidedExerciseRule, limitationRule, loadUnavailableRule]);
  });
  it('projects through M3 allEvents with the plan sets added at the plan time', () => {
    const engine = {
      now: AT - HOUR, timezone: 'UTC', trainingStatus: 'trained', muscles: [chest], sets: [], gtgSets: [], activities: [],
      exercises: new Map([['bench', { id: 'bench', name: 'Bench', category: 'strength', mechanic: 'compound', equipment: ['barbell'],
        trackingType: 'weight_reps', bwFactor: null, eccentricHeavy: false, straightArm: false, muscles: [{ muscleId: 'chest', role: 'primary' }] }]]),
    } as unknown as EngineInput;
    const plan = { id: 'p', doc, at: AT };
    const projected = projectEvents(engine, [plan], AT);
    expect(projected).toEqual(allEvents({ ...engine, now: AT, sets: planToEngineSets(doc, AT, 'p') }));
    expect(projected.filter((e) => e.muscleId === 'chest' && e.at === AT)).toHaveLength(2);
  });
});

describe('per-exercise suppression and avoided exercises (#38 - Per-exercise rules, #39 - Exercise preferences)', () => {
  const lib = new Map<string, PlanExercise>([
    ['pullups', { id: 'pullups', name: 'Pull-up', equipment: ['pull_up_bar'], muscles: [{ muscle_id: 'lats', role: 'primary' }], straightArm: false }],
    ['bench', { id: 'bench', name: 'Bench Press', equipment: ['barbell'], muscles: [{ muscle_id: 'chest', role: 'primary' }], straightArm: false }],
  ]);
  const twoItemDoc: TemplateDoc = {
    v: 1,
    blocks: [
      { kind: 'warmup', items: [{ exercise_id: 'pullups', sets: [{ type: 'warmup' }] }] },
      { kind: 'main', items: [
        { exercise_id: 'pullups', sets: [{ type: 'normal', reps_min: 5 }] },
        { exercise_id: 'bench', sets: [{ type: 'normal', reps_min: 5 }] },
      ] },
    ],
  };
  const setting = (exerciseId: string, over: Partial<ExerciseSettings>): ExerciseSettings => ({
    exerciseId, repsMin: null, repsMax: null, loadIncrementKg: null, ignoreNextTarget: false, suppressWarnings: [],
    preference: null, maxTestIntervalDays: null, reason: null, ...over,
  });
  const SESSION_AT = Date.parse('2026-10-02T21:00:00.000Z');
  const heavyLats = Array.from({ length: 10 }, (_, i) => ({
    id: `s${i}`, workoutId: 'w', workoutStartedAt: T0 - 3_600_000, exerciseId: 'pullups', at: T0 - 3_600_000,
    sort: i, type: 'failure' as const, side: null, weightKg: null, addedKg: null, assistKg: null, reps: 8, holdS: null,
    durationS: null, distanceM: null, rir: 0, rirEstimated: false, isMaxTest: false,
  }));
  const run = (settings: ExerciseSettings[], sets: typeof heavyLats = []) => validatePlan({
    engine: makeInput({ sets }),
    exercises: lib,
    profile: { id: 'home', name: 'Home', equipment: ['dumbbell'] },
    plan: { id: 'candidate', doc: twoItemDoc, at: SESSION_AT },
    earlierPlans: [],
    timezone: 'Australia/Sydney',
    exerciseSettings: new Map(settings.map((e) => [e.exerciseId, e])),
  });

  it('suppresses equipment_missing for that exercise only', () => {
    const none = run([]).filter((w) => w.code === 'equipment_missing').map((w) => w.exercise_id);
    expect(none).toEqual(['pullups', 'bench']);
    const some = run([setting('pullups', { suppressWarnings: ['equipment_missing'], reason: 'Doorway bar at home' })])
      .filter((w) => w.code === 'equipment_missing').map((w) => w.exercise_id);
    expect(some).toEqual(['bench']);
  });

  it('never suppresses under_recovered even if stored', () => {
    const stored = setting('pullups', {
      suppressWarnings: ['under_recovered', 'equipment_missing'] as unknown as ExerciseSettings['suppressWarnings'], reason: 'x',
    });
    const codes = run([stored], heavyLats).map((w) => w.code);
    expect(codes).toContain('under_recovered');
    expect(run([stored], heavyLats).filter((w) => w.code === 'equipment_missing').map((w) => w.exercise_id)).toEqual(['bench']);
  });

  it('warns avoided_exercise for each avoided item', () => {
    const w = run([setting('pullups', { preference: 'avoid' }), setting('bench', { preference: 'avoid' })])
      .filter((x) => x.code === 'avoided_exercise');
    expect(w.map((x) => x.exercise_id)).toEqual(['pullups', 'bench']); // pullups is in two blocks and warns once
    expect(w[0]!.message).toContain('Pull-up');
    expect(run([setting('pullups', { preference: 'prefer' })]).some((x) => x.code === 'avoided_exercise')).toBe(false);
    expect(run([]).some((x) => x.code === 'avoided_exercise')).toBe(false);
  });

  it('avoidedExerciseRule reads the context settings and ignores plans without them', () => {
    expect(avoidedExerciseRule(ctx({ plan: { id: 'p', doc: twoItemDoc, at: AT }, exercises: lib }))).toEqual([]);
  });
});
