import { describe, expect, it } from 'vitest';
import {
  interferenceWarnings, legHardSets, plannedRunIsHardOrLong, plannedRunMinutes, runBeforeLegs, SOFT_WARNING_PREFIX,
} from '../src/engine/interference';
import type { TemplateDoc } from '../src/shared/template-doc';
import type { EngineSet } from '../src/engine/types';
import { activity, engineInput, exercise, HOUR, MIN, NOW } from './engine-input';

const exercises = new Map([
  ['squat', exercise('squat', 'strength', [['quads', 'primary'], ['glutes', 'primary'], ['hamstrings', 'secondary']])],
  ['rdl', exercise('rdl', 'strength', [['hamstrings', 'primary'], ['glutes', 'secondary']])],
  ['leg-curl-light', exercise('leg-curl-light', 'strength', [['hamstrings', 'secondary']])],
  ['bench', exercise('bench', 'strength', [['chest', 'primary'], ['triceps', 'secondary']])],
  ['hip-stretch', exercise('hip-stretch', 'stretch', [['hip_flexors', 'primary'], ['glutes', 'primary']])],
  ['running-treadmill', exercise('running-treadmill', 'cardio', [['quads', 'primary'], ['calves', 'primary']])],
  ['bicycling-stationary', exercise('bicycling-stationary', 'cardio', [['quads', 'primary']])],
]);

const normal = (n: number, rir = 2) => Array.from({ length: n }, () => ({ type: 'normal' as const, reps_min: 5, reps_max: 8, rir_target: rir }));

/** 4 squat sets (weight 1) + 3 RDL sets (weight 1) = 7 >= 6 -> heavy. */
const heavyLegs: TemplateDoc = {
  v: 1,
  blocks: [
    { kind: 'warmup', items: [{ exercise_id: 'squat', sets: normal(3) }] },
    {
      kind: 'main',
      items: [
        { exercise_id: 'squat', sets: [{ type: 'warmup', reps_min: 5 }, ...normal(4)] },
        { exercise_id: 'rdl', sets: normal(3) },
        { exercise_id: 'squat', sets: normal(2, 5) },
        { exercise_id: 'hip-stretch', sets: [{ type: 'normal', hold_s: 60 }] },
      ],
    },
  ],
};
const lightLegs: TemplateDoc = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'squat', sets: normal(2) }, { exercise_id: 'bench', sets: normal(5) }] }] };

const AT = NOW + 6 * HOUR; // planned session start
const input = (activities = [] as ReturnType<typeof activity>[]) => engineInput({ exercises, activities });
const tempoEndingBefore = (hoursBefore: number) =>
  activity({ id: `t${hoursBefore}`, type: 'run', startedAt: AT - hoursBefore * HOUR - 50 * MIN, endedAt: AT - hoursBefore * HOUR, hrAvg: 165 });

describe('legHardSets', () => {
  it('counts the heavy doc as 7 (warm-up block, warm-up sets, RIR 5 sets and stretches excluded)', () => {
    expect(legHardSets(heavyLegs, exercises)).toBe(7);
  });
  it('counts a secondary-only leg exercise at 0.5 per set', () => {
    const doc: TemplateDoc = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'leg-curl-light', sets: normal(4) }] }] };
    expect(legHardSets(doc, exercises)).toBe(2);
  });
  it('treats a missing rir_target as RIR 2 (hard)', () => {
    const doc: TemplateDoc = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'squat', sets: [{ type: 'normal', reps_min: 5 }] }] }] };
    expect(legHardSets(doc, exercises)).toBe(1);
  });
  it('ignores unknown exercise ids', () => {
    const doc: TemplateDoc = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'nope', sets: normal(9) }] }] };
    expect(legHardSets(doc, exercises)).toBe(0);
  });
});

