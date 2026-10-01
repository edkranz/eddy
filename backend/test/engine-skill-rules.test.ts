import { describe, expect, it } from 'vitest';
import { DAY, HOLD15, HOUR, T0, asEngineSets, engineInput, goal, linearSkill, session, skill } from '../src/engine/__fixtures__/skills';
import { docExerciseIds, skillStepJump, skillStepJumpRule, straightArmSpacing, straightArmSpacingRule } from '../src/engine/skill-rules';
import type { SkillSet } from '../src/engine/types';
import { PLAN_RULES, type PlanRuleContext } from '../src/engine/validate-plan';
import type { TemplateDoc } from '../src/shared/template-doc';

const doc = (...ids: string[]): TemplateDoc => ({
  v: 1,
  blocks: [{ kind: 'main', items: ids.map((exercise_id) => ({ exercise_id, sets: [{ type: 'normal', hold_s: 10 }] })) }],
});
const EXERCISES = new Map([
  ['tuck-front-lever', { straightArm: true }],
  ['pushups', { straightArm: false }],
]);
const spacing = (o: { doc?: TemplateDoc; sets?: SkillSet[]; otherPlanned?: { plannedAt: number; doc: TemplateDoc }[] } = {}) =>
  straightArmSpacing({ plannedAt: T0, doc: o.doc ?? doc('tuck-front-lever'), exercises: EXERCISES, sets: o.sets ?? [], otherPlanned: o.otherPlanned ?? [] });

describe('docExerciseIds', () => {
  it('lists unique exercise ids in order', () => {
    expect(docExerciseIds(doc('a', 'b', 'a'))).toEqual(['a', 'b']);
  });
});

describe('straight_arm_spacing', () => {
  it('warns when the last straight-arm session was under 48 h before', () => {
    expect(spacing({ sets: session('tuck-front-lever', T0 - 30 * HOUR, [10, 10, 10]) })).toEqual([
      {
        code: 'straight_arm_spacing',
        exercise_id: 'tuck-front-lever',
        message: expect.stringContaining('planned 30h after another straight-arm session'),
      },
    ]);
  });

  it('is quiet at 50 h', () => {
    expect(spacing({ sets: session('tuck-front-lever', T0 - 50 * HOUR, [10]) })).toEqual([]);
  });

  it('is quiet when the plan has no straight-arm exercise', () => {
    expect(spacing({ doc: doc('pushups'), sets: session('tuck-front-lever', T0 - 5 * HOUR, [10]) })).toEqual([]);
  });

  it('ignores warm-up-only straight-arm work', () => {
    expect(spacing({ sets: session('tuck-front-lever', T0 - 5 * HOUR, [10], 'holdS', { type: 'warmup' }) })).toEqual([]);
  });

  it('checks other planned sessions in both directions but not same-slot variants', () => {
    const later = spacing({ otherPlanned: [{ plannedAt: T0 + 24 * HOUR, doc: doc('tuck-front-lever') }] });
    expect(later[0]?.message).toContain('planned 24h before another straight-arm session');
    expect(spacing({ otherPlanned: [{ plannedAt: T0, doc: doc('tuck-front-lever') }] })).toEqual([]);
    expect(spacing({ otherPlanned: [{ plannedAt: T0 + 24 * HOUR, doc: doc('pushups') }] })).toEqual([]);
  });
});

