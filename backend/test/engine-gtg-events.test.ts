import { describe, expect, it } from 'vitest';
import { allEvents } from '../src/engine/events';
import {
  GTG_EASY_FRACTION, GTG_FALLBACK_EFFORT, GTG_MAX_WINDOW_MS, gtgEstimatedMax, gtgEvents, gtgSessionWarnings, gtgSetEffort, suggestRepsPerSet,
} from '../src/engine/gtg';
import { computeTrainingState } from '../src/engine/state';
import { toEngineProgram } from '../src/gtg/repo';
import type { EngineGtgProgram, EngineGtgSet, EngineInput, EnginePlannedSession, EngineSet } from '../src/engine/types';
import { DAY, HOUR, T0, ex, makeInput } from './engine-gtg-fixtures';

let n = 0;
const set = (o: Partial<EngineGtgSet> = {}): EngineGtgSet =>
  ({ id: `s${n++}`, at: T0 - HOUR, programId: 'p1', exerciseId: 'pullups', reps: 5, status: 'done', ...o });
const program = (o: Partial<EngineGtgProgram> = {}): EngineGtgProgram => ({
  id: 'p1', exerciseId: 'pullups', repsPerSet: 5, windowStart: '09:00', windowEnd: '17:00',
  intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7], active: true, currentMax: 10, maxTestedAt: T0 - 2 * DAY, ...o,
});
/** A logged pull-up working set in a workout (body weight, RIR 2 unless overridden). */
const workoutSet = (at: number, reps: number, o: Partial<EngineSet> = {}): EngineSet => ({
  id: `w${n++}`, workoutId: `wk${at}`, workoutStartedAt: at, exerciseId: 'pullups', at, sort: 0, type: 'normal',
  side: null, weightKg: null, addedKg: null, assistKg: null, reps, holdS: null, durationS: null, distanceM: null,
  rir: 2, rirEstimated: false, isMaxTest: false, ...o,
});
const withMax = (o: Partial<EngineInput> = {}) => makeInput({ gtgPrograms: [program()], ...o });
const effortOf = (input: EngineInput, reps: number, at = T0 - HOUR) => gtgSetEffort(input, 'pullups', at, reps);

