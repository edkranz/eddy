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
