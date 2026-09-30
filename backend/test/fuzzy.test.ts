import { describe, expect, it } from 'vitest';
import { normalizeName, rankByName, similarity } from '../src/lib/fuzzy';

describe('normalizeName', () => {
  it.each([
    ['Bench Press (Barbell)', 'barbell bench press'],
    ['Barbell Bench Press', 'barbell bench press'],
    ['Pull-Ups', 'pull up'],
    ['Pullups', 'pull up'],
    ['Bicep Curls (DB)', 'dumbbell bicep curl'],
    ['Triceps Pushdown', 'tricep pushdown'],
  ])('%s -> %s', (input, expected) => {
    expect(normalizeName(input)).toBe(expected);
  });
  it('strips accents and extra spaces', () => {
    expect(normalizeName('  Caf\u00e9   Cr\u00e8me  ')).toBe('cafe creme');
  });
});

describe('similarity', () => {
  it('is 1 for names that normalise equal and lower for different ones', () => {
    expect(similarity('Bench Press (Barbell)', 'Barbell Bench Press')).toBe(1);
    expect(similarity('Incline Bench Press (Dumbbell)', 'Incline Dumbbell Press')).toBeGreaterThan(0.6);
    expect(similarity('Squat', 'Bicep Curl')).toBeLessThan(0.1);
  });
});

describe('rankByName', () => {
  it('ranks by the best of each item names', () => {
    const items = [
      { id: 'a', names: ['Barbell Curl'] },
      { id: 'b', names: ['Barbell Bench Press - Medium Grip', 'Bench Press (Barbell)'] },
      { id: 'c', names: ['Leg Press'] },
    ];
    const r = rankByName('bench press barbell', items, (i) => i.names, 2);
    expect(r).toHaveLength(2);
    expect(r[0]).toEqual({ item: items[1], score: 1 });
    expect(r[1]!.score).toBeLessThan(1);
  });
});
