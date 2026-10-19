import { describe, expect, it } from 'vitest';
import type { MeasurementCriterionT, SetCriterion } from '../src/shared/skills';
import { dayKey, inferStartStepId, measurementPct, measurementSummary, pctOf, scoreSession } from '../src/engine/skills';
import { DAY, T0, linearSkill, session, set, skill } from '../src/engine/__fixtures__/skills';

const HOLD15: SetCriterion = { type: 'hold', sets: 3, target: 15 };
const REPS8: SetCriterion = { type: 'reps', sets: 3, target: 8, max_rir: 2 };
const NEG5: SetCriterion = { type: 'negatives', sets: 3, target: 5, eccentric_s: 5 };
const SIDE10: SetCriterion = { type: 'reps', sets: 3, target: 10, max_rir: 2, per_side: true };
const WEIGHTED: SetCriterion = { type: 'reps', sets: 3, target: 5, max_rir: 2, added_load_bw_pct: 40 };

describe('scoreSession: holds', () => {
  it('scores 3 × 11 s against 3 × 15 s as 73%', () => {
    const s = scoreSession(HOLD15, session('tuck-planche', T0, [11, 11, 11]), 80);
    expect(s.met).toBe(false);
    expect(s.pct).toBeCloseTo(11 / 15, 6);
    expect(pctOf(s)).toBe(73);
    expect(s.summary).toBe('3 × 11 s of 3 × 15 s');
  });

  it('takes the best sets when more than `sets` were logged', () => {
    const s = scoreSession(HOLD15, session('x', T0, [5, 16, 15, 12]), 80);
    expect(s.summary).toBe('16, 15, 12 s of 3 × 15 s');
    expect(s.pct).toBeCloseTo((1 + 1 + 12 / 15) / 3, 6);
    expect(s.raw).toBeCloseTo((16 / 15 + 1 + 12 / 15) / 3, 6);
  });

  it('falls back to duration_s when hold_s is empty', () => {
    const sets = [0, 1, 2].map((i) => set({ exerciseId: 'x', workoutId: 'w', at: T0 + i, durationS: 15 }));
    expect(scoreSession(HOLD15, sets, 80).met).toBe(true);
  });

  it('never reports 100% unless met', () => {
    const s = scoreSession(HOLD15, session('x', T0, [15, 15, 14.9]), 80);
    expect(s.met).toBe(false);
    expect(pctOf(s)).toBe(99);
    expect(s.summary).toBe('15, 15, 14.9 s of 3 × 15 s');
  });
});

describe('scoreSession: reps and RIR', () => {
  it('meets 3 × 8 at RIR ≤ 2', () => {
    const sets = session('pullups', T0, [8, 8, 8], 'reps').map((s, i) => ({ ...s, rir: [2, 1, 2][i]! }));
    const r = scoreSession(REPS8, sets, 80);
    expect(r.met).toBe(true);
    expect(r.summary).toBe('3 × 8 of 3 × 8');
  });

  // Reconciliation R5: max_rir is coaching advice only; a set that reaches the target counts whatever its RIR.
  it('counts sets that reach the target whatever their RIR', () => {
    const sets = session('pullups', T0, [8, 8, 8], 'reps').map((s, i) => ({ ...s, rir: [2, 4, 0][i]! }));
    const r = scoreSession(REPS8, sets, 80);
    expect(r.met).toBe(true);
    expect(r.summary).toBe('3 × 8 of 3 × 8');
  });

  it('meets the criterion when RIR is missing', () => {
    expect(scoreSession(REPS8, session('pullups', T0, [8, 8, 8], 'reps'), 80).met).toBe(true);
  });

  it('still needs the target reps in every counted set', () => {
    const r = scoreSession(REPS8, session('pullups', T0, [8, 8, 6], 'reps', { rir: 0 }), 80);
    expect(r.met).toBe(false);
    expect(r.summary).toBe('8, 8, 6 of 3 × 8');
    expect(pctOf(r)).toBe(92);
  });

  it('ignores warm-up sets and negative-typed sets for rep criteria', () => {
    const sets = [
      ...session('pullups', T0, [8, 8], 'reps'),
      set({ exerciseId: 'pullups', workoutId: 'w', at: T0 + 5, reps: 8, type: 'warmup' }),
      set({ exerciseId: 'pullups', workoutId: 'w', at: T0 + 6, reps: 8, type: 'negative' }),
    ];
    expect(scoreSession(REPS8, sets, 80).summary).toBe('2 × 8 of 3 × 8');
  });
});

describe('scoreSession: negatives', () => {
  it('accepts any working set type and drops lowerings faster than eccentric_s', () => {
    const sets = [
      set({ exerciseId: 'pull-up-negative', workoutId: 'w', at: T0, reps: 5, durationS: 30, type: 'negative' }),
      set({ exerciseId: 'pull-up-negative', workoutId: 'w', at: T0 + 1, reps: 5, durationS: 15, type: 'negative' }),
      set({ exerciseId: 'pull-up-negative', workoutId: 'w', at: T0 + 2, reps: 5, type: 'normal' }),
    ];
    const r = scoreSession(NEG5, sets, 80);
    expect(r.summary).toBe('2 × 5 of 3 × 5 negatives');
    expect(r.met).toBe(false);
  });
});

