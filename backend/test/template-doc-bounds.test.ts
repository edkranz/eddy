import { describe, expect, it } from 'vitest';
import { TemplateSet } from '../src/shared/template-doc';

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
