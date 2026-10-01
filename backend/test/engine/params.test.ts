import { describe, expect, it } from 'vitest';
import { effectiveRir, effectiveTauH, effortFactor, resolveMuscleParams } from '../../src/engine/params';
import type { MuscleParams } from '../../src/engine/types';

const chest: MuscleParams = { id: 'chest', tauH: 30, capacityC: 8, weeklyMin: 10, weeklyMax: 20 };
const quads: MuscleParams = { id: 'quads', tauH: 36, capacityC: 8, weeklyMin: 10, weeklyMax: 20 };
const none = { tauH: null, capacityC: null, weeklyMin: null, weeklyMax: null };

describe('effortFactor / effectiveRir', () => {
  it.each([
    [0, 1.0], [1, 0.9], [2, 0.8], [3, 0.65], [4, 0.5], [5, 0.15], [7, 0.15], [-1, 1.0], [null, 0.8], [2.4, 0.8],
  ])('E(%s) = %s', (rir, e) => {
    expect(effortFactor(rir as number | null)).toBe(e);
  });
  it('missing RIR is 2; NaN is treated as missing', () => {
    expect(effectiveRir(null)).toBe(2);
    expect(effectiveRir(Number.NaN)).toBe(2);
  });
  it('a failure set without RIR is RIR 0 (as in M2 e1rm.effectiveRir), a logged RIR still wins', () => {
    expect(effectiveRir(null, 'failure')).toBe(0);
    expect(effortFactor(null, 'failure')).toBe(1.0);
    expect(effectiveRir(1, 'failure')).toBe(1);
    expect(effectiveRir(null, 'normal')).toBe(2);
  });
});

describe('effectiveTauH', () => {
  it('trained x0.85, untrained x1.3', () => {
    expect(effectiveTauH(30, 'trained')).toBeCloseTo(25.5, 10);
    expect(effectiveTauH(30, 'untrained')).toBeCloseTo(39, 10);
  });
});

describe('resolveMuscleParams', () => {
  it('returns reference values when there are no overrides', () => {
    expect(resolveMuscleParams([chest, quads], [])).toEqual([chest, quads]);
  });
  it('applies each non-null override field', () => {
    const out = resolveMuscleParams([chest, quads], [
      { muscleId: 'chest', tauH: 40, capacityC: null, weeklyMin: 12, weeklyMax: 18 },
    ]);
    expect(out).toEqual([{ id: 'chest', tauH: 40, capacityC: 8, weeklyMin: 12, weeklyMax: 18 }, quads]);
  });
  it('ignores out-of-range or non-finite values field by field', () => {
    const out = resolveMuscleParams([chest], [
      { muscleId: 'chest', tauH: 0, capacityC: Number.NaN, weeklyMin: -1, weeklyMax: 500 },
    ]);
    expect(out).toEqual([chest]);
  });
  it('falls back to both reference targets when max < min', () => {
    const out = resolveMuscleParams([chest], [{ muscleId: 'chest', ...none, weeklyMin: 15, weeklyMax: 12 }]);
    expect(out[0]).toMatchObject({ weeklyMin: 10, weeklyMax: 20 });
  });
  it('last override for a muscle wins', () => {
    const out = resolveMuscleParams([chest], [
      { muscleId: 'chest', ...none, tauH: 40 },
      { muscleId: 'chest', ...none, tauH: 24 },
    ]);
    expect(out[0]!.tauH).toBe(24);
  });
  it('ignores overrides for unknown muscles', () => {
    expect(resolveMuscleParams([chest], [{ muscleId: 'wings', ...none, tauH: 40 }])).toEqual([chest]);
  });
});
