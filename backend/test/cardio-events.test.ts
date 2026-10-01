import { describe, expect, it } from 'vitest';
import fixture from '../src/engine/__fixtures__/cardio-events.json';
import { activityEvents, effectiveDescentM, muscleWeights, repeatedBoutFactor } from '../src/engine/cardio';
import { activity, DAY, engineInput, fromJson, HOUR, MIN, NOW, type ActivityJson } from './engine-input';

interface EventCase {
  name: string;
  arithmetic: string;
  activities: ActivityJson[];
  target: string | null;
  expected: Record<string, [number, number]>;
}
const cases = fixture.cases as unknown as EventCase[];

describe('activityEvents fixtures', () => {
  for (const c of cases) {
    it(c.name, () => {
      const input = engineInput({
        now: Date.parse(fixture.now),
        hrRest: fixture.hr.hr_rest,
        hrMax: fixture.hr.hr_max,
        sex: 'male',
        activities: c.activities.map(fromJson),
      });
      const events = activityEvents(input);
      if (c.target === null) {
        expect(events).toEqual([]);
        return;
      }
      const end = Date.parse(c.activities.find((a) => a.id === c.target)!.ended_at);
      const mine = events.filter((e) => e.at === end);
      expect(mine.map((e) => e.muscleId).sort()).toEqual(Object.keys(c.expected).sort());
      for (const e of mine) {
        const [poolA, poolB] = c.expected[e.muscleId]!;
        expect(e.poolA).toBeCloseTo(poolA, 5);
        expect(e.poolB).toBeCloseTo(poolB, 5);
        expect(e.hardSets).toBe(0);
      }
    });
  }
});

describe('descent helpers', () => {
  it('prefers descent, falls back to ascent, and never goes negative', () => {
    const base = { id: 'd', type: 'run' as const, startedAt: NOW, endedAt: NOW + 30 * MIN };
    expect(effectiveDescentM(activity({ ...base, ascentM: 50, descentM: 80 }))).toBe(80);
    expect(effectiveDescentM(activity({ ...base, ascentM: 50 }))).toBe(50);
    expect(effectiveDescentM(activity({ ...base, descentM: -10 }))).toBe(0);
    expect(effectiveDescentM(activity(base))).toBe(0);
  });

  it('ramps the repeated-bout factor 1 -> 0.5 over 0..3 hilly runs', () => {
    const hilly = (i: number) => activity({ id: `h${i}`, type: 'run', startedAt: NOW - (i + 1) * DAY, endedAt: NOW - (i + 1) * DAY + 30 * MIN, descentM: 120 });
    const target = activity({ id: 't', type: 'run', startedAt: NOW, endedAt: NOW + 30 * MIN, descentM: 120 });
    expect(repeatedBoutFactor(target, [target])).toBe(1);
    expect(repeatedBoutFactor(target, [target, hilly(0)])).toBeCloseTo(5 / 6, 10);
    expect(repeatedBoutFactor(target, [target, hilly(0), hilly(1), hilly(2), hilly(3)])).toBe(0.5);
    const flat = activity({ id: 'f', type: 'run', startedAt: NOW - DAY, endedAt: NOW - DAY + 30 * MIN, descentM: 99 });
    expect(repeatedBoutFactor(target, [target, flat])).toBe(1);
  });

  it('has no weights for swim, yoga, flexibility or other', () => {
    for (const t of ['swim', 'yoga', 'flexibility', 'other'] as const) expect(muscleWeights(t)).toEqual({});
  });

  it('returns events sorted by time', () => {
    const acts = [
      activity({ id: 'b', type: 'run', startedAt: NOW - 1 * DAY, endedAt: NOW - 1 * DAY + 30 * MIN }),
      activity({ id: 'a', type: 'run', startedAt: NOW - 3 * DAY, endedAt: NOW - 3 * DAY + 30 * MIN }),
    ];
    const at = activityEvents(engineInput({ activities: acts })).map((e) => e.at);
    expect(at).toEqual([...at].sort((x, y) => x - y));
  });

  it('ignores activities that start in the future', () => {
    const future = activity({ id: 'fut', type: 'run', startedAt: NOW + HOUR, endedAt: NOW + 2 * HOUR });
    expect(activityEvents(engineInput({ activities: [future] }))).toEqual([]);
  });
});
