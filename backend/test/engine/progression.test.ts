import { describe, expect, it } from 'vitest';
import { nextTarget } from '../../src/engine/progression';
import { exerciseSessions } from '../../src/engine/sessions';
import type { PlateInventory, TemplateTarget } from '../../src/engine/types';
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
      const actual = nextTarget(input.exercises.get(ex.id)!, sessions, (c.template ?? undefined) as TemplateTarget | undefined, input.plateInventory);
      expect(actual).toEqual(c.expected);
    });
  }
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
