import { describe, expect, it } from 'vitest';
import {
  e1rmStalled, e1rmTrend, noDeloadIn8Weeks, recoveryNotRebounding, rirDrift, sessionBestE1rm, sessionPerformance,
} from '../../src/engine/deload';
import { DAY_MS } from '../../src/engine/params';
import { exerciseSessions } from '../../src/engine/sessions';
import { setEvents } from '../../src/engine/set-events';
import type { MuscleParams } from '../../src/engine/types';
import fixture from '../../src/engine/__fixtures__/deload.json';
import { type FixtureExercise, type FixtureSet, buildInput, ms } from './fixture-input';

const exercises = fixture.exercises as FixtureExercise[];
const chest = fixture.chest as MuscleParams;

describe('e1RM trend, stall and RIR drift', () => {
  for (const c of fixture.progress) {
    it(`${c.name} (${c.why})`, () => {
      const exerciseId = (c as { exercise?: string }).exercise ?? 'barbell-bench-press';
      const input = buildInput({
        now: fixture.now, exercises, sets: c.sets as FixtureSet[],
        bodyweightKg: (c as { bodyweightKg?: number }).bodyweightKg ?? null,
      });
      const ex = input.exercises.get(exerciseId)!;
      const sessions = exerciseSessions(input.sets, exerciseId, input.now);
      const bests = sessions.map((s) => sessionBestE1rm(s, ex, input.bodyweightKg));
      expect(bests).toEqual(c.expected.bests);
      expect(e1rmTrend(bests)).toBe(c.expected.trend);
      expect(e1rmStalled(sessions.map((s) => sessionPerformance(s, ex, input.bodyweightKg)))).toBe(c.expected.stalled);
      expect(rirDrift(sessions)).toBe(c.expected.drift);
    });
  }
});

describe('recoveryNotRebounding (chest, trained, τ_eff 25.5h, C 8)', () => {
  for (const c of fixture.rebound) {
    it(`${c.name} (${c.why})`, () => {
      const input = buildInput({ now: fixture.now, exercises, sets: c.sets as FixtureSet[], muscles: [chest] });
      const events = setEvents(input);
      expect(recoveryNotRebounding(events, input.sets, input.exercises, chest, 'trained', input.now)).toBe(c.expected);
    });
  }
});

describe('noDeloadIn8Weeks', () => {
  for (const c of fixture.noDeload) {
    it(`${c.name} (${c.why})`, () => {
      const now = ms(fixture.now);
      // Block k covers (now − (k+1)·7d, now − k·7d]; put block k's sets 1 day inside it.
      const events = c.weeklySets.flatMap((n, k) =>
        Array.from({ length: n }, () => ({ at: now - k * 7 * DAY_MS - DAY_MS, muscleId: 'chest', poolA: 0.8, poolB: 0, hardSets: 1 })));
      expect(noDeloadIn8Weeks(events, now)).toBe(c.expected);
    });
  }
});
