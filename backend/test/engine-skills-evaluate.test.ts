import { describe, expect, it } from 'vitest';
import { activeGoalsBySkill, evaluateGoal, evaluateSkills, toSkillSummary } from '../src/engine/skills';
import {
  DAY,
  HOLD15,
  HOUR,
  T0,
  asEngineSets,
  engineInput,
  goal,
  linearSkill,
  measurement,
  session,
  skill,
} from '../src/engine/__fixtures__/skills';

const opts = { now: T0, timezone: 'Australia/Sydney', bodyweightKg: 80 };
const lever = linearSkill('lever', 4, HOLD15);
const atS2 = (history: [string, number][] = [['lever-s1', T0 - 60 * DAY], ['lever-s2', T0 - 30 * DAY]]) =>
  goal(lever, 'lever-s2', { history });

describe('evaluateGoal: set-based steps', () => {
  it("counts sets of the step's alternate exercises (alt_exercise_ids)", () => {
    const sq = linearSkill('sq', 2, { type: 'reps', sets: 3, target: 8, alt_exercise_ids: ['sq-alt'] });
    const sets = [...session('sq-alt', T0 - 3 * DAY, [8, 8, 8], 'reps'), ...session('sq-alt', T0 - DAY, [9, 8, 8], 'reps')];
    expect(evaluateGoal(goal(sq, 'sq-s1'), sets, [], opts)).toMatchObject({ progressPct: 100, readyToAdvance: true });
    expect(evaluateGoal(goal(sq, 'sq-s1'), session('other', T0 - DAY, [9, 9, 9], 'reps'), [], opts).progressPct).toBe(0);
  });

  it('is ready to advance when the criterion is met in 2 of the last 3 sessions', () => {
    const sets = [
      ...session('lever-ex2', T0 - 6 * DAY, [11, 11, 11]),
      ...session('lever-ex2', T0 - 3 * DAY, [15, 15, 15]),
      ...session('lever-ex2', T0 - DAY, [15, 16, 15]),
    ];
    const e = evaluateGoal(atS2(), sets, [], opts);
    expect(e).toMatchObject({
      currentStepId: 'lever-s2', nextStepId: 'lever-s3', progressPct: 100, readyToAdvance: true, stalled: false, trend: 'up',
    });
    expect(e.history.map((h) => h.met)).toEqual([false, true, true]);
    expect(e.bestRecent?.at).toBe(T0 - DAY);
  });

  it('is not ready with only one met session among the last three', () => {
    const sets = [
      ...session('lever-ex2', T0 - 5 * DAY, [15, 15, 15]),
      ...session('lever-ex2', T0 - 3 * DAY, [12, 12, 12]),
      ...session('lever-ex2', T0 - DAY, [13, 13, 13]),
    ];
    const e = evaluateGoal(atS2(), sets, [], opts);
    expect(e.readyToAdvance).toBe(false);
    expect(e.progressPct).toBe(100);
  });

  it('only uses sessions inside the 56-day window', () => {
    const sets = [
      ...session('lever-ex2', T0 - 70 * DAY, [15, 15, 15]),
      ...session('lever-ex2', T0 - 65 * DAY, [15, 15, 15]),
      ...session('lever-ex2', T0 - 2 * DAY, [10, 10, 10]),
    ];
    const e = evaluateGoal(atS2(), sets, [], opts);
    expect(e).toMatchObject({ readyToAdvance: false, progressPct: 67 });
    expect(e.history).toHaveLength(1);
  });

  it('ignores other exercises, future sets and warm-up-only workouts', () => {
    const sets = [
      ...session('lever-ex3', T0 - DAY, [15, 15, 15]),
      ...session('lever-ex2', T0 + DAY, [15, 15, 15]),
      ...session('lever-ex2', T0 - 2 * DAY, [15, 15, 15], 'holdS', { type: 'warmup' }),
    ];
    expect(evaluateGoal(atS2(), sets, [], opts)).toMatchObject({ progressPct: 0, bestRecent: null, history: [] });
  });
});

