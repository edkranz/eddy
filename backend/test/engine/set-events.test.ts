import { describe, expect, it } from 'vitest';
import { setEvents } from '../../src/engine/set-events';
import fixture from '../../src/engine/__fixtures__/set-events.json';
import { type FixtureEvent, type FixtureExercise, type FixtureSet, buildInput, toEvent } from './fixture-input';

// f = role(1|0.5) × E(RIR) × M_fail(1.2) × side(0.5); pool B += 0.3f when eccentric/negative/new.
// Each case's "why" field shows the arithmetic.
describe('setEvents', () => {
  const exercises = fixture.exercises as FixtureExercise[];
  for (const c of fixture.cases) {
    it(c.name, () => {
      const input = buildInput({ now: c.now, exercises, sets: c.sets as FixtureSet[] });
      const actual = setEvents(input);
      const expected = (c.expected as FixtureEvent[]).map(toEvent);
      expect(actual).toHaveLength(expected.length);
      expected.forEach((e, i) => {
        expect(actual[i]!.at).toBe(e.at);
        expect(actual[i]!.muscleId).toBe(e.muscleId);
        expect(actual[i]!.poolA).toBeCloseTo(e.poolA, 9);
        expect(actual[i]!.poolB).toBeCloseTo(e.poolB, 9);
        expect(actual[i]!.hardSets).toBeCloseTo(e.hardSets, 9);
      });
    });
  }
});
