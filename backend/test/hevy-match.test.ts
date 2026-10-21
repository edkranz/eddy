import { describe, expect, it } from 'vitest';
import type { ExerciseRow } from '../src/exercises/repo';
import { AUTO_ACCEPT, matchHevyNames } from '../src/import/hevy/match';
import { gunzipBase64, gzipBase64 } from '../src/lib/compress';

function ex(id: string, name: string, aliases: string[] = [], equipment: string[] = []): ExerciseRow {
  return {
    id, user_id: null, name, source: 'curated', category: 'strength', equipment, equipment_alternatives: [], mechanic: null, force: null,
    level: null, tracking_type: 'weight_reps', bw_factor: null, eccentric_heavy: false, straight_arm: false,
    muscles: [{ muscle_id: 'chest', role: 'primary' }], aliases,
  };
}

const LIB = [
  ex('barbell-bench-press-medium-grip', 'Barbell Bench Press - Medium Grip', ['Bench Press (Barbell)']),
  ex('pullups', 'Pullups', ['Pull Up']),
  ex('leg-extensions', 'Leg Extensions', [], ['machine']),
  ex('face-pull', 'Face Pull', [], ['cable']),
  ex('dumbbell-shrug', 'Dumbbell Shrug', [], ['dumbbell']),
  ex('custom-1', 'My Landmine Twist'),
];

/** The generic rules, without the curated Hevy title table. */
const NO_TABLE = {};

describe('matchHevyNames', () => {
  it('matches exact names and aliases after normalisation', () => {
    const [a, b, c, d] = matchHevyNames(['Face Pull', 'Bench Press (Barbell)', 'Pull-Ups', 'Leg Extension (Machine)'], LIB, new Map(), NO_TABLE);
    expect(a).toMatchObject({ exercise_id: 'face-pull', method: 'exact' });
    expect(b).toMatchObject({ exercise_id: 'barbell-bench-press-medium-grip', method: 'alias' });
    expect(c).toMatchObject({ exercise_id: 'pullups', method: 'exact' });
    expect(d).toMatchObject({ exercise_id: 'leg-extensions', method: 'fuzzy', score: 0.95 });
    expect(d!.score).toBeGreaterThanOrEqual(AUTO_ACCEPT);
  });

  it('does not use the base name when the equipment qualifier disagrees', () => {
    const [r] = matchHevyNames(['Face Pull (Barbell)'], LIB, new Map(), NO_TABLE);
    expect(r!.exercise_id).toBeNull();
    expect(r!.suggestions[0]!.exercise_id).toBe('face-pull');
  });

  it('does not auto-accept a typo below the threshold', () => {
    const [r] = matchHevyNames(['Dumbell Shrug'], LIB, new Map(), NO_TABLE);
    expect(r!.exercise_id).toBeNull();
    expect(r!.suggestions[0]).toMatchObject({ exercise_id: 'dumbbell-shrug' });
  });

  it('uses the saved map after exact/alias, and ignores entries pointing at missing exercises', () => {
    const map = new Map([
      ['Landmine Twist', 'custom-1'],
      ['Old Thing', 'deleted-exercise'],
      ['Face Pull', 'custom-1'],
    ]);
    const [a, b, c] = matchHevyNames(['Landmine Twist', 'Old Thing', 'Face Pull'], LIB, map, NO_TABLE);
    expect(a).toMatchObject({ exercise_id: 'custom-1', method: 'map' });
    expect(b!.exercise_id).toBeNull();
    expect(c).toMatchObject({ exercise_id: 'face-pull', method: 'exact' });
  });

  it('never auto-accepts a candidate whose equipment contradicts the qualifier', () => {
    const lib = [
      ex('romanian-deadlift', 'Romanian Deadlift', ['RDL'], ['barbell']),
      ex('stiff-legged-dumbbell-deadlift', 'Stiff-Legged Dumbbell Deadlift', [], ['dumbbell']),
    ];
    const [r] = matchHevyNames(['Romanian Deadlift (Dumbbell)'], lib, new Map(), NO_TABLE);
    expect(r!.exercise_id).toBeNull();
    expect(r!.suggestions.map((s) => s.exercise_id)).toContain('romanian-deadlift');
  });

  it('requires every movement word: a looser name is a suggestion, not a match', () => {
    const lib = [
      ex('split-squat-with-dumbbells', 'Split Squat with Dumbbells', [], ['dumbbell']),
      ex('split-squats', 'Split Squats'),
      ex('dumbbell-bulgarian-split-squat', 'Dumbbell Bulgarian Split Squat', [], ['dumbbell', 'bench']),
    ];
    const [loose] = matchHevyNames(['Bulgarian Split Squat'], lib.slice(0, 2), new Map(), NO_TABLE);
    expect(loose!.exercise_id).toBeNull();
    // With a faithful exercise present, its qualified name wins over the looser one.
    const [qualified] = matchHevyNames(['Bulgarian Split Squat (Dumbbell)'], lib, new Map(), NO_TABLE);
    expect(qualified).toMatchObject({ exercise_id: 'dumbbell-bulgarian-split-squat', method: 'exact' });
  });

  it('prefers the curated Hevy title table over names, aliases and the saved map', () => {
    const lib = [...LIB, ex('dumbbell-romanian-deadlift', 'Dumbbell Romanian Deadlift', [], ['dumbbell']), ex('stiff', 'Stiff-Legged Dumbbell Deadlift', ['Romanian Deadlift (Dumbbell)'], ['dumbbell'])];
    const table = { 'Romanian Deadlift (Dumbbell)': 'dumbbell-romanian-deadlift', 'Ghost (Barbell)': 'not-in-library' };
    const [a, b] = matchHevyNames(['romanian deadlift (dumbbell)', 'Ghost (Barbell)'], lib, new Map([['romanian deadlift (dumbbell)', 'stiff']]), table);
    expect(a).toMatchObject({ exercise_id: 'dumbbell-romanian-deadlift', method: 'curated', score: 1 });
    expect(b!.exercise_id).toBeNull();
  });

  it('leaves low-confidence names unmatched with up to 3 suggestions', () => {
    const [r] = matchHevyNames(['Incline Bench Press (Smith Machine)'], LIB, new Map(), NO_TABLE);
    expect(r!.exercise_id).toBeNull();
    expect(r!.method).toBeNull();
    expect(r!.suggestions).toHaveLength(3);
    expect(r!.suggestions[0]!.exercise_id).toBe('barbell-bench-press-medium-grip');
    expect(r!.score).toBeLessThan(AUTO_ACCEPT);
  });
});

describe('gzipBase64', () => {
  it('round-trips and shrinks repetitive JSON', async () => {
    const text = JSON.stringify(Array.from({ length: 5000 }, (_, i) => ({ i, name: 'Bench Press (Barbell)', reps: 8 })));
    const packed = await gzipBase64(text);
    expect(packed.length).toBeLessThan(text.length / 5);
    expect(await gunzipBase64(packed)).toBe(text);
  });
});
