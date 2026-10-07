import { describe, expect, it } from 'vitest';
import { isValidPlanDoc, paceSeconds, RestDoc, RunDoc, RunInput } from '../src/shared/plan-docs';

const ok = (doc: unknown) => RunDoc.safeParse(doc).success;
const messages = (doc: unknown) => {
  const r = RunDoc.safeParse(doc);
  return r.success ? [] : r.error.issues.map((i) => i.message);
};

describe('RunDoc (spec 3.2)', () => {
  it('accepts the documented example', () => {
    expect(ok({
      v: 1, type: 'easy', distance_km: 8, duration_min: 45, pace: { from: '5:15', to: '5:30' },
      description: '6 × 800 m @ 5k pace, 2 min jog', notes: 'Flat route',
    })).toBe(true);
  });

  it('needs a target: distance_km, duration_min or description', () => {
    expect(messages({ v: 1, type: 'easy' })).toEqual([expect.stringMatching(/needs a target/)]);
    expect(messages({ v: 1, type: 'easy', hr_zone: 2, notes: 'easy' })).toEqual([expect.stringMatching(/needs a target/)]);
    expect(ok({ v: 1, type: 'easy', distance_km: 5 })).toBe(true);
    expect(ok({ v: 1, type: 'easy', duration_min: 30 })).toBe(true);
    expect(ok({ v: 1, type: 'intervals', description: '6 × 800 m' })).toBe(true);
  });

  it('checks every boundary', () => {
    const base = { v: 1, type: 'easy' } as const;
    expect(ok({ ...base, distance_km: 0.1 })).toBe(true);
    expect(ok({ ...base, distance_km: 100 })).toBe(true);
    expect(ok({ ...base, distance_km: 0.09 })).toBe(false);
    expect(ok({ ...base, distance_km: 100.1 })).toBe(false);
    expect(ok({ ...base, duration_min: 1 })).toBe(true);
    expect(ok({ ...base, duration_min: 600 })).toBe(true);
    expect(ok({ ...base, duration_min: 0.5 })).toBe(false);
    expect(ok({ ...base, duration_min: 601 })).toBe(false);
    expect(ok({ ...base, distance_km: 5, hr_zone: 1 })).toBe(true);
    expect(ok({ ...base, distance_km: 5, hr_zone: 5 })).toBe(true);
    expect(ok({ ...base, distance_km: 5, hr_zone: 0 })).toBe(false);
    expect(ok({ ...base, distance_km: 5, hr_zone: 6 })).toBe(false);
    expect(ok({ ...base, distance_km: 5, hr_zone: 2.5 })).toBe(false);
    expect(ok({ ...base, description: 'x'.repeat(500) })).toBe(true);
    expect(ok({ ...base, description: 'x'.repeat(501) })).toBe(false);
    expect(ok({ ...base, distance_km: 5, notes: 'x'.repeat(500) })).toBe(true);
    expect(ok({ ...base, distance_km: 5, notes: 'x'.repeat(501) })).toBe(false);
  });

  it('checks type, version and pace', () => {
    expect(ok({ v: 1, type: 'jog', distance_km: 5 })).toBe(false);
    expect(ok({ v: 2, type: 'easy', distance_km: 5 })).toBe(false);
    expect(ok({ type: 'easy', distance_km: 5 })).toBe(false);
    expect(ok({ v: 1, type: 'easy', distance_km: 5, pace: { from: '5:30', to: '5:30' } })).toBe(true);
    expect(ok({ v: 1, type: 'easy', distance_km: 5, pace: { from: '10:05', to: '10:30' } })).toBe(true);
    expect(messages({ v: 1, type: 'easy', distance_km: 5, pace: { from: '5:40', to: '5:30' } })).toEqual([expect.stringMatching(/pace.from/)]);
    expect(ok({ v: 1, type: 'easy', distance_km: 5, pace: { from: '5:60', to: '6:00' } })).toBe(false);
    expect(ok({ v: 1, type: 'easy', distance_km: 5, pace: { from: '5.15', to: '5:30' } })).toBe(false);
    expect(ok({ v: 1, type: 'easy', distance_km: 5, pace: { from: '5:15' } })).toBe(false);
  });

  it('makes pace and hr_zone mutually exclusive', () => {
    expect(messages({ v: 1, type: 'easy', distance_km: 5, pace: { from: '5:15', to: '5:30' }, hr_zone: 2 }))
      .toEqual([expect.stringMatching(/pace or hr_zone, not both/)]);
  });

  it('lets MCP callers leave v out', () => {
    expect(RunInput.safeParse({ type: 'easy', distance_km: 8 }).success).toBe(true);
    expect(RunInput.safeParse({ type: 'easy' }).success).toBe(false);
  });

  it('reads pace seconds', () => {
    expect(paceSeconds('5:15')).toBe(315);
    expect(paceSeconds('10:00')).toBe(600);
    expect(paceSeconds('5:7')).toBeNull();
  });
});

describe('RestDoc (spec 3.3)', () => {
  it('accepts a note up to 300 characters, or none', () => {
    expect(RestDoc.safeParse({ v: 1 }).success).toBe(true);
    expect(RestDoc.safeParse({ v: 1, note: 'Walk 30 min, mobility optional' }).success).toBe(true);
    expect(RestDoc.safeParse({ v: 1, note: 'x'.repeat(300) }).success).toBe(true);
    expect(RestDoc.safeParse({ v: 1, note: 'x'.repeat(301) }).success).toBe(false);
    expect(RestDoc.safeParse({ v: 2 }).success).toBe(false);
    expect(RestDoc.safeParse({}).success).toBe(false);
  });
});

describe('plan doc by kind', () => {
  const template = { v: 1, blocks: [{ kind: 'main', items: [] }] };
  it('validates the doc against the plan kind', () => {
    expect(isValidPlanDoc('strength', template)).toBe(true);
    expect(isValidPlanDoc('strength', { v: 1, type: 'easy', distance_km: 5 })).toBe(false);
    expect(isValidPlanDoc('run', { v: 1, type: 'easy', distance_km: 5 })).toBe(true);
    expect(isValidPlanDoc('run', template)).toBe(false);
    expect(isValidPlanDoc('rest', { v: 1, note: 'Walk' })).toBe(true);
    expect(isValidPlanDoc('rest', { v: 1, note: 5 })).toBe(false);
  });
});