describe('interference with imported runs', () => {
  it('warns for a hard run that ended 3h before a heavy leg session', () => {
    const w = interferenceWarnings({ input: input([tempoEndingBefore(3)]), doc: heavyLegs, at: AT, otherPlanned: [] });
    expect(w).toHaveLength(1);
    expect(w[0]!.code).toBe('interference');
    expect(w[0]!.message.startsWith(SOFT_WARNING_PREFIX)).toBe(false);
    expect(w[0]!.message).toContain('3.0h');
  });

  it('soft-warns at 12h and is silent at 30h', () => {
    const soft = interferenceWarnings({ input: input([tempoEndingBefore(12)]), doc: heavyLegs, at: AT, otherPlanned: [] });
    expect(soft).toHaveLength(1);
    expect(soft[0]!.message.startsWith(SOFT_WARNING_PREFIX)).toBe(true);
    expect(interferenceWarnings({ input: input([tempoEndingBefore(30)]), doc: heavyLegs, at: AT, otherPlanned: [] })).toEqual([]);
  });

  it('treats exactly 6h as a warning and exactly 24h as a soft warning', () => {
    expect(interferenceWarnings({ input: input([tempoEndingBefore(6)]), doc: heavyLegs, at: AT, otherPlanned: [] })[0]!.message.startsWith(SOFT_WARNING_PREFIX)).toBe(false);
    expect(interferenceWarnings({ input: input([tempoEndingBefore(24)]), doc: heavyLegs, at: AT, otherPlanned: [] })[0]!.message.startsWith(SOFT_WARNING_PREFIX)).toBe(true);
  });

  it('ignores easy runs, rides and light leg days', () => {
    const easy = activity({ id: 'easy', type: 'run', startedAt: AT - 2 * HOUR - 30 * MIN, endedAt: AT - 2 * HOUR, intensityOverride: 'light' }); // SE 0.9
    const ride = activity({ id: 'ride', type: 'cycle', startedAt: AT - 3 * HOUR, endedAt: AT - 2 * HOUR, hrAvg: 170 });
    expect(interferenceWarnings({ input: input([easy, ride]), doc: heavyLegs, at: AT, otherPlanned: [] })).toEqual([]);
    expect(interferenceWarnings({ input: input([tempoEndingBefore(1)]), doc: lightLegs, at: AT, otherPlanned: [] })).toEqual([]);
  });

  it('counts a long but low-intensity run (100 min, SE 0.37) as long', () => {
    // HRr = (70-55)/135 = 0.111; TRIMP = 100 x 0.111 x 0.64 x e^0.2133 = 8.80; SE = 8.80/30 x 1.25 = 0.367 -> long (> 90 min)
    const long = activity({ id: 'long', type: 'run', startedAt: AT - 2 * HOUR - 100 * MIN, endedAt: AT - 2 * HOUR, hrAvg: 70 });
    expect(interferenceWarnings({ input: input([long]), doc: heavyLegs, at: AT, otherPlanned: [] })).toHaveLength(1);
  });

  it('reports only the closest run', () => {
    const w = interferenceWarnings({ input: input([tempoEndingBefore(20), tempoEndingBefore(2)]), doc: heavyLegs, at: AT, otherPlanned: [] });
    expect(w).toHaveLength(1);
    expect(w[0]!.message).toContain('2.0h');
  });

  it('also catches a run that happens after the planned start', () => {
    const after = activity({ id: 'after', type: 'run', startedAt: AT + 4 * HOUR, endedAt: AT + 4 * HOUR + 50 * MIN, hrAvg: 165 });
    expect(interferenceWarnings({ input: input([after]), doc: heavyLegs, at: AT, otherPlanned: [] })).toHaveLength(1);
  });
});

