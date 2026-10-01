import { describe, expect, it } from 'vitest';
import { HOUR_MS } from '../../src/engine/params';
import { readyAt, recoveryAt } from '../../src/engine/recovery';
import type { MuscleParams, TrainingStatus } from '../../src/engine/types';
import fixture from '../../src/engine/__fixtures__/recovery.json';
import { type FixtureEvent, ms, toEvent } from './fixture-input';

const muscles = fixture.muscles as Record<string, MuscleParams>;

// recovery = 100 × max(0, 1 − (Σ A·e^(−Δ/τ_eff) + Σ B·e^(−Δ/60h)) / C); τ_eff = τ × 0.85 | 1.3
describe('recoveryAt', () => {
  for (const c of fixture.recoveryAt) {
    it(`${c.name} (${c.why})`, () => {
      const events = (c.events as FixtureEvent[]).map(toEvent);
      const actual = recoveryAt(events, muscles[c.muscle]!, ms(c.t), c.status as TrainingStatus);
      expect(actual).toBeCloseTo(c.expected, 3);
    });
  }
});

describe('readyAt', () => {
  for (const c of fixture.readyAt) {
    it(`${c.name} (${c.why})`, () => {
      const events = (c.events as FixtureEvent[]).map(toEvent);
      const from = ms(c.from);
      const actual = readyAt(events, muscles[c.muscle]!, from, c.status as TrainingStatus, c.threshold);
      if (c.expectedHoursAfterFrom === null) {
        expect(actual).toBeNull();
        return;
      }
      const expected = from + c.expectedHoursAfterFrom * HOUR_MS;
      expect(actual).not.toBeNull();
      // bisection returns the upper bracket: never early, at most 60 s late (+1 s for fixture rounding)
      expect(actual!).toBeGreaterThanOrEqual(expected - 1_000);
      expect(actual! - expected).toBeLessThanOrEqual(61_000);
    });
  }
});
