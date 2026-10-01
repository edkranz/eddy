import { describe, expect, it } from 'vitest';
import {
  advancesBetween,
  ancestorIds,
  firstStepId,
  nextStepId,
  previousStepId,
  stepDistance,
  successors,
} from '../src/engine/skill-graph';
import { DAY, HOLD15, T0, skill } from '../src/engine/__fixtures__/skills';

// a → b → c → p1 → p2 (pistol branch) and c → s1 → s2 (shrimp branch); a also requires a step of another skill.
const st = (id: string, sort: number, requires: string[]) => ({ id, sort, exerciseId: `${id}-ex`, name: id, criterion: HOLD15, requires });
const tree = skill('ps', [
  st('a', 1, ['other-x']),
  st('b', 2, ['a']),
  st('c', 3, ['b']),
  st('p1', 4, ['c']),
  st('p2', 5, ['p1']),
  st('s1', 6, ['c']),
  st('s2', 7, ['s1']),
]).steps;

describe('skill graph', () => {
  it('finds the first step by sort', () => {
    expect(firstStepId([...tree].reverse())).toBe('a');
    expect(firstStepId([])).toBeNull();
  });

  it('lists in-skill successors in sort order', () => {
    expect(successors(tree, 'c').map((s) => s.id)).toEqual(['p1', 's1']);
  });

  it('advances to the lowest-sort successor and stops at branch ends', () => {
    expect(nextStepId(tree, null)).toBe('a');
    expect(nextStepId(tree, 'gone')).toBe('a');
    expect(nextStepId(tree, 'c')).toBe('p1');
    expect(nextStepId(tree, 'p2')).toBeNull();
    expect(nextStepId(tree, 's2')).toBeNull();
  });

  it('regresses to the highest-sort in-skill prerequisite', () => {
    expect(previousStepId(tree, 's1')).toBe('c');
    expect(previousStepId(tree, 'a')).toBeNull();
    expect(previousStepId(tree, null)).toBeNull();
  });

  it('measures forward distance', () => {
    expect(stepDistance(tree, 'b', 'b')).toBe(0);
    expect(stepDistance(tree, 'a', 'p2')).toBe(4);
    expect(stepDistance(tree, 'c', 's2')).toBe(2);
    expect(stepDistance(tree, 'p1', 's1')).toBeNull();
    expect(stepDistance(tree, 'p2', 'a')).toBeNull();
  });

  it('collects in-skill ancestors', () => {
    expect([...ancestorIds(tree, 's2')].sort()).toEqual(['a', 'b', 'c', 's1']);
  });

  it('counts forward moves inside the window only', () => {
    const history = [
      { stepId: 'a', at: T0 - 30 * DAY },
      { stepId: 'b', at: T0 - 20 * DAY },
      { stepId: 'c', at: T0 - 10 * DAY },
      { stepId: 'b', at: T0 - 5 * DAY },
      { stepId: 'c', at: T0 - 2 * DAY },
      { stepId: 'retired-step', at: T0 - DAY },
    ];
    expect(advancesBetween(history, tree, T0 - 14 * DAY, T0)).toBe(2);
    expect(advancesBetween(history, tree, T0 - 40 * DAY, T0)).toBe(3);
  });
});