describe('scoreSession: per side', () => {
  const sided = (values: number[], side: 'left' | 'right' | null) => session('archer-push-up', T0, values, 'reps', { side });

  it('uses the weaker side', () => {
    const r = scoreSession(SIDE10, [...sided([10, 10, 10], 'left'), ...sided([10, 8, 6], 'right')], 80);
    expect(r.pct).toBeCloseTo(0.8, 6);
    expect(r.met).toBe(false);
    expect(r.summary).toBe('L 3 × 10 · R 10, 8, 6 of 3 × 10 per side');
  });

  it('scores a missing side as zero', () => {
    const r = scoreSession(SIDE10, sided([10, 10, 10], 'left'), 80);
    expect(r.pct).toBe(0);
    expect(r.summary).toBe('L 3 × 10 · R 0 of 3 × 10 per side');
  });

  it('counts sets without a side for both sides', () => {
    const r = scoreSession(SIDE10, sided([10, 10, 10], null), 80);
    expect(r.met).toBe(true);
    expect(r.summary).toBe('L 3 × 10 · R 3 × 10 of 3 × 10 per side');
  });
});

describe('scoreSession: added-load gate', () => {
  const weighted = (extra: { addedKg?: number | null; weightKg?: number | null }) =>
    session('weighted-pull-ups', T0, [5, 5, 5], 'reps', extra);

  it('requires added load of at least the given % of body weight', () => {
    expect(scoreSession(WEIGHTED, weighted({ addedKg: 30 }), 80).summary).toBe('0 of 3 × 5 at +40% BW');
    expect(scoreSession(WEIGHTED, weighted({ addedKg: 32 }), 80).met).toBe(true);
    expect(scoreSession(WEIGHTED, weighted({ addedKg: null, weightKg: 35 }), 80).met).toBe(true);
  });

  it('treats sets as not qualifying when body weight is unknown', () => {
    const r = scoreSession(WEIGHTED, weighted({ addedKg: 40 }), null);
    expect(r.pct).toBe(0);
    expect(r.raw).toBe(0);
    expect(r.met).toBe(false);
  });
});

describe('measurements', () => {
  const lte: MeasurementCriterionT = { type: 'measurement', metric: 'hip_to_floor', unit: 'cm', comparator: 'lte', target: 15 };
  const gte: MeasurementCriterionT = { type: 'measurement', metric: 'straight_leg_raise', unit: 'deg', comparator: 'gte', target: 110 };

  it('measures progress from the baseline toward the target', () => {
    expect(measurementPct(lte, 18, 30)).toBeCloseTo(0.8, 6);
    expect(measurementPct(gte, 95, 80)).toBeCloseTo(0.5, 6);
  });

  it('is 1 when met, and 0 when moving away or when the baseline already passed the target', () => {
    expect(measurementPct(lte, 15, 30)).toBe(1);
    expect(measurementPct(lte, 35, 30)).toBe(0);
    expect(measurementPct(lte, 18, 10)).toBe(0);
  });

  it('summarises a value against the target', () => {
    expect(measurementSummary(lte, 18)).toBe('18 cm (target ≤ 15 cm)');
    expect(measurementSummary(gte, 95)).toBe('95° (target ≥ 110°)');
  });
});

describe('dayKey', () => {
  it('buckets by the local date in the user timezone', () => {
    const t = Date.UTC(2026, 8, 30, 14, 30);
    expect(dayKey(t, 'Australia/Sydney')).toBe('2026-10-01');
    expect(dayKey(t, 'UTC')).toBe('2026-09-30');
  });
});

describe('inferStartStepId (spec §13 K3)', () => {
  const reps = { type: 'reps' as const, sets: 3, target: 8 };
  const ladder = linearSkill('sq', 4, reps).steps;
  const did = (ex: string, values: number[], daysAgo = 3) => session(ex, T0 - daysAgo * DAY, values, 'reps');

  it('starts at the first step with no history, and past the furthest step met once', () => {
    expect(inferStartStepId(ladder, [], 80)).toBe('sq-s1');
    expect(inferStartStepId(ladder, did('sq-ex2', [8, 8, 8]), 80)).toBe('sq-s3');   // s1 is implied by s2
    expect(inferStartStepId(ladder, did('sq-ex2', [8, 8, 6]), 80)).toBe('sq-s1');   // not met: nothing achieved
    expect(inferStartStepId(ladder, [...did('sq-ex4', [9, 9, 9]), ...did('sq-ex1', [8, 8, 8], 9)], 80)).toBe('sq-s4');   // all: the last
  });

  it('counts alternate exercises, ignores measurement steps, and takes the first open branch in ladder order', () => {
    const steps = skill('br', [
      { id: 'br-a', sort: 1, exerciseId: 'br-ex-a', name: 'A', criterion: { ...reps, alt_exercise_ids: ['br-alt'] }, requires: [] },
      { id: 'br-b', sort: 2, exerciseId: 'br-ex-b', name: 'B', criterion: reps, requires: ['br-a'] },
      { id: 'br-c', sort: 3, exerciseId: 'br-ex-c', name: 'C', criterion: reps, requires: ['br-a'] },
    ]).steps;
    expect(inferStartStepId(steps, did('br-alt', [8, 8, 8]), 80)).toBe('br-b');
    expect(inferStartStepId(steps, [...did('br-alt', [8, 8, 8]), ...did('br-ex-b', [8, 8, 8])], 80)).toBe('br-c');
    const flex = skill('fx', [
      { id: 'fx-1', sort: 1, exerciseId: 'fx-ex', name: 'M', requires: [],
        criterion: { type: 'measurement', metric: 'hip_to_floor', unit: 'cm', comparator: 'lte', target: 0 } },
    ]).steps;
    expect(inferStartStepId(flex, did('fx-ex', [30, 30, 30]), 80)).toBe('fx-1');
  });
});
