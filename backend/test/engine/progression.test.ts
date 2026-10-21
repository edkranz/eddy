import { describe, expect, it } from 'vitest';
import { DEFAULT_STACK_INCREMENT_KG, loadGrid, nextTarget } from '../../src/engine/progression';
import { exerciseSessions } from '../../src/engine/sessions';
import type { PlateInventory, TemplateTarget } from '../../src/engine/types';
import type { ExerciseSettings } from '../../src/shared/exercise-settings';
import fixture from '../../src/engine/__fixtures__/progression.json';
import { type FixtureExercise, type FixtureSet, buildInput } from './fixture-input';

// Double progression (spec §7.3). Each case's "why" shows the arithmetic.
describe('nextTarget', () => {
  for (const c of fixture.cases) {
    it(`${c.name} (${c.why})`, () => {
      const ex = c.exercise as FixtureExercise;
      const input = buildInput({
        now: fixture.now, exercises: [ex], sets: c.sets as FixtureSet[],
        ...(c.inventory ? { plateInventory: c.inventory as PlateInventory } : {}),
      });
      const sessions = exerciseSessions(input.sets, ex.id, input.now);
      const settings = (c as { settings?: Partial<ExerciseSettings> }).settings;
      const actual = nextTarget(
        input.exercises.get(ex.id)!, sessions, (c.template ?? undefined) as TemplateTarget | undefined, input.plateInventory,
        settings ? exerciseSettings(ex.id, settings) : undefined,
      );
      expect(actual).toEqual(c.expected);
    });
  }
});

export function exerciseSettings(exerciseId: string, over: Partial<ExerciseSettings> = {}): ExerciseSettings {
  return {
    exerciseId, repsMin: null, repsMax: null, loadIncrementKg: null, ignoreNextTarget: false, suppressWarnings: [],
    preference: null, maxTestIntervalDays: null, reason: null, ...over,
  };
}

// A setting that sets only one bound keeps the other from the template (or the default).
describe('nextTarget rep range from a partial exercise setting', () => {
  const bench: FixtureExercise = {
    id: 'barbell-bench-press', equipment: ['barbell'], muscles: [{ muscleId: 'chest', role: 'primary' }],
  };
  const run = (settings: Partial<ExerciseSettings>, template?: TemplateTarget) => {
    const sets: FixtureSet[] = [0, 1, 2].map((i) => ({
      id: `s${i}`, workoutId: 'w1', workoutStartedAt: '2026-09-29T07:00:00.000Z', exerciseId: bench.id, sort: i,
      weightKg: 80, reps: 8, rir: 2,
    }));
    const input = buildInput({ now: fixture.now, exercises: [bench], sets });
    const sessions = exerciseSessions(input.sets, bench.id, input.now);
    return nextTarget(input.exercises.get(bench.id)!, sessions, template, input.plateInventory, exerciseSettings(bench.id, settings));
  };

  it('repsMax alone keeps the default minimum (6-12)', () => {
    expect(run({ repsMax: 12 })).toMatchObject({ reps_min: 6, reps_max: 12, rep_range_source: 'exercise_setting' });
  });

  it('repsMin alone keeps the template maximum (7-12)', () => {
    const t: TemplateTarget = { repsMin: 8, repsMax: 12, holdS: null, rirTarget: null };
    expect(run({ repsMin: 7 }, t)).toMatchObject({ reps_min: 7, reps_max: 12, rep_range_source: 'exercise_setting' });
  });

  it('a lone bound that crosses the other lowers or lifts it (repsMin 12 against the default 6-10 gives 12-12)', () => {
    expect(run({ repsMin: 12 })).toMatchObject({ reps_min: 12, reps_max: 12 });
  });
});

// Hevy logs some negatives as timed sets (duration_s, no reps). Such sets carry no rep count, so they must not
// become 0-rep targets (the imported pull-up-negative showed reps [1, 0, 0]).
describe('nextTarget ignores sets without reps or hold', () => {
  const negative: FixtureExercise = {
    id: 'pull-up-negative', category: 'calisthenics', mechanic: 'compound', equipment: ['pull_up_bar'],
    trackingType: 'bodyweight_reps', muscles: [{ muscleId: 'lats', role: 'primary' }],
  };
  const run = (ex: FixtureExercise, sets: FixtureSet[]) => {
    const input = buildInput({ now: fixture.now, exercises: [ex], sets });
    for (const [i, f] of sets.entries()) input.sets[i]!.durationS = (f as FixtureSet & { durationS?: number }).durationS ?? null;
    const sessions = exerciseSessions(input.sets, ex.id, input.now);
    return nextTarget(input.exercises.get(ex.id)!, sessions, undefined, input.plateInventory);
  };
  const set = (id: string, w: string, at: string, extra: Partial<FixtureSet> & { durationS?: number }) =>
    ({ id, workoutId: w, workoutStartedAt: at, exerciseId: 'pull-up-negative', rir: 2, ...extra });

  it('a latest session of timed-only sets falls back to the last session with reps (5 -> 6, range 6-10)', () => {
    const actual = run(negative, [
      set('a', 'w1', '2026-09-07T09:05:00.000Z', { reps: 5 }),
      set('b', 'w2', '2026-09-09T20:54:00.000Z', { reps: null, durationS: 10 }),
      set('c', 'w2', '2026-09-09T20:54:00.000Z', { reps: null, durationS: 10, sort: 2 }),
      set('d', 'w2', '2026-09-09T20:54:00.000Z', { reps: 0, sort: 3 }),
    ]);
    expect(actual?.action).toBe('add_rep');
    expect(actual?.reps).toEqual([6]);
  });

  it('zero-rep sets are dropped from a session that also has real sets', () => {
    const actual = run(negative, [
      set('a', 'w1', '2026-09-07T09:05:00.000Z', { reps: 5 }),
      set('b', 'w1', '2026-09-07T09:05:00.000Z', { reps: 0, sort: 2 }),
      set('c', 'w1', '2026-09-07T09:05:00.000Z', { reps: null, sort: 3 }),
    ]);
    expect(actual?.reps).toEqual([6]);
  });

  it('no session with reps at all gives no target', () => {
    expect(run(negative, [set('b', 'w2', '2026-09-09T20:54:00.000Z', { reps: null, durationS: 10 })])).toBeNull();
  });

  it('holds without a hold time are dropped the same way', () => {
    const lsit: FixtureExercise = { ...negative, id: 'pull-up-negative', trackingType: 'hold' };
    const actual = run(lsit, [
      set('a', 'w1', '2026-09-07T09:05:00.000Z', { holdS: 20 }),
      set('b', 'w2', '2026-09-09T20:54:00.000Z', { holdS: 0 }),
    ]);
    expect(actual?.hold_s).toEqual([22]);
  });
});

describe('loadGrid: a cable or machine step of 0 falls back to the default', () => {
  const ex = (equipment: string[]) => ({ id: 'x', equipment } as unknown as Parameters<typeof loadGrid>[0]);
  const inv: PlateInventory = { barKg: 20, plates: [], cableIncrementKg: 0, machineIncrementKg: 0 };
  it('never divides by a zero step', () => {
    expect(loadGrid(ex(['cable']), inv)).toEqual({ base: 0, step: DEFAULT_STACK_INCREMENT_KG });
    expect(loadGrid(ex(['machine']), inv)).toEqual({ base: 0, step: DEFAULT_STACK_INCREMENT_KG });
    expect(loadGrid(ex(['cable']), { ...inv, cableIncrementKg: 5 })).toEqual({ base: 0, step: 5 });
  });
});
