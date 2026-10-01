import { describe, expect, it } from 'vitest';
import { activitiesSummary7d } from '../src/engine/cardio';
import { allEvents } from '../src/engine/events';
import { computeTrainingState } from '../src/engine/state';
import { TrainingState } from '../src/shared/training-state';
import { activity, DAY, engineInput, HOUR, MIN, NOW } from './engine-input';

// The "done when" run: 50 min tempo, HR 165 (rest 55, max 190) -> SE 4.154485, ended 1 h before NOW.
const tempoRun = activity({
  id: 'r1', type: 'run', startedAt: NOW - HOUR - 50 * MIN, endedAt: NOW - HOUR, distanceM: 10000, hrAvg: 165, ascentM: 120,
});

describe('computeTrainingState with activities', () => {
  it('a run lowers calves recovery into the orange band and leaves biceps untouched', () => {
    const state = computeTrainingState(engineInput({ activities: [tempoRun] }));
    const calves = state.muscles.find((m) => m.id === 'calves')!;
    const biceps = state.muscles.find((m) => m.id === 'biceps')!;
    // Hand check: pool A 4.1545 x e^(-1/(24 x 0.85)) = 3.9557, pool B 0.18 x e^(-1/60) = 0.1770;
    // recovery = 100 x (1 - 4.1327/8) = 48.3
    expect(calves.recovery_pct).toBeGreaterThan(40);
    expect(calves.recovery_pct).toBeLessThan(60);
    expect(biceps.recovery_pct).toBe(100);
    expect(() => TrainingState.parse(state)).not.toThrow();
  });

  it('activities do not add weekly hard sets', () => {
    const state = computeTrainingState(engineInput({ activities: [tempoRun] }));
    expect(state.muscles.find((m) => m.id === 'calves')!.weekly_hard_sets).toBe(0);
  });

  it('allEvents includes activity events', () => {
    expect(allEvents(engineInput({ activities: [tempoRun] })).some((e) => e.muscleId === 'calves')).toBe(true);
  });
});

describe('activitiesSummary7d', () => {
  const hardRun = activity({ id: 'h', type: 'run', startedAt: NOW - 2 * DAY, endedAt: NOW - 2 * DAY + 50 * MIN, distanceM: 10000, hrAvg: 165 });
  const easyRun = activity({ id: 'e', type: 'run', startedAt: NOW - 5 * DAY, endedAt: NOW - 5 * DAY + 30 * MIN, distanceM: 5000 });
  const oldRun = activity({ id: 'o', type: 'run', startedAt: NOW - 9 * DAY, endedAt: NOW - 9 * DAY + 60 * MIN, distanceM: 12000, intensityOverride: 'hard' });
  const walk = activity({ id: 'w', type: 'walk', startedAt: NOW - 3 * DAY, endedAt: NOW - 3 * DAY + 60 * MIN, distanceM: 5000 });

  it('sums runs in the last 7 x 24h and reports the latest hard run', () => {
    const s = activitiesSummary7d(engineInput({ activities: [hardRun, easyRun, oldRun, walk] }));
    // 10 km + 5 km = 15.0 km; 50 + 30 = 80 min; latest hard run = hardRun (SE 4.15)
    expect(s).toEqual({ run_km: 15, run_min: 80, last_hard_run_at: new Date(NOW - 2 * DAY).toISOString() });
  });

  it('looks back past 7 days for the last hard run', () => {
    // easyRun: default steady 30 min -> SE 1.5 (not hard); oldRun override hard 60 min -> SE 4.5
    const s = activitiesSummary7d(engineInput({ activities: [easyRun, oldRun] }));
    expect(s.last_hard_run_at).toBe(new Date(NOW - 9 * DAY).toISOString());
    expect(s.run_km).toBe(5);
  });

  it('is zeroed with no runs', () => {
    expect(activitiesSummary7d(engineInput())).toEqual({ run_km: 0, run_min: 0, last_hard_run_at: null });
  });
});
