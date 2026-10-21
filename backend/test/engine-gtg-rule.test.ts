import { describe, expect, it } from 'vitest';
import { gtgFatigueRule } from '../src/engine/gtg-rule';
import { PLAN_RULES, validatePlan, type PlanExercise, type PlanRuleContext } from '../src/engine/validate-plan';
import type { EngineGtgProgram, FatigueEvent } from '../src/engine/types';
import type { TemplateDoc } from '../src/shared/template-doc';
import { T0, makeInput } from './engine-gtg-fixtures';

const program: EngineGtgProgram = {
  id: 'p1', exerciseId: 'pullups', repsPerSet: 5, windowStart: '09:00', windowEnd: '17:00',
  intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7], active: true,
};
const SESSION_AT = Date.parse('2026-10-02T21:00:00.000Z'); // Sat 07:00 local
const heavyLats: FatigueEvent = { at: T0, muscleId: 'lats', poolA: 2.5, poolB: 0, hardSets: 0 };
const doc = (exerciseId: string): TemplateDoc => ({
  v: 1,
  blocks: [
    { kind: 'warmup', items: [{ exercise_id: 'pullups', sets: [{ type: 'warmup' }] }] },
    { kind: 'main', items: [{ exercise_id: exerciseId, sets: [{ type: 'normal', reps_min: 5 }] }] },
  ],
});
const ctx = (exerciseId: string, eventsBefore: FatigueEvent[] = [heavyLats]) => ({
  engine: makeInput({ gtgPrograms: [program] }),
  plan: { id: 'candidate', doc: doc(exerciseId), at: SESSION_AT },
  earlierPlans: [],
  timezone: 'Australia/Sydney',
  eventsBefore,
  eventsWithPlan: eventsBefore,
}) as unknown as PlanRuleContext;

const planExercises = new Map<string, PlanExercise>([
  ['pullups', { id: 'pullups', name: 'Pull-up', equipment: [], muscles: [{ muscle_id: 'lats', role: 'primary' }], straightArm: false }],
  ['barbell-squat', { id: 'barbell-squat', name: 'Squat', equipment: [], muscles: [{ muscle_id: 'quads', role: 'primary' }], straightArm: false }],
]);

describe('gtgFatigueRule', () => {
  it('emits gtg_fatigue for a main-block muscle under 85% with GTG active', () => {
    expect(gtgFatigueRule(ctx('pullups'))).toEqual([
      expect.objectContaining({ code: 'gtg_fatigue', muscle_id: 'lats', exercise_id: 'pullups' }),
    ]);
  });

  it('carries projected_at and time_source and names the source when the caller says where the time came from', () => {
    const [w] = gtgFatigueRule({ ...ctx('pullups'), timeSource: 'weekly_schedule' });
    expect(w).toMatchObject({ code: 'gtg_fatigue', projected_at: '07:00', time_source: 'weekly_schedule' });
    expect(w!.message).toContain('recovered at the session at 07:00 (weekly schedule) (GTG pullups');
    // Without a source the message and fields are as before.
    expect(gtgFatigueRule(ctx('pullups'))[0]).not.toHaveProperty('time_source');
  });

  it('ignores warm-up-only exercises and unrelated main blocks', () => {
    expect(gtgFatigueRule(ctx('barbell-squat'))).toEqual([]);
  });

  it('is registered in PLAN_RULES', () => {
    expect(PLAN_RULES).toContain(gtgFatigueRule);
  });
});

describe('validatePlan with GTG (R6)', () => {
  const run = (sets: ReturnType<typeof makeInput>['sets']) => validatePlan({
    engine: makeInput({ gtgPrograms: [program], sets }),
    exercises: planExercises,
    profile: null,
    plan: { id: 'candidate', doc: doc('pullups'), at: SESSION_AT },
    earlierPlans: [],
    timezone: 'Australia/Sydney',
  });

  it('warns gtg_fatigue when only the GTG prompts push lats below 85%', () => {
    const heavy = Array.from({ length: 3 }, (_, i) => ({
      id: `s${i}`, workoutId: 'w', workoutStartedAt: T0 - 30 * 3_600_000, exerciseId: 'pullups', at: T0 - 30 * 3_600_000,
      sort: i, type: 'normal' as const, side: null, weightKg: null, addedKg: null, assistKg: null, reps: 8, holdS: null,
      durationS: null, distanceM: null, rir: 2, rirEstimated: false, isMaxTest: false,
    }));
    const codes = run(heavy).map((w) => w.code);
    expect(codes).not.toContain('under_recovered');
    expect(codes).toContain('gtg_fatigue');
  });

  it('skips gtg_fatigue for a muscle that already has under_recovered', () => {
    const heavy = Array.from({ length: 10 }, (_, i) => ({
      id: `s${i}`, workoutId: 'w', workoutStartedAt: T0 - 3_600_000, exerciseId: 'pullups', at: T0 - 3_600_000,
      sort: i, type: 'failure' as const, side: null, weightKg: null, addedKg: null, assistKg: null, reps: 8, holdS: null,
      durationS: null, distanceM: null, rir: 0, rirEstimated: false, isMaxTest: false,
    }));
    const warnings = run(heavy);
    expect(warnings.filter((w) => w.muscle_id === 'lats').map((w) => w.code)).toEqual(['under_recovered']);
  });
});