describe('runs inside the same session', () => {
  const withRun = (position: 'before' | 'after', minutes: number): TemplateDoc => {
    const run = { exercise_id: 'running-treadmill', sets: [{ type: 'normal' as const, duration_s: minutes * 60 }] };
    const legs = heavyLegs.blocks[1]!.items;
    return { v: 1, blocks: [{ kind: 'main', items: position === 'before' ? [run, ...legs] : [...legs, run] }] };
  };

  it('computes planned run minutes from duration or distance', () => {
    expect(plannedRunMinutes({ exercise_id: 'running-treadmill', sets: [{ type: 'normal', duration_s: 1800 }, { type: 'normal', distance_m: 5000 }] })).toBe(60); // 30 + 5000 x 0.36/60
    expect(plannedRunIsHardOrLong(50)).toBe(false); // 5 x 0.5 = 2.5
    expect(plannedRunIsHardOrLong(60)).toBe(true); // 6 x 0.5 = 3.0
    expect(plannedRunIsHardOrLong(91)).toBe(true);
  });

  it('warns when a run comes before heavy leg work (lift first, then run)', () => {
    expect(runBeforeLegs(withRun('before', 20), exercises)).toBe('running-treadmill');
    const w = interferenceWarnings({ input: input(), doc: withRun('before', 20), at: AT, otherPlanned: [] });
    expect(w).toHaveLength(1);
    expect(w[0]!.exercise_id).toBe('running-treadmill');
    expect(w[0]!.message).toContain('Lift first, then run');
  });

  it('allows an easy run after heavy legs and a warm-up jog', () => {
    expect(interferenceWarnings({ input: input(), doc: withRun('after', 20), at: AT, otherPlanned: [] })).toEqual([]);
    const jog: TemplateDoc = {
      v: 1,
      blocks: [{ kind: 'warmup', items: [{ exercise_id: 'running-treadmill', sets: [{ type: 'normal', duration_s: 600 }] }] }, heavyLegs.blocks[1]!],
    };
    expect(interferenceWarnings({ input: input(), doc: jog, at: AT, otherPlanned: [] })).toEqual([]);
  });

  it('warns (0h) for a hard run in the same heavy-leg session even after the lifting', () => {
    const w = interferenceWarnings({ input: input(), doc: withRun('after', 70), at: AT, otherPlanned: [] });
    expect(w).toHaveLength(1);
    expect(w[0]!.message).toContain('0.0h');
    expect(w[0]!.message.startsWith(SOFT_WARNING_PREFIX)).toBe(false);
  });

  it('does not treat a stationary bike as a run', () => {
    const bike: TemplateDoc = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'bicycling-stationary', sets: [{ type: 'normal', duration_s: 5400 }] }, ...heavyLegs.blocks[1]!.items] }] };
    expect(interferenceWarnings({ input: input(), doc: bike, at: AT, otherPlanned: [] })).toEqual([]);
  });
});

describe('planned runs near logged heavy leg sessions', () => {
  const runPlan = (minutes: number): TemplateDoc => ({
    v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'running-treadmill', sets: [{ type: 'normal', duration_s: minutes * 60 }] }] }],
  });
  /** A logged workout `hoursBefore` AT: `n` sets of the exercise, the last set 1 h after the start. */
  const logged = (workoutId: string, exerciseId: string, n: number, hoursBefore: number, rir: number | null = 2): EngineSet[] =>
    Array.from({ length: n }, (_, i) => {
      const start = AT - hoursBefore * HOUR;
      return {
        id: `${workoutId}-${i}`, workoutId, workoutStartedAt: start, exerciseId, at: start + ((i + 1) / n) * HOUR, sort: i,
        type: 'normal', side: null, weightKg: 100, addedKg: null, assistKg: null, reps: 5, holdS: null, durationS: null,
        distanceM: null, rir, rirEstimated: false, isMaxTest: false,
      };
    });
  const withSets = (sets: EngineSet[]) => engineInput({ exercises, sets });

  it('soft-warns a hard planned run 10h after a logged heavy leg session', () => {
    // 7 squat sets end 9 h before AT -> 9.0h gap
    const w = interferenceWarnings({ input: withSets(logged('legs', 'squat', 7, 10)), doc: runPlan(70), at: AT, otherPlanned: [] });
    expect(w).toHaveLength(1);
    expect(w[0]!.code).toBe('interference');
    expect(w[0]!.message.startsWith(SOFT_WARNING_PREFIX)).toBe(true);
    expect(w[0]!.message).toContain('9.0h');
  });

  it('warns within 6h, and ignores light, easy-RIR or old leg sessions and easy runs', () => {
    const near = interferenceWarnings({ input: withSets(logged('legs', 'squat', 6, 4)), doc: runPlan(70), at: AT, otherPlanned: [] });
    expect(near).toHaveLength(1);
    expect(near[0]!.message.startsWith(SOFT_WARNING_PREFIX)).toBe(false);
    const quiet = (sets: EngineSet[], minutes = 70) =>
      interferenceWarnings({ input: withSets(sets), doc: runPlan(minutes), at: AT, otherPlanned: [] });
    expect(quiet(logged('few', 'squat', 5, 4))).toEqual([]);
    expect(quiet(logged('easy', 'squat', 8, 4, 5))).toEqual([]);
    expect(quiet(logged('old', 'squat', 8, 30))).toEqual([]);
    expect(quiet(logged('bench', 'bench', 10, 4))).toEqual([]);
    expect(quiet(logged('legs', 'squat', 8, 4), 40)).toEqual([]);
  });
});
