import { describe, expect, it } from 'vitest';
import fixture from '../src/engine/__fixtures__/cardio-trimp.json';
import { banisterTrimp, defaultHrMax, heartRateReserve, resolveHrParams } from '../src/engine/cardio';

export interface TrimpCase {
  name: string;
  minutes: number;
  hr_avg: number;
  hr_rest: number;
  hr_max: number;
  sex: 'male' | 'female' | null;
  arithmetic: string;
  expected: { hrr: number; trimp: number; se: number };
}

const cases = fixture.cases as unknown as TrimpCase[];
const NOW = Date.parse('2026-09-30T08:00:00.000Z');

describe('Banister TRIMP fixtures', () => {
  for (const c of cases) {
    it(c.name, () => {
      const hrr = heartRateReserve(c.hr_avg, c.hr_rest, c.hr_max);
      expect(hrr).not.toBeNull();
      expect(hrr!).toBeCloseTo(c.expected.hrr, 5);
      expect(banisterTrimp(c.minutes, hrr!, c.sex)).toBeCloseTo(c.expected.trimp, 3);
    });
  }
});

describe('heartRateReserve', () => {
  it('is null when any input is missing', () => {
    expect(heartRateReserve(null, 55, 190)).toBeNull();
    expect(heartRateReserve(150, null, 190)).toBeNull();
    expect(heartRateReserve(150, 55, null)).toBeNull();
  });
  it('is null when max <= rest', () => {
    expect(heartRateReserve(150, 190, 190)).toBeNull();
  });
  it('is null when the average is at or below resting (watch glitch)', () => {
    expect(heartRateReserve(55, 55, 190)).toBeNull();
    expect(heartRateReserve(40, 55, 190)).toBeNull();
  });
});

describe('HR parameter defaults', () => {
  it('uses 208 - 0.7 x age from the birth year', () => {
    // 2026 - 1990 = 36; 208 - 0.7*36 = 182.8
    expect(defaultHrMax(1990, NOW)).toBeCloseTo(182.8, 6);
  });
  it('returns null without a plausible birth year', () => {
    expect(defaultHrMax(null, NOW)).toBeNull();
    expect(defaultHrMax(2024, NOW)).toBeNull();
    expect(defaultHrMax(1900, NOW)).toBeNull();
  });
  it('prefers stored hr_max and hr_rest, and normalises sex', () => {
    expect(resolveHrParams({ hr_rest: 52, hr_max: 188, birth_year: 1990, sex: 'female' }, NOW)).toEqual({ hrRest: 52, hrMax: 188, sex: 'female' });
    expect(resolveHrParams({ hr_rest: null, hr_max: null, birth_year: 1990, sex: 'other' }, NOW)).toEqual({ hrRest: null, hrMax: 182.8, sex: null });
    expect(resolveHrParams(null, NOW)).toEqual({ hrRest: null, hrMax: null, sex: null });
  });
});
