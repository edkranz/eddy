import { describe, expect, it } from 'vitest';
import { suggestExercises } from '../src/exercises/suggest';

const candidates = [
  { id: 'barbell-bench-press', name: 'Barbell Bench Press' },
  { id: 'barbell-squat', name: 'Barbell Squat' },
  { id: 'push-up', name: 'Push-up' },
  { id: 'dumbbell-bench-press', name: 'Dumbbell Bench Press' },
];

describe('suggestExercises', () => {
  it('ranks the closest id or name first', () => {
    expect(suggestExercises(candidates, 'bench-pres')[0]?.id).toBe('barbell-bench-press');
    expect(suggestExercises(candidates, 'pushup')[0]?.id).toBe('push-up');
  });
  it('returns at most `limit` results and nothing for gibberish', () => {
    expect(suggestExercises(candidates, 'barbell', 2)).toHaveLength(2);
    expect(suggestExercises(candidates, 'zzzzqqq')).toEqual([]);
  });
});