describe('gtgEvents', () => {
  it('falls back to role x 0.15 in pool A and no hard set when no max is known', () => {
    const events = gtgEvents(makeInput({ gtgSets: [set()] }));
    expect(events).toEqual([
      { at: T0 - HOUR, muscleId: 'lats', poolA: 0.15, poolB: 0, hardSets: 0 },
      { at: T0 - HOUR, muscleId: 'biceps', poolA: 0.075, poolB: 0, hardSets: 0 },
    ]);
    expect(GTG_FALLBACK_EFFORT).toBe(0.15);
  });

  it('an easy set (5 of a max of 10, RIR 5) is E = 0.15 and not a hard set', () => {
    const events = gtgEvents(withMax({ gtgSets: [set({ reps: 5 })] }));
    expect(events).toEqual([
      { at: T0 - HOUR, muscleId: 'lats', poolA: 0.15, poolB: 0, hardSets: 0 },
      { at: T0 - HOUR, muscleId: 'biceps', poolA: 0.075, poolB: 0, hardSets: 0 },
    ]);
  });

  it('a hard set (8 of a max of 10, RIR 2) is E = 0.8 and a hard set: primary 1, secondary 0.5', () => {
    const events = gtgEvents(withMax({ gtgSets: [set({ reps: 8 })] }));
    expect(events).toEqual([
      { at: T0 - HOUR, muscleId: 'lats', poolA: 0.8, poolB: 0, hardSets: 1 },
      { at: T0 - HOUR, muscleId: 'biceps', poolA: 0.4, poolB: 0, hardSets: 0.5 },
    ]);
  });

  it('above 60% of a max of 10 uses the effort table; 60% and below is the 0.15 fallback', () => {
    expect(GTG_EASY_FRACTION).toBe(0.6);
    const input = withMax();
    expect([10, 9, 8, 7, 6, 5, 2].map((reps) => effortOf(input, reps))).toEqual([
      { effort: 1.0, hard: true, estimatedMax: 10, rir: 0 },
      { effort: 0.9, hard: true, estimatedMax: 10, rir: 1 },
      { effort: 0.8, hard: true, estimatedMax: 10, rir: 2 },
      { effort: 0.65, hard: true, estimatedMax: 10, rir: 3 },
      { effort: 0.15, hard: false, estimatedMax: 10, rir: 4 }, // exactly 60%: easy despite RIR 4
      { effort: 0.15, hard: false, estimatedMax: 10, rir: 5 },
      { effort: 0.15, hard: false, estimatedMax: 10, rir: 5 },
    ]);
  });

  it.each([
    // [reps, max, effort, hard, rir]
    [4, 8, 0.15, false, 4],  // 50%: the GTG band, easy whatever the RIR
    [5, 8, 0.65, true, 3],   // 62.5%
    [3, 6, 0.15, false, 3],  // 50% (0.6 × 6 is 3.5999… in floating point)
    [4, 6, 0.8, true, 2],    // 66.7%
    [7, 11, 0.5, true, 4],   // 63.6%: RIR 4 is still a hard set above the band
    [8, 13, 0.15, false, 5], // 61.5% but RIR 5: E(5) and not hard
  ])('%i of a max of %i -> E %s, hard %s (RIR %i)', (reps, max, effort, hard, rir) => {
    const input = withMax({ gtgPrograms: [program({ currentMax: max })] });
    expect(effortOf(input, reps)).toEqual({ effort, hard, estimatedMax: max, rir });
  });

  it("the user's case: 9 sets of 4 at a max of 8 add 0.15 each and no weekly volume", () => {
    const gtgSets = Array.from({ length: 9 }, (_, i) => set({ at: T0 - (i + 1) * HOUR, reps: 4 }));
    const events = gtgEvents(withMax({ gtgPrograms: [program({ currentMax: 8 })], gtgSets }));
    expect(events.filter((e) => e.muscleId === 'lats').map((e) => [e.poolA, e.hardSets]))
      .toEqual(Array.from({ length: 9 }, () => [0.15, 0]));
  });

  it('ignores skipped, future, older-than-21-day and unknown-exercise sets', () => {
    const events = gtgEvents(makeInput({ gtgSets: [
      set({ status: 'skipped' }),
      set({ at: T0 + HOUR }),
      set({ at: T0 - 22 * DAY }),
      set({ exerciseId: 'no-such-exercise' }),
    ] }));
    expect(events).toEqual([]);
  });

  it('is one of the fatigue sources in allEvents', () => {
    const events = allEvents(makeInput({ gtgSets: [set()] }));
    expect(events.map((e) => e.muscleId).sort()).toEqual(['biceps', 'lats']);
  });
});

