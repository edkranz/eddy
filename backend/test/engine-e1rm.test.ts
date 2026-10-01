import { describe, expect, it } from 'vitest';
import fixture from '../src/engine/__fixtures__/e1rm.json';
import {
  bodyweightAt, e1rm, effectiveLoad, round1,
  type SetType, type TrackingType,
} from '../src/engine/e1rm';

interface E1rmCase {
  name: string;
  tracking_type: TrackingType;
  bw_factor: number | null;
  bodyweight_kg: number | null;
  set: { type: SetType; weight_kg?: number; added_kg?: number; assist_kg?: number; reps?: number; rir?: number };
  expected: { value: number; approximate: boolean } | null;
}

const cases = (fixture as unknown as { cases: E1rmCase[] }).cases;

describe('e1rm (shared fixture)', () => {
  it.each(cases)('$name', (c) => {
    const result = e1rm(
      {
        type: c.set.type, weightKg: c.set.weight_kg ?? null, addedKg: c.set.added_kg ?? null,
        assistKg: c.set.assist_kg ?? null, reps: c.set.reps ?? null, rir: c.set.rir ?? null,
      },
      { trackingType: c.tracking_type, bwFactor: c.bw_factor, bodyweightKg: c.bodyweight_kg },
    );
    if (c.expected === null) {
      expect(result).toBeNull();
    } else {
      expect(result).not.toBeNull();
      expect(round1(result!.value)).toBe(c.expected.value);
      expect(result!.approximate).toBe(c.expected.approximate);
    }
  });
});

describe('effectiveLoad', () => {
  it('computes BW x factor + added - assist', () => {
    const load = effectiveLoad(
      { type: 'normal', weightKg: null, addedKg: 10, assistKg: 5, reps: 5, rir: 2 },
      { trackingType: 'bodyweight_reps', bwFactor: 0.5, bodyweightKg: 80 },
    );
    expect(load).toEqual({ kg: 45, approximate: true });
  });
});

describe('bodyweightAt', () => {
  const points = [
    { at: Date.parse('2026-08-01T00:00:00.000Z'), kg: 80 },
    { at: Date.parse('2026-09-05T00:00:00.000Z'), kg: 82 },
  ];
  it('returns null with no measurements', () => {
    expect(bodyweightAt([], Date.now())).toBeNull();
  });
  it('uses the latest measurement at or before the time', () => {
    expect(bodyweightAt(points, Date.parse('2026-09-04T00:00:00.000Z'))).toBe(80);
    expect(bodyweightAt(points, Date.parse('2026-09-05T00:00:00.000Z'))).toBe(82);
  });
  it('uses the earliest measurement for times before any measurement', () => {
    expect(bodyweightAt(points, Date.parse('2026-01-01T00:00:00.000Z'))).toBe(80);
  });
});
