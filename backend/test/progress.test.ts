import { describe, expect, it } from 'vitest';
import fixture from '../src/engine/__fixtures__/progress.json';
import type { SetType, TrackingType } from '../src/engine/e1rm';
import { computeProgress, type ProgressSet } from '../src/exercises/progress';

interface FixtureSet {
  set_id: string; workout_id: string; started_at: string; type: SetType;
  weight_kg?: number; added_kg?: number; assist_kg?: number; reps?: number; hold_s?: number; rir?: number;
}
interface FixtureCase {
  name: string; tracking_type: TrackingType; bw_factor: number | null; timezone: string;
  bodyweights: { at: string; kg: number }[];
  sets: FixtureSet[];
  expected: {
    e1rm: { at: string; value: number; approximate: boolean }[];
    best_sets: { workout_id: string; set_id: string; e1rm: number | null }[];
    prs: { kind: string; value: number; set_id: string; weight_kg: number | null; reps: number | null }[];
    volume: { week: string; kg: number }[];
  };
}

const cases = (fixture as unknown as { cases: FixtureCase[] }).cases;

function toSet(s: FixtureSet): ProgressSet {
  return {
    setId: s.set_id, workoutId: s.workout_id, startedAt: s.started_at, type: s.type,
    weightKg: s.weight_kg ?? null, addedKg: s.added_kg ?? null, assistKg: s.assist_kg ?? null,
    reps: s.reps ?? null, holdS: s.hold_s ?? null, rir: s.rir ?? null,
  };
}

describe('computeProgress (shared fixture)', () => {
  it.each(cases)('$name', (c) => {
    const result = computeProgress({
      trackingType: c.tracking_type,
      bwFactor: c.bw_factor,
      timezone: c.timezone,
      bodyweights: c.bodyweights.map((b) => ({ at: Date.parse(b.at), kg: b.kg })),
      sets: c.sets.map(toSet),
    });
    expect(result.e1rm).toEqual(c.expected.e1rm);
    expect(result.best_sets.map((b) => ({ workout_id: b.workout_id, set_id: b.set_id, e1rm: b.e1rm }))).toEqual(c.expected.best_sets);
    expect(result.prs.map((p) => ({ kind: p.kind, value: p.value, set_id: p.set_id, weight_kg: p.weight_kg, reps: p.reps }))).toEqual(c.expected.prs);
    expect(result.volume).toEqual(c.expected.volume);
  });

  it('orders sets by workout start regardless of input order', () => {
    const c = cases[0]!;
    const shuffled = [...c.sets].reverse().map(toSet);
    const result = computeProgress({ trackingType: c.tracking_type, bwFactor: null, timezone: c.timezone, bodyweights: [], sets: shuffled });
    expect(result.prs.find((p) => p.kind === 'best_e1rm')?.set_id).toBe('s5');
    expect(result.volume).toEqual(c.expected.volume);
  });

  it('returns empty series for no sets', () => {
    expect(computeProgress({ trackingType: 'weight_reps', bwFactor: null, timezone: 'UTC', bodyweights: [], sets: [] }))
      .toEqual({ e1rm: [], best_sets: [], prs: [], volume: [] });
  });
});