describe('gtgEstimatedMax', () => {
  it('a higher logged workout set supersedes a stale max test', () => {
    const stale = withMax({ gtgPrograms: [program({ maxTestedAt: T0 - 20 * DAY })] });
    expect(effortOf(stale, 8)).toMatchObject({ effort: 0.8, hard: true, estimatedMax: 10 });
    const climbed = { ...stale, sets: [workoutSet(T0 - 3 * DAY, 13)] };
    expect(effortOf(climbed, 8)).toEqual({ effort: 0.15, hard: false, estimatedMax: 13, rir: 5 });
  });

  it('a lower logged set never lowers the max test', () => {
    expect(gtgEstimatedMax(withMax({ sets: [workoutSet(T0 - DAY, 6)] }), 'pullups', T0)).toBe(10);
  });

  it('ignores weighted, assisted, warm-up and drop sets, and sets outside the 14-day window or after the GTG set', () => {
    const sets = [
      workoutSet(T0 - DAY, 14, { addedKg: 10 }),
      workoutSet(T0 - DAY, 14, { assistKg: 20 }),
      workoutSet(T0 - DAY, 14, { type: 'warmup' }),
      workoutSet(T0 - DAY, 14, { type: 'drop' }),
      workoutSet(T0 - HOUR - GTG_MAX_WINDOW_MS - 1, 14),
      workoutSet(T0, 14),
    ];
    expect(gtgEstimatedMax(withMax({ sets }), 'pullups', T0 - HOUR)).toBe(10);
    expect(gtgEstimatedMax(withMax({ sets: [workoutSet(T0 - HOUR - GTG_MAX_WINDOW_MS, 14)] }), 'pullups', T0 - HOUR))
      .toBe(14);
  });

  it('done GTG sets in the window raise a known max, but never establish one alone', () => {
    const gtgSets = [set({ at: T0 - 2 * DAY, reps: 12 }), set({ at: T0 - HOUR, reps: 8 })];
    // Max 12 from the earlier GTG set: 8 reps is RIR 4, still a hard set.
    expect(effortOf(withMax({ gtgSets }), 8)).toEqual({ effort: 0.5, hard: true, estimatedMax: 12, rir: 4 });
    // No max test or workout set: GTG sets are sub-maximal by design, so the fallback applies.
    expect(effortOf(makeInput({ gtgSets }), 8)).toEqual({ effort: 0.15, hard: false, estimatedMax: null, rir: null });
  });

  it('uses the LATEST max test (program current_max or a workout max-test set) at or before the set', () => {
    // A workout max test of 9 (outside the 14-day window) is newer than the program's 14.
    const sets = [workoutSet(T0 - 18 * DAY, 9, { isMaxTest: true })];
    const input = withMax({ gtgPrograms: [program({ currentMax: 14, maxTestedAt: T0 - 20 * DAY })], sets });
    expect(gtgEstimatedMax(input, 'pullups', T0 - HOUR)).toBe(9);
    // A max test logged after the set does not count for it.
    expect(gtgEstimatedMax(withMax({ gtgPrograms: [program({ maxTestedAt: T0 })] }), 'pullups', T0 - HOUR)).toBeNull();
    // A current_max without a date counts as the oldest test.
    expect(gtgEstimatedMax(withMax({ gtgPrograms: [program({ maxTestedAt: null })] }), 'pullups', T0 - HOUR)).toBe(10);
  });

  it('reads the max test from the gtg_programs row', () => {
    const row = {
      id: 'p1', exercise_id: 'pullups', reps_per_set: 5, window_start: '09:00', window_end: '17:00', interval_min: 60,
      weekdays: [1], active: true, current_max: 12, max_tested_at: '2026-09-30T00:00:00.000Z', paused_until: null,
      schedule_mode: 'rest' as const, min_spacing_min: 30, max_test_interval_days: 14, created_at: '', updated_at: '', deleted_at: null,
    };
    expect(toEngineProgram(row)).toMatchObject({ currentMax: 12, maxTestedAt: Date.parse('2026-09-30T00:00:00.000Z') });
    expect(toEngineProgram({ ...row, current_max: null, max_tested_at: 'garbage' }))
      .toMatchObject({ currentMax: null, maxTestedAt: null });
  });

  it('falls back for exercises that are not rep-tracked (GTG logs reps only)', () => {
    const hold = { ...ex('l-sit', [['quads', 'primary']]), trackingType: 'hold' as const };
    const input = makeInput({
      exercises: new Map([['l-sit', hold]]),
      gtgPrograms: [program({ exerciseId: 'l-sit' })],
      gtgSets: [set({ exerciseId: 'l-sit', reps: 9 })],
    });
    expect(gtgEvents(input)).toEqual([{ at: T0 - HOUR, muscleId: 'quads', poolA: 0.15, poolB: 0, hardSets: 0 }]);
  });
});

