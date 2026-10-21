import { describe, expect, it } from 'vitest';
import { TrainingState } from '../../src/shared/training-state';

const minimal = {
  as_of: '2026-09-30T08:00:00.000Z', params_version: 1,
  muscles: [{ id: 'chest', recovery_pct: 82.3, ready_at: null, weekly_hard_sets: 3, target_min: 10, target_max: 20 }],
  exercises_next: [{ exercise_id: 'bench', last_performed_at: '2026-09-29T08:00:00.000Z', e1rm_trend: 'up',
    next_target: { action: 'add_rep', weight_kg: 100, added_kg: null, assist_kg: null, reps: [10, 10, 10],
      hold_s: null, reps_min: 6, reps_max: 10, rir_target: 2, rep_range_source: 'default' },
    deload_flag: { reasons: ['rir_drift'] } }],
  skills: [], activities_7d: null, protein: null, gtg: [], equipment_profile_today: null,
};

describe('TrainingState schema', () => {
  it('accepts the M3 shape', () => {
    // A state without max_tests (stored before it existed) parses with the default [].
    expect(TrainingState.parse(minimal)).toEqual({ ...minimal, max_tests: [] });
  });
  it('rejects recovery above 100', () => {
    const bad = { ...minimal, muscles: [{ ...minimal.muscles[0], recovery_pct: 100.1 }] };
    expect(TrainingState.safeParse(bad).success).toBe(false);
  });
  it('rejects an unknown next_target action and an empty deload reason list', () => {
    const ex = minimal.exercises_next[0]!;
    expect(TrainingState.safeParse({ ...minimal, exercises_next: [{ ...ex, next_target: { ...ex.next_target, action: 'yolo' } }] }).success).toBe(false);
    expect(TrainingState.safeParse({ ...minimal, exercises_next: [{ ...ex, deload_flag: { reasons: [] } }] }).success).toBe(false);
  });
});
