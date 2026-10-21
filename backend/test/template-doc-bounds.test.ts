import { describe, expect, it } from 'vitest';
import { planToEngineSets } from '../src/engine/plan-sets';
import { TemplateDoc, TemplateSet } from '../src/shared/template-doc';

// The app turns these into Ints; an unbounded value in a Claude-written plan crashed it on Today.
describe('TemplateSet bounds', () => {
  it('rejects absurd or negative times and distances', () => {
    for (const bad of [{ hold_s: 1e20 }, { duration_s: 86_401 }, { distance_m: 1e7 }, { hold_s: -1 }]) {
      expect(TemplateSet.safeParse({ type: 'normal', ...bad }).success).toBe(false);
    }
  });
  it('accepts the limits logged sets use', () => {
    expect(TemplateSet.safeParse({ type: 'normal', hold_s: 36_000, duration_s: 86_400, distance_m: 1_000_000 }).success).toBe(true);
  });
});

// hold_s_max (the loaded-hold cap) is bounded exactly like hold_s; max_test marks a set the athlete tests to a max.
describe('TemplateSet hold_s_max and max_test', () => {
  it('bounds hold_s_max like hold_s', () => {
    for (const bad of [1e20, -1, 36_001]) expect(TemplateSet.safeParse({ type: 'normal', hold_s_max: bad }).success).toBe(false);
    expect(TemplateSet.parse({ type: 'normal', hold_s: 30, hold_s_max: 36_000 }).hold_s_max).toBe(36_000);
  });
  it('keeps max_test as an optional boolean', () => {
    expect(TemplateSet.parse({ type: 'normal', max_test: true }).max_test).toBe(true);
    expect(TemplateSet.parse({ type: 'normal' })).not.toHaveProperty('max_test');
    expect(TemplateSet.safeParse({ type: 'normal', max_test: 'yes' }).success).toBe(false);
  });
});

// A routine-level default rest: items without their own rest_s use it, before the user's default_rest_s.
describe('TemplateDoc default rest', () => {
  const blocks = [{ kind: 'main' as const, items: [{ exercise_id: 'plank', sets: [{ type: 'normal' as const, hold_s: 30 }] }] }];
  it('keeps a root rest_s', () => {
    expect(TemplateDoc.parse({ v: 1, rest_s: 45, blocks }).rest_s).toBe(45);
  });
  it('bounds it like default_rest_s (0-900 whole seconds)', () => {
    for (const bad of [-1, 901, 12.5]) expect(TemplateDoc.safeParse({ v: 1, rest_s: bad, blocks }).success).toBe(false);
    expect(TemplateDoc.safeParse({ v: 1, rest_s: 0, blocks }).success).toBe(true);
  });
  it('still accepts the deprecated guided flag', () => {
    expect(TemplateDoc.parse({ v: 1, guided: true, blocks }).guided).toBe(true);
  });
});

// The coach's per-set aim inside the range (next_target.reps): the app prefills it, and a plan's projection uses it.
describe('TemplateSet reps_target', () => {
  it('keeps a whole positive count', () => {
    expect(TemplateSet.parse({ type: 'normal', reps_min: 8, reps_max: 10, reps_target: 9 }).reps_target).toBe(9);
    for (const bad of [0, 8.5, 1001]) expect(TemplateSet.safeParse({ type: 'normal', reps_target: bad }).success).toBe(false);
  });
  it('is the reps a planned set projects at, before the top of the range', () => {
    const doc = TemplateDoc.parse({
      v: 1,
      blocks: [{ kind: 'main', items: [{ exercise_id: 'bench', sets: [
        { type: 'normal', reps_min: 8, reps_max: 10, reps_target: 9 },
        { type: 'normal', reps_min: 8, reps_max: 10 },
      ] }] }],
    });
    expect(planToEngineSets(doc, 0, 'p').map((s) => s.reps)).toEqual([9, 10]);
  });
});
