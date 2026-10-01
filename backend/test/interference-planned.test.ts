import { describe, expect, it } from 'vitest';
import { interferenceRule, interferenceWarnings, SOFT_WARNING_PREFIX } from '../src/engine/interference';
import { PLAN_RULES, type PlanRuleContext } from '../src/engine/validate-plan';
import type { TemplateDoc } from '../src/shared/template-doc';
import { engineInput, exercise, HOUR, MIN, NOW } from './engine-input';

const exercises = new Map([
  ['squat', exercise('squat', 'strength', [['quads', 'primary'], ['glutes', 'primary']])],
  ['running-outdoor', exercise('running-outdoor', 'cardio', [['quads', 'primary'], ['calves', 'primary']])],
]);
const heavy: TemplateDoc = {
  v: 1,
  blocks: [{ kind: 'main', items: [{ exercise_id: 'squat', sets: Array.from({ length: 6 }, () => ({ type: 'normal' as const, reps_min: 5, rir_target: 2 })) }] }],
};
const runDoc = (minutes: number): TemplateDoc => ({
  v: 1,
  blocks: [{ kind: 'main', items: [{ exercise_id: 'running-outdoor', sets: [{ type: 'normal', duration_s: minutes * 60 }] }] }],
});
const AT = NOW + 24 * HOUR;
const input = engineInput({ exercises });

describe('interference with other planned sessions', () => {
  it('warns when another plan has a 70 min run 4h after this heavy leg session', () => {
    const w = interferenceWarnings({ input, doc: heavy, at: AT, otherPlanned: [{ id: 'plan-run', at: AT + 4 * HOUR, doc: runDoc(70) }] });
    expect(w).toHaveLength(1);
    expect(w[0]!.message).toContain('plan plan-run');
    expect(w[0]!.message.startsWith(SOFT_WARNING_PREFIX)).toBe(false);
  });

  it('ignores a planned 40 min easy run (SE 2.0)', () => {
    expect(interferenceWarnings({ input, doc: heavy, at: AT, otherPlanned: [{ id: 'p', at: AT + 2 * HOUR, doc: runDoc(40) }] })).toEqual([]);
  });

  it('soft-warns when this plan is a 100 min run and a heavy leg plan starts 10h after it ends', () => {
    const w = interferenceWarnings({
      input, doc: runDoc(100), at: AT, otherPlanned: [{ id: 'plan-legs', at: AT + 100 * MIN + 10 * HOUR, doc: heavy }],
    });
    expect(w).toHaveLength(1);
    expect(w[0]!.message.startsWith(SOFT_WARNING_PREFIX)).toBe(true);
    expect(w[0]!.message).toContain('plan-legs');
  });
});

describe('interferenceRule', () => {
  it('adapts a PlanRuleContext without otherPlanned', () => {
    const ctx = { engine: input, plan: { id: 'c', doc: runDoc(100), at: AT }, earlierPlans: [] } as unknown as PlanRuleContext;
    expect(interferenceRule(ctx)).toEqual([]);
  });

  it('reads the candidate from ctx.plan and neighbours from ctx.otherPlanned', () => {
    const ctx = {
      engine: input, plan: { id: 'c', doc: heavy, at: AT }, earlierPlans: [],
      otherPlanned: [{ id: 'plan-run', at: AT + 4 * HOUR, doc: runDoc(70) }],
    } as unknown as PlanRuleContext;
    const w = interferenceRule(ctx);
    expect(w).toHaveLength(1);
    expect(w[0]!.message).toContain('plan-run');
  });

  it('is registered in PLAN_RULES', () => {
    expect(PLAN_RULES).toContain(interferenceRule);
  });
});