describe('skill_step_jump', () => {
  const lever = linearSkill('lever', 5, HOLD15, { name: 'Lever', straightArm: true });
  const atS2 = (history: [string, number][] = [['lever-s2', T0 - 30 * DAY]]) => goal(lever, 'lever-s2', { history });
  const recentAdvance: [string, number][] = [['lever-s1', T0 - 20 * DAY], ['lever-s2', T0 - 5 * DAY]];

  it('warns when the plan uses a step two or more beyond the current one', () => {
    expect(skillStepJump({ plannedAt: T0, doc: doc('lever-ex4'), goals: [atS2()] })).toEqual([
      { code: 'skill_step_jump', exercise_id: 'lever-ex4', message: expect.stringContaining('2 steps beyond the current step') },
    ]);
  });

  it('warns on a second advance within 14 days', () => {
    const w = skillStepJump({ plannedAt: T0, doc: doc('lever-ex3'), goals: [atS2(recentAdvance)] });
    expect(w).toHaveLength(1);
    expect(w[0]!.message).toContain('second step advance within 14 days');
    expect(w[0]!.message).toContain('straight-arm tendons adapt slowly');
  });

  it('allows a single advance and practising the current step', () => {
    expect(skillStepJump({ plannedAt: T0, doc: doc('lever-ex3'), goals: [atS2()] })).toEqual([]);
    expect(skillStepJump({ plannedAt: T0, doc: doc('lever-ex2'), goals: [atS2(recentAdvance)] })).toEqual([]);
  });

  it('uses the nearest step when steps share an exercise', () => {
    const hs = skill('hs', [
      { id: 'hs-10', sort: 1, exerciseId: 'freestanding-handstand', name: '10 s', criterion: HOLD15, requires: [] },
      { id: 'hs-30', sort: 2, exerciseId: 'freestanding-handstand', name: '30 s', criterion: HOLD15, requires: ['hs-10'] },
      { id: 'hs-60', sort: 3, exerciseId: 'freestanding-handstand', name: '60 s', criterion: HOLD15, requires: ['hs-30'] },
    ]);
    expect(skillStepJump({ plannedAt: T0, doc: doc('freestanding-handstand'), goals: [goal(hs, 'hs-10')] })).toEqual([]);
  });

  it('ignores paused goals and earlier steps', () => {
    expect(skillStepJump({ plannedAt: T0, doc: doc('lever-ex5'), goals: [goal(lever, 'lever-s2', { active: false })] })).toEqual([]);
    expect(skillStepJump({ plannedAt: T0, doc: doc('lever-ex1'), goals: [atS2()] })).toEqual([]);
  });
});

describe('registration', () => {
  it('adds both rules to PLAN_RULES', () => {
    expect(PLAN_RULES).toContain(straightArmSpacingRule);
    expect(PLAN_RULES).toContain(skillStepJumpRule);
  });

  // M4's PlanRuleContext: engine input, catalog exercises (with straightArm), the candidate plan and the planned
  // sessions before (earlierPlans) and after (laterPlans) it.
  const ctx = (o: Partial<PlanRuleContext> = {}): PlanRuleContext =>
    ({
      engine: engineInput({ sets: asEngineSets(session('tuck-front-lever', T0 - 30 * HOUR, [10])) }),
      exercises: EXERCISES,
      profile: null,
      plan: { id: 'candidate', doc: doc('tuck-front-lever'), at: T0 },
      earlierPlans: [],
      laterPlans: [],
      timezone: 'Australia/Sydney',
      ...o,
    }) as unknown as PlanRuleContext;

  it('reads what it needs from the plan-rule context', () => {
    expect(straightArmSpacingRule(ctx()).map((w) => w.code)).toEqual(['straight_arm_spacing']);
    expect(skillStepJumpRule(ctx())).toEqual([]);
  });

  it('checks planned sessions after the candidate too', () => {
    const later = ctx({
      engine: engineInput(),
      laterPlans: [{ id: 'later', doc: doc('tuck-front-lever'), at: T0 + 24 * HOUR }],
    });
    expect(straightArmSpacingRule(later)[0]?.message).toContain('planned 24h before another straight-arm session');
  });

  it('feeds the goals of the engine input to the step-jump rule', () => {
    const lever = linearSkill('lever', 5, HOLD15, { name: 'Lever' });
    const jump = ctx({ engine: engineInput({ skillGoals: [goal(lever, 'lever-s1')] }), plan: { id: 'c', doc: doc('lever-ex4'), at: T0 } });
    expect(skillStepJumpRule(jump).map((w) => w.code)).toEqual(['skill_step_jump']);
  });
});
