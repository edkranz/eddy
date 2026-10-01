import { describe, expect, it } from 'vitest';
import { Criterion, SkillProgress, criterionLabel, fmtMeasure } from '../src/shared/skills';

describe('Criterion', () => {
  it('accepts every criterion type', () => {
    const valid = [
      { type: 'reps', sets: 3, target: 8, max_rir: 2 },
      { type: 'reps', sets: 3, target: 5, max_rir: 2, added_load_bw_pct: 40 },
      { type: 'reps', sets: 3, target: 10, max_rir: 2, per_side: true },
      { type: 'hold', sets: 3, target: 15 },
      { type: 'hold', sets: 1, target: 60, per_side: true },
      { type: 'negatives', sets: 3, target: 5, eccentric_s: 5 },
      { type: 'measurement', metric: 'hip_to_floor', unit: 'cm', comparator: 'lte', target: 0 },
      { type: 'self_assessed', description: 'Palms flat on the floor.' },
    ];
    for (const c of valid) expect(Criterion.safeParse(c).success, JSON.stringify(c)).toBe(true);
  });

  it('rejects unknown keys, bad units and missing fields', () => {
    const invalid = [
      { type: 'hold', sets: 3, target: 15, max_rir: 2 },
      { type: 'measurement', metric: 'hip_to_floor', unit: 'inch', comparator: 'lte', target: 0 },
      { type: 'measurement', metric: 'Hip To Floor', unit: 'cm', comparator: 'lte', target: 0 },
      { type: 'negatives', sets: 3, target: 5 },
      { type: 'reps', sets: 0, target: 8 },
      { type: 'self_assessed', description: '' },
      { type: 'sprint', sets: 1, target: 1 },
    ];
    for (const c of invalid) expect(Criterion.safeParse(c).success, JSON.stringify(c)).toBe(false);
  });
});

describe('criterionLabel', () => {
  const cases: [unknown, string][] = [
    [{ type: 'reps', sets: 3, target: 8, max_rir: 2 }, '3 × 8 (RIR ≤ 2)'],
    [{ type: 'reps', sets: 3, target: 10, max_rir: 2, per_side: true }, '3 × 10 per side (RIR ≤ 2)'],
    [{ type: 'reps', sets: 3, target: 5, max_rir: 2, added_load_bw_pct: 40 }, '3 × 5 at +40% BW (RIR ≤ 2)'],
    [{ type: 'hold', sets: 3, target: 15 }, '3 × 15 s'],
    [{ type: 'hold', sets: 1, target: 60, per_side: true }, '1 × 60 s per side'],
    [{ type: 'negatives', sets: 3, target: 5, eccentric_s: 5 }, '3 × 5 negatives (5 s down)'],
    [{ type: 'measurement', metric: 'fingertip_to_floor', unit: 'cm', comparator: 'lte', target: 0 }, 'fingertip to floor ≤ 0 cm'],
    [{ type: 'measurement', metric: 'straight_leg_raise', unit: 'deg', comparator: 'gte', target: 110 }, 'straight leg raise ≥ 110°'],
    [{ type: 'measurement', metric: 'flat_heel_hold', unit: 's', comparator: 'gte', target: 120 }, 'flat heel hold ≥ 120 s'],
    [{ type: 'self_assessed', description: 'Palms flat.' }, 'Palms flat.'],
  ];
  it.each(cases)('%j → %s', (c, label) => {
    expect(criterionLabel(Criterion.parse(c))).toBe(label);
  });

  it('formats decimals with one place', () => {
    expect(fmtMeasure(12.5, 'cm')).toBe('12.5 cm');
    expect(fmtMeasure(12, 'deg')).toBe('12°');
  });
});

describe('SkillProgress', () => {
  it('parses a minimal progress document', () => {
    const doc = {
      as_of: '2026-09-30T21:00:00.000Z',
      skill: { id: 'planche', name: 'Planche', kind: 'strength', straight_arm: true, description: 'x' },
      goal: null, current_step_id: null, next_step_id: 'planche-lean',
      progress_pct: 0, ready_to_advance: false, stalled: false, trend: null,
      best_recent: null, history: [], measurements: [], advances_14d: 0,
      steps: [{ id: 'planche-lean', name: 'Planche lean', sort: 1, exercise_id: 'planche-lean',
        criterion: { type: 'hold', sets: 3, target: 30 }, criterion_label: '3 × 30 s', requires: [], status: 'next' }],
    };
    expect(SkillProgress.parse(doc).steps[0]!.status).toBe('next');
  });
});
