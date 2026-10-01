import { describe, expect, it } from 'vitest';
import fixture from '../src/engine/__fixtures__/cardio-trimp.json';
import { activityLoad, bandForPaceRatio, isHardOrLong, medianPace, paceSPerM, type HrParams } from '../src/engine/cardio';
import type { EngineActivity } from '../src/engine/types';
import { activity, DAY, MIN, NOW } from './engine-input';

interface TrimpCase {
  name: string; minutes: number; hr_avg: number; hr_rest: number; hr_max: number;
  sex: 'male' | 'female' | null; expected: { se: number };
}
const cases = fixture.cases as unknown as TrimpCase[];
const HR: HrParams = { hrRest: 55, hrMax: 190, sex: 'male' };
const run = (id: string, minutes: number, extra: Partial<EngineActivity> = {}) =>
  activity({ id, type: 'run', startedAt: NOW - 2 * DAY, endedAt: NOW - 2 * DAY + minutes * MIN, ...extra });

describe('activityLoad with HR (fixtures)', () => {
  for (const c of cases) {
    it(c.name, () => {
      const a = run(c.name, c.minutes, { hrAvg: c.hr_avg });
      const load = activityLoad(a, { hrRest: c.hr_rest, hrMax: c.hr_max, sex: c.sex }, []);
      expect(load.method).toBe('trimp');
      expect(load.se).toBeCloseTo(c.expected.se, 3);
    });
  }
});

describe('activityLoad without usable HR', () => {
  it('override hard, 50 min: SE = 50/10 x 0.75 = 3.75', () => {
    const load = activityLoad(run('o1', 50, { intensityOverride: 'hard', hrAvg: 120 }), HR, []);
    expect(load).toMatchObject({ method: 'override', band: 'tempo', long: false });
    expect(load.se).toBeCloseTo(3.75, 10);
  });

  it('override light, 100 min: SE = 100/10 x 0.3 x 1.25 = 3.75', () => {
    const load = activityLoad(run('o2', 100, { intensityOverride: 'light' }), HR, []);
    expect(load.long).toBe(true);
    expect(load.se).toBeCloseTo(3.75, 10);
  });

  it('pace faster than median -> tempo: 40 min 8 km vs median 0.36 s/m', () => {
    // history paces: 0.35, 0.36, 0.36, 0.37 s/m -> median (0.36 + 0.36)/2 = 0.36
    const history = [0.35, 0.36, 0.36, 0.37].map((p, i) =>
      activity({ id: `h${i}`, type: 'run', startedAt: NOW - (10 + i) * DAY, endedAt: NOW - (10 + i) * DAY + 30 * MIN, distanceM: (30 * 60) / p }),
    );
    const a = run('p1', 40, { distanceM: 8000 }); // pace 2400/8000 = 0.30 -> ratio 0.8333 -> tempo (0.75)
    expect(medianPace(history, a)).toBeCloseTo(0.36, 10);
    const load = activityLoad(a, { hrRest: null, hrMax: null, sex: null }, history);
    expect(load).toMatchObject({ method: 'pace', band: 'tempo' });
    expect(load.se).toBeCloseTo(3.0, 10); // 40/10 x 0.75
    expect(isHardOrLong(load)).toBe(true); // SE >= 3
  });

  it('pace at median -> easy', () => {
    const history = [0, 1, 2].map((i) =>
      activity({ id: `e${i}`, type: 'run', startedAt: NOW - (5 + i) * DAY, endedAt: NOW - (5 + i) * DAY + 30 * MIN, distanceM: 5000 }),
    );
    const load = activityLoad(run('p2', 30, { distanceM: 5000 }), HR, history);
    expect(load).toMatchObject({ method: 'pace', band: 'easy' });
    expect(load.se).toBeCloseTo(0.9, 10); // 30/10 x 0.3
  });

  it('fewer than 3 earlier same-type activities -> default steady', () => {
    const history = [activity({ id: 'x', type: 'run', startedAt: NOW - 5 * DAY, endedAt: NOW - 5 * DAY + 30 * MIN, distanceM: 5000 })];
    const load = activityLoad(run('d1', 30, { distanceM: 6000 }), { hrRest: null, hrMax: null, sex: null }, history);
    expect(load).toMatchObject({ method: 'default', band: 'steady' });
    expect(load.se).toBeCloseTo(1.5, 10);
  });

  it('median ignores other types, later activities and the activity itself', () => {
    const a = run('self', 30, { distanceM: 5000 });
    const history = [
      a,
      activity({ id: 'walk', type: 'walk', startedAt: NOW - 3 * DAY, endedAt: NOW - 3 * DAY + 60 * MIN, distanceM: 5000 }),
      activity({ id: 'later', type: 'run', startedAt: NOW, endedAt: NOW + 30 * MIN, distanceM: 5000 }),
    ];
    expect(medianPace(history, a)).toBeNull();
  });

  it('exactly 90 min is not long; 91 min is', () => {
    const noHr = { hrRest: null, hrMax: null, sex: null };
    expect(activityLoad(run('l90', 90), noHr, []).long).toBe(false);
    expect(activityLoad(run('l90', 90), noHr, []).se).toBeCloseTo(4.5, 10); // 9 x 0.5
    const l91 = activityLoad(run('l91', 91), noHr, []);
    expect(l91.long).toBe(true);
    expect(l91.se).toBeCloseTo(5.6875, 10); // 9.1 x 0.5 x 1.25
  });

  it('falls back when HR is unusable', () => {
    const below = activityLoad(run('b', 30, { hrAvg: 50 }), HR, []);
    expect(below.method).toBe('default');
    const noRest = activityLoad(run('c', 30, { hrAvg: 150 }), { hrRest: null, hrMax: 190, sex: 'male' }, []);
    expect(noRest.method).toBe('default');
  });

  it('never returns NaN or a negative SE', () => {
    const weird = activity({ id: 'w', type: 'run', startedAt: NOW, endedAt: NOW - MIN, distanceM: 0, hrAvg: Number.NaN });
    const load = activityLoad(weird, HR, []);
    expect(Number.isFinite(load.se)).toBe(true);
    expect(load.se).toBeGreaterThanOrEqual(0);
  });
});

describe('bands and pace', () => {
  it('maps pace ratios to bands at the documented edges', () => {
    expect(bandForPaceRatio(1.2)).toBe('easy');
    expect(bandForPaceRatio(0.96)).toBe('easy');
    expect(bandForPaceRatio(0.9599)).toBe('steady');
    expect(bandForPaceRatio(0.9)).toBe('steady');
    expect(bandForPaceRatio(0.8999)).toBe('tempo');
    expect(bandForPaceRatio(0.8)).toBe('tempo');
    expect(bandForPaceRatio(0.7999)).toBe('intervals');
  });
  it('pace is null without distance or duration', () => {
    expect(paceSPerM(activity({ id: 'n', type: 'run', startedAt: NOW, endedAt: NOW + MIN }))).toBeNull();
    expect(paceSPerM(activity({ id: 'n', type: 'run', startedAt: NOW, endedAt: NOW, distanceM: 100 }))).toBeNull();
  });
});