describe('evaluateGoal: stalled', () => {
  const flat = [
    ...session('lever-ex2', T0 - 35 * DAY, [12, 12, 12]),
    ...session('lever-ex2', T0 - 25 * DAY, [12, 12, 12]),
    ...session('lever-ex2', T0 - 10 * DAY, [12, 12, 12]),
    ...session('lever-ex2', T0 - 3 * DAY, [11, 11, 11]),
  ];
  const heldSince40 = () => atS2([['lever-s2', T0 - 40 * DAY]]);

  it('flags no improvement in 3 weeks on a step held for 3+ weeks', () => {
    expect(evaluateGoal(heldSince40(), flat, [], opts).stalled).toBe(true);
  });

  it('does not flag when the last 3 weeks beat the earlier best', () => {
    const better = [...flat, ...session('lever-ex2', T0 - DAY, [13, 13, 13])];
    expect(evaluateGoal(heldSince40(), better, [], opts).stalled).toBe(false);
  });

  it('does not flag a step taken on less than 3 weeks ago', () => {
    expect(evaluateGoal(atS2([['lever-s2', T0 - 10 * DAY]]), flat, [], opts).stalled).toBe(false);
  });

  it('does not flag when there were no sessions in the last 3 weeks', () => {
    const old = flat.filter((s) => s.at < T0 - 21 * DAY);
    expect(evaluateGoal(heldSince40(), old, [], opts).stalled).toBe(false);
  });
});

describe('evaluateGoal: trend', () => {
  const cases: [number[], 'up' | 'flat' | 'down'][] = [
    [[12, 12, 9], 'down'],
    [[12, 12, 12], 'flat'],
    [[9, 12, 14], 'up'],
  ];
  it.each(cases)('%j → %s', (values, trend) => {
    const sets = values.flatMap((v, i) => session('lever-ex2', T0 - (5 - i) * DAY, [v, v, v]));
    expect(evaluateGoal(atS2(), sets, [], opts).trend).toBe(trend);
  });

  it('is null with fewer than 2 sessions', () => {
    expect(evaluateGoal(atS2(), session('lever-ex2', T0 - DAY, [12, 12, 12]), [], opts).trend).toBeNull();
  });
});

describe('evaluateGoal: measurement and self-assessed steps', () => {
  const splits = skill(
    'splits',
    [
      { id: 'splits-30', sort: 1, exerciseId: 'front-split-stretch', name: '30', requires: [],
        criterion: { type: 'measurement', metric: 'hip_to_floor', unit: 'cm', comparator: 'lte', target: 30 } },
      { id: 'splits-15', sort: 2, exerciseId: 'front-split-stretch', name: '15', requires: ['splits-30'],
        criterion: { type: 'measurement', metric: 'hip_to_floor', unit: 'cm', comparator: 'lte', target: 15 } },
      { id: 'splits-held', sort: 3, exerciseId: null, name: 'held', requires: ['splits-15'],
        criterion: { type: 'self_assessed', description: 'Held 60 s.' } },
    ],
    { kind: 'flexibility' },
  );
  const g = goal(splits, 'splits-15', { history: [['splits-30', T0 - 60 * DAY], ['splits-15', T0 - 20 * DAY]] });
  const m = (value: number, daysAgo: number, hours = 0) => measurement('splits', 'hip_to_floor', value, T0 - daysAgo * DAY + hours * HOUR);
  const base = [m(35, 40), m(30, 21), m(24, 10), m(20, 5), m(18, 2)];

  it('scores progress from the value when the step started', () => {
    const e = evaluateGoal(g, [], base, opts);
    expect(e).toMatchObject({ progressPct: 80, readyToAdvance: false, trend: 'up' });
    expect(e.bestRecent?.summary).toBe('18 cm (target ≤ 15 cm)');
  });

  it('is ready when two of the last three days meet the target', () => {
    expect(evaluateGoal(g, [], [...base, m(15, 1), m(14, 0.2)], opts)).toMatchObject({ progressPct: 100, readyToAdvance: true });
  });

  it("keeps one session per local day with that day's best value, whatever the insertion order", () => {
    const sameDay = [m(17, 1, 1), m(16, 1, 4), m(15, 1, 8)];
    const e = evaluateGoal(g, [], [...sameDay.reverse(), ...base], opts);
    expect(e.history).toHaveLength(6);
    expect(e.history.at(-1)?.summary).toBe('15 cm (target ≤ 15 cm)');
  });

  it('splits measurements either side of local midnight into two days', () => {
    // 23:00 on 29 Sep and 01:00 on 30 Sep in Sydney, two hours apart.
    expect(evaluateGoal(g, [], [m(16, 1, -8), m(16, 1, -6)], opts).history).toHaveLength(2);
  });

  it('reports nothing without measurements of the metric', () => {
    const other = measurement('splits', 'straddle_angle', 120, T0 - DAY, { unit: 'deg' });
    expect(evaluateGoal(g, [], [other], opts)).toMatchObject({ progressPct: 0, bestRecent: null, history: [] });
  });

  it('does nothing for self-assessed steps', () => {
    expect(evaluateGoal(goal(splits, 'splits-held'), [], base, opts)).toMatchObject({
      progressPct: 0, readyToAdvance: false, stalled: false, trend: null, nextStepId: null,
    });
  });
});

