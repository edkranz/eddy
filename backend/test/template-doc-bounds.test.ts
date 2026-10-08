import { describe, expect, it } from 'vitest';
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