describe('GTG projection (gtgSessionWarnings)', () => {
  // Saturday 07:00 local = 22h after T0; the program prompts 09:00-17:00 hourly on Friday.
  const pullSession: EnginePlannedSession = { id: 'plan-1', at: T0 + 22 * HOUR, mainExerciseIds: ['pullups'] };

  it('projects each remaining prompt at the prescribed reps with the same RIR estimate', () => {
    // On 9 prompts (09:00 is due at T0 and counts as answerable now, spec §4 D), 8 or 7 of a max of 10 (E 0.8 / 0.65)
    // push lats under 85%; 6 of 10 (60%, E 0.15) does not.
    const warns = (repsPerSet: number, currentMax = 10) =>
      gtgSessionWarnings(withMax({ gtgPrograms: [program({ repsPerSet, currentMax })] }), [], pullSession);
    expect(warns(8)).toEqual([expect.objectContaining({ muscleId: 'lats', projectedSets: 9 })]);
    expect(warns(7)).toEqual([expect.objectContaining({ muscleId: 'lats', projectedSets: 9 })]);
    expect(warns(6)).toEqual([]);
    expect(warns(5)).toEqual([]);
    // A low max: 4 of 8 (50%) stays easy; 5 of 8 (62.5%, E 0.65) warns.
    expect(warns(4, 8)).toEqual([]);
    expect(warns(5, 8)).toEqual([expect.objectContaining({ muscleId: 'lats' })]);
  });

  it('falls back to 0.15 per prompt when no max is known', () => {
    const noMax = withMax({ gtgPrograms: [program({ repsPerSet: 8, currentMax: null, maxTestedAt: null })] });
    expect(gtgSessionWarnings(noMax, [], pullSession)).toEqual([]);
  });
});

describe('GTG in the training state', () => {
  it('easy sets add fatigue but no weekly volume', () => {
    const gtgSets = Array.from({ length: 8 }, (_, i) => set({ at: T0 - (i + 1) * HOUR }));
    const state = computeTrainingState(withMax({ gtgSets }));
    const lats = state.muscles.find((m) => m.id === 'lats');
    expect(lats?.recovery_pct).toBeLessThan(100);
    expect(lats?.recovery_pct).toBeGreaterThan(80);
    expect(lats?.weekly_hard_sets).toBe(0);
  });

  it('weekly hard sets include hard GTG sets alongside workout sets (fractional by role)', () => {
    const gtgSets = [
      ...Array.from({ length: 4 }, (_, i) => set({ at: T0 - (i + 1) * HOUR, reps: 8 })), // RIR 2: hard
      ...Array.from({ length: 4 }, (_, i) => set({ at: T0 - (i + 5) * HOUR, reps: 5 })), // RIR 5: not hard
      set({ at: T0 - 8 * DAY, reps: 8 }),                                                // outside the 7 days
    ];
    const state = computeTrainingState(withMax({ gtgSets, sets: [workoutSet(T0 - 2 * DAY, 8)] }));
    const hardSets = (id: string) => state.muscles.find((m) => m.id === id)?.weekly_hard_sets;
    expect(hardSets('lats')).toBe(5);     // 1 workout set + 4 hard GTG sets
    expect(hardSets('biceps')).toBe(2.5); // secondary: half of each
  });

  it('the 8-week no-deload rule reads workout volume only', () => {
    // One pull-up set a week for 8 weeks: every block has volume and none is lighter, so the rule fires…
    const sets = Array.from({ length: 8 }, (_, k) => workoutSet(T0 - (7 * k + 3) * DAY, 8));
    // …and 10 hard GTG sets this week (which GTG data cannot match in older blocks) must not hide it.
    const gtgSets = Array.from({ length: 10 }, (_, i) => set({ at: T0 - (i + 1) * HOUR, reps: 8 }));
    const state = computeTrainingState(withMax({ sets, gtgSets }));
    expect(state.muscles.find((m) => m.id === 'lats')?.weekly_hard_sets).toBe(11);
    const pullups = state.exercises_next.find((e) => e.exercise_id === 'pullups');
    expect(pullups?.deload_flag?.reasons).toContain('no_deload_8w');
  });
});

describe('suggestRepsPerSet', () => {
  it.each([[0, 1], [1, 1], [2, 1], [5, 3], [11, 6], [12, 6], [20, 10]])('max %i -> %i', (max, reps) => {
    expect(suggestRepsPerSet(max)).toBe(reps);
  });
});
