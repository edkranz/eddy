import { describe, expect, it } from 'vitest';
import { allEvents } from '../src/engine/events';
import { GTG_EFFORT, gtgEvents, suggestRepsPerSet } from '../src/engine/gtg';
import { computeTrainingState } from '../src/engine/state';
import type { EngineGtgSet } from '../src/engine/types';
import { DAY, HOUR, T0, makeInput } from './engine-gtg-fixtures';

let n = 0;
const set = (o: Partial<EngineGtgSet> = {}): EngineGtgSet =>
  ({ id: `s${n++}`, at: T0 - HOUR, programId: 'p1', exerciseId: 'pullups', reps: 5, status: 'done', ...o });

describe('gtgEvents', () => {
  it('maps a done set to role x 0.15 in pool A with zero hard sets', () => {
    const events = gtgEvents(makeInput({ gtgSets: [set()] }));
    expect(events).toEqual([
      { at: T0 - HOUR, muscleId: 'lats', poolA: 0.15, poolB: 0, hardSets: 0 },
      { at: T0 - HOUR, muscleId: 'biceps', poolA: 0.075, poolB: 0, hardSets: 0 },
    ]);
    expect(GTG_EFFORT).toBe(0.15);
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

  it('adds fatigue but no weekly volume in the training state', () => {
    const gtgSets = Array.from({ length: 8 }, (_, i) => set({ at: T0 - (i + 1) * HOUR }));
    const state = computeTrainingState(makeInput({ gtgSets }));
    const lats = state.muscles.find((m) => m.id === 'lats');
    expect(lats?.recovery_pct).toBeLessThan(100);
    expect(lats?.recovery_pct).toBeGreaterThan(80);
    expect(lats?.weekly_hard_sets).toBe(0);
  });
});

describe('suggestRepsPerSet', () => {
  it.each([[0, 1], [1, 1], [2, 1], [5, 3], [11, 6], [12, 6], [20, 10]])('max %i -> %i', (max, reps) => {
    expect(suggestRepsPerSet(max)).toBe(reps);
  });
});
