import { describe, expect, it } from 'vitest';
import {
  EXERCISEDB_CREDIT, EXERCISEDB_LICENSE, applyExerciseDbMedia, dice, matchExerciseDb, nameTokens, ourLoad, theirLoad,
  type ExerciseDbItem, type OurExercise,
} from '../src/exercisedb';
import type { Media } from '../src/media';

const item = (exerciseId: string, name: string, equipments: string[] = ['bodyweight']): ExerciseDbItem => ({
  exerciseId, name, gifUrl: `https://static.exercisedb.dev/media/${exerciseId}.gif`,
  bodyParts: [], equipments, targetMuscles: [], secondaryMuscles: [],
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

describe('equipment classes', () => {
  it('ignores accessories on our side and maps ExerciseDB equipment onto our vocabulary', () => {
    expect([...ourLoad(['barbell', 'bench'])]).toEqual(['barbell']);
    expect([...ourLoad(['pull_up_bar', 'other'])]).toEqual([]);
    // Props, not load: the box and straps hold the body; the rack, bench and landmine post hold a bar that is the load.
    for (const prop of ['box', 'suspension_trainer', 'squat_rack', 'back_extension_bench', 'ghd', 'landmine']) {
      expect([...ourLoad([prop])]).toEqual([]);
    }
    expect([...ourLoad(['trap_bar'])]).toEqual(['trap_bar']);
    expect([...ourLoad(['sled'])]).toEqual(['sled']);
    expect([...theirLoad(['trap bar'])]).toEqual(['trap_bar']);
    expect([...theirLoad(['bodyweight'])]).toEqual([]);
    expect([...theirLoad(['leverage machine'])]).toEqual(['machine']);
    expect([...theirLoad(['resistance band'])]).toEqual(['bands']);
    expect([...theirLoad(['dumbbell', 'stability ball'])].sort()).toEqual(['dumbbell', 'exercise_ball']);
    expect([...theirLoad(['assisted'])]).toEqual(['assisted']);
  });
});

describe('matchExerciseDb', () => {
  const theirs = [
    item('b1', 'barbell bench press', ['barbell']),
    item('d1', 'dumbbell bench press', ['dumbbell']),
    item('p1', 'pull-up', ['bodyweight']),
    item('s1', 'barbell full squat', ['barbell']),
    item('i1', 'dumbbell incline bench press', ['dumbbell']),
    item('r1', 'chest and front of shoulder stretch', ['bodyweight']),
    item('a1', 'behind head chest stretch', ['assisted']),
  ];
  const ours = (id: string, name: string, equipment: string[], aliases: string[] = []): OurExercise => ({ id, name, aliases, equipment });

  it('matches equal core names with the same equipment, by name or alias', () => {
    const matches = matchExerciseDb([
      ours('barbell-bench-press-medium-grip', 'Barbell Bench Press - Medium Grip', ['barbell', 'bench']),
      ours('pullups', 'Pullups', ['pull_up_bar']),
      ours('chin-bar-hang', 'Dead Hang', ['pull_up_bar'], ['pull up']),
      ours('barbell-squat', 'Barbell Squat', ['barbell']),
      ours('chest-shoulder-stretch', 'Chest And Front Of Shoulder Stretch', ['other']),
    ], theirs);
    expect(matches['barbell-bench-press-medium-grip']).toEqual({
      exercisedb_id: 'b1', name: 'barbell bench press', gif_url: 'https://static.exercisedb.dev/media/b1.gif', score: 1,
    });
    expect(matches['pullups']?.exercisedb_id).toBe('p1');
    expect(matches['chin-bar-hang']?.exercisedb_id).toBe('p1');
    expect(matches['barbell-squat']?.exercisedb_id).toBe('s1');
    expect(matches['chest-shoulder-stretch']?.exercisedb_id).toBe('r1');
  });

  it('uses equipment to pick between same-named lifts, and refuses a mismatch', () => {
    const matches = matchExerciseDb([
      ours('bench', 'Bench Press', ['barbell', 'bench']),
      ours('db-bench', 'Bench Press', ['dumbbell', 'bench']),
      ours('band-bench', 'Bench Press', ['bands']),
      ours('behind-head', 'Behind Head Chest Stretch', ['other']),
    ], theirs);
    expect(matches['bench']?.exercisedb_id).toBe('b1');
    expect(matches['db-bench']?.exercisedb_id).toBe('d1');
    expect(matches['band-bench']).toBeUndefined();
    expect(matches['behind-head']).toBeUndefined();
  });

  it('refuses names that differ by a meaningful word, even at a high token overlap', () => {
    const matches = matchExerciseDb([
      ours('incline-press', 'Dumbbell Bench Press', ['dumbbell'], ['Dumbbell Incline Press']),
      ours('incline-db', 'Incline Dumbbell Press', ['dumbbell']),
    ], [item('i1', 'dumbbell incline bench press', ['dumbbell'])]);
    expect(matches['incline-press']).toBeUndefined();
    expect(matches['incline-db']).toBeUndefined();
  });

  it('applies the review file: rejected pairings are skipped and manual pairings win', () => {
    const matches = matchExerciseDb(
      [ours('pullups', 'Pullups', ['pull_up_bar']), ours('incline-db', 'Incline Dumbbell Press', ['dumbbell'])],
      [...theirs, item('p2', 'pull up', ['bodyweight'])],
      { rejected: { pullups: ['p1'] }, manual: { 'incline-db': 'i1' } },
    );
    expect(matches['pullups']?.exercisedb_id).toBe('p2');
    expect(matches['incline-db']).toEqual({
      exercisedb_id: 'i1', name: 'dumbbell incline bench press', gif_url: 'https://static.exercisedb.dev/media/i1.gif', score: 0.8, manual: true,
    });
  });

  it('throws when a manual pairing names an unknown ExerciseDB id', () => {
    expect(() => matchExerciseDb([ours('x', 'X', [])], theirs, { manual: { x: 'nope' } })).toThrow(/manual pairing x → nope/);
  });

  it('prefers the candidate whose full name (equipment words included) is closest', () => {
    const matches = matchExerciseDb(
      [ours('row', 'Bent Over Barbell Row', ['barbell'])],
      [item('X3', 'Machine Bent Over Row', ['barbell']), item('eZ', 'barbell bent over row', ['barbell'])],
    );
    expect(matches['row']?.exercisedb_id).toBe('eZ');
  });

  it('breaks ties by the lowest ExerciseDB id for a deterministic output', () => {
    const matches = matchExerciseDb([ours('x', 'Bench Press', ['barbell'])], [item('zz', 'barbell bench press', ['barbell']), item('aa', 'barbell bench press', ['barbell'])]);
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