describe('evaluateGoal: missing steps and advances', () => {
  it('treats an unknown current step as no step', () => {
    const e = evaluateGoal(goal(lever, 'lever-retired'), session('lever-ex1', T0 - DAY, [15, 15, 15]), [], opts);
    expect(e).toMatchObject({ currentStepId: null, nextStepId: 'lever-s1', progressPct: 0, readyToAdvance: false, stalled: false });
  });

  it('points a goal with no current step at the first step', () => {
    expect(evaluateGoal(goal(lever, null), [], [], opts).nextStepId).toBe('lever-s1');
  });

  it('counts forward moves in the last 14 days', () => {
    const three = goal(lever, 'lever-s3', { history: [['lever-s1', T0 - 20 * DAY], ['lever-s2', T0 - 10 * DAY], ['lever-s3', T0 - 3 * DAY]] });
    const back = goal(lever, 'lever-s1', { history: [['lever-s1', T0 - 20 * DAY], ['lever-s2', T0 - 10 * DAY], ['lever-s1', T0 - 5 * DAY]] });
    expect(evaluateGoal(three, [], [], opts).advances14d).toBe(2);
    expect(evaluateGoal(back, [], [], opts).advances14d).toBe(1);
  });
});

describe('evaluateSkills', () => {
  it('dedupes goals per skill (latest update wins) and skips inactive goals', () => {
    const other = linearSkill('other', 2, HOLD15);
    const input = engineInput({
      skillGoals: [
        goal(lever, 'lever-s1', { id: 'old', updatedAt: T0 - 2 * DAY }),
        goal(lever, 'lever-s2', { id: 'new', updatedAt: T0 - DAY }),
        goal(other, 'other-s1', { id: 'paused', active: false }),
      ],
      sets: asEngineSets(session('lever-ex2', T0 - DAY, [11, 11, 11])),
    });
    const all = evaluateSkills(input);
    expect(all.map((e) => e.goalId)).toEqual(['new']);
    expect(all.map(toSkillSummary)).toEqual([
      { skill_id: 'lever', current_step: 'lever-s2', progress_pct: 73, ready_to_advance: false, stalled: false },
    ]);
  });

  it('orders active goals by skill id', () => {
    const b = linearSkill('b', 1, HOLD15);
    const a = linearSkill('a', 1, HOLD15);
    expect(activeGoalsBySkill([goal(b, 'b-s1'), goal(a, 'a-s1')]).map((g) => g.skill.id)).toEqual(['a', 'b']);
  });
});
