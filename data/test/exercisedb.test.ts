import { describe, expect, it } from 'vitest';
import {
  EXERCISEDB_CREDIT, EXERCISEDB_LICENSE, applyExerciseDbMedia, dice, matchExerciseDb, nameTokens,
  type ExerciseDbItem,
} from '../src/exercisedb';
import type { Media } from '../src/media';

const item = (exerciseId: string, name: string): ExerciseDbItem => ({
  exerciseId, name, gifUrl: `https://static.exercisedb.dev/media/${exerciseId}.gif`,
  bodyParts: [], equipments: [], targetMuscles: [], secondaryMuscles: [],
});

describe('nameTokens', () => {
  it('normalises case, punctuation, plurals, synonyms and filler words', () => {
    expect(nameTokens('Barbell Bench Press - Medium Grip')).toEqual(['barbell', 'bench', 'press']);
    expect(nameTokens('Dumbbell Bicep Curls')).toEqual(['bicep', 'curl', 'dumbbell']);
    expect(nameTokens('Pullups')).toEqual(['pull', 'up']);
    expect(nameTokens('pull-up')).toEqual(['pull', 'up']);
    expect(nameTokens('DB Shoulder Press')).toEqual(['dumbbell', 'press', 'shoulder']);
  });
});

describe('dice', () => {
  it('is 1 for equal sets and 0 for disjoint ones', () => {
    expect(dice(['a', 'b'], ['a', 'b'])).toBe(1);
    expect(dice(['a'], ['b'])).toBe(0);
    expect(dice(['a', 'b', 'c'], ['a', 'b'])).toBeCloseTo(0.8);
  });
});

describe('matchExerciseDb', () => {
  const theirs = [
    item('b1', 'barbell bench press'),
    item('p1', 'pull-up'),
    item('s1', 'barbell full squat'),
    item('d1', 'dumbbell bench press'),
  ];

  it('matches by name or alias above the threshold and skips weak matches', () => {
    const matches = matchExerciseDb(
      [
        { id: 'barbell-bench-press-medium-grip', name: 'Barbell Bench Press - Medium Grip', aliases: [] },
        { id: 'pullups', name: 'Pullups', aliases: [] },
        { id: 'chin-bar-hang', name: 'Dead Hang', aliases: ['pull up'] },
        { id: 'zercher-squats', name: 'Zercher Squats', aliases: [] },
      ],
      theirs,
    );
    expect(matches['barbell-bench-press-medium-grip']).toEqual({
      exercisedb_id: 'b1', name: 'barbell bench press', gif_url: 'https://static.exercisedb.dev/media/b1.gif', score: 1,
    });
    expect(matches['pullups']?.exercisedb_id).toBe('p1');
    expect(matches['chin-bar-hang']?.exercisedb_id).toBe('p1');
    expect(matches['zercher-squats']).toBeUndefined();
  });

  it('breaks score ties by the lowest ExerciseDB id for a deterministic output', () => {
    const matches = matchExerciseDb([{ id: 'x', name: 'Bench Press', aliases: [] }], [item('zz', 'bench press'), item('aa', 'bench press')]);
    expect(matches['x']?.exercisedb_id).toBe('aa');
  });
});

describe('applyExerciseDbMedia', () => {
  const IMAGE: Media = {
    kind: 'image', source: 'fedb_img', url: 'https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/x/0.jpg',
    credit: 'free-exercise-db', license: 'Unlicense',
  };
  const matches = { bench: { exercisedb_id: 'b1', name: 'barbell bench press', gif_url: 'https://static.exercisedb.dev/media/b1.gif', score: 1 } };

  it('appends a credited gif entry after existing media', () => {
    const [bench, other] = applyExerciseDbMedia(
      [
        { id: 'bench', media: [IMAGE] },
        { id: 'other', media: [] },
      ],
      matches,
    );
    expect(bench?.media).toEqual([
      IMAGE,
      { kind: 'gif', source: 'edb_gif', url: 'https://static.exercisedb.dev/media/b1.gif', credit: EXERCISEDB_CREDIT, license: EXERCISEDB_LICENSE },
    ]);
    expect(other?.media).toEqual([]);
  });

  it('is idempotent', () => {
    const once = applyExerciseDbMedia([{ id: 'bench', media: [] }], matches);
    const twice = applyExerciseDbMedia(once, matches);
    expect(twice[0]?.media).toHaveLength(1);
  });
});
