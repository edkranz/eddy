import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { applyNameRules, inferTrackingType, mapCategory, mapEquipment, mapMuscles, slugify, transformFedb } from '../src/transform';
import type { FedbExercise, FedbMuscleMap } from '../src/types';

const map = JSON.parse(readFileSync(new URL('../curated/fedb-muscle-map.json', import.meta.url), 'utf8')) as FedbMuscleMap;

function fedb(partial: Partial<FedbExercise>): FedbExercise {
  return {
    id: 'Test_Exercise',
    name: 'Test Exercise',
    force: 'push',
    level: 'beginner',
    mechanic: 'compound',
    equipment: 'barbell',
    primaryMuscles: ['chest'],
    secondaryMuscles: [],
    instructions: ['Do it.'],
    category: 'strength',
    images: ['Test_Exercise/0.jpg'],
    ...partial,
  };
}

describe('slugify', () => {
  it('follows the contract example', () => {
    expect(slugify('Barbell_Bench_Press_-_Medium_Grip')).toBe('barbell-bench-press-medium-grip');
    expect(slugify('3_4_Sit-Up')).toBe('3-4-sit-up');
    expect(slugify('Push-Ups_-_Close_Triceps_Position')).toBe('push-ups-close-triceps-position');
  });
});

describe('equipment and category', () => {
  it('maps equipment to the vocabulary', () => {
    expect(mapEquipment('body only')).toEqual([]);
    expect(mapEquipment(null)).toEqual([]);
    expect(mapEquipment('e-z curl bar')).toEqual(['ez_bar']);
    expect(() => mapEquipment('trampoline')).toThrow(/unknown/);
  });
  it('maps nothing to the catch-all other, yet still treats an other exercise as loaded kit', () => {
    expect(mapEquipment('other')).toEqual([]);
    const sled = transformFedb(fedb({ id: 'Sled_Push', name: 'Sled Push', equipment: 'other' }), map);
    expect(sled).toMatchObject({ equipment: [], equipment_alternatives: [], category: 'strength', tracking_type: 'weight_reps' });
  });
  it('maps categories', () => {
    expect(mapCategory('stretching', [])).toBe('stretch');
    expect(mapCategory('cardio', ['machine'])).toBe('cardio');
    expect(mapCategory('powerlifting', ['barbell'])).toBe('strength');
    expect(mapCategory('strength', [])).toBe('calisthenics');
    expect(mapCategory('plyometrics', [])).toBe('calisthenics');
  });
});

describe('inferTrackingType', () => {
  it.each([
    [fedb({ category: 'stretching', equipment: null }), 'stretch', [], 'hold'],
    [fedb({ name: 'Running, Treadmill', category: 'cardio' }), 'cardio', ['machine'], 'distance_duration'],
    [fedb({ name: 'Stairmaster', category: 'cardio' }), 'cardio', ['machine'], 'duration'],
    [fedb({ name: 'Plank', force: 'static' }), 'calisthenics', [], 'hold'],
    [fedb({ name: 'Pullups' }), 'calisthenics', [], 'bodyweight_reps'],
    [fedb({ name: 'Single Leg Glute Bridge' }), 'calisthenics', [], 'reps_per_side'],
    [fedb({ name: 'Barbell Squat' }), 'strength', ['barbell'], 'weight_reps'],
  ] as const)('%#', (e, category, equipment, expected) => {
    expect(inferTrackingType(e, category, [...equipment])).toBe(expected);
  });
});

describe('mapMuscles', () => {
  it('maps primaries and secondaries, never demoting a primary', () => {
    const m = mapMuscles(fedb({ primaryMuscles: ['chest'], secondaryMuscles: ['shoulders', 'triceps', 'chest'] }), map);
    expect(m).toEqual([
      { muscle_id: 'chest', role: 'primary' },
      { muscle_id: 'front_delts', role: 'secondary' },
      { muscle_id: 'side_delts', role: 'secondary' },
      { muscle_id: 'triceps', role: 'secondary' },
    ]);
  });
  it('splits a primary "shoulders" into front primary and side secondary', () => {
    expect(mapMuscles(fedb({ primaryMuscles: ['shoulders'] }), map)).toEqual([
      { muscle_id: 'front_delts', role: 'primary' },
      { muscle_id: 'side_delts', role: 'secondary' },
    ]);
  });
  it('fails loudly on an unknown muscle', () => {
    expect(() => mapMuscles(fedb({ primaryMuscles: ['wings'] }), map)).toThrow(/wings/);
  });
});

describe('applyNameRules', () => {
  it('moves rear-delt work to rear_delts', () => {
    const e = transformFedb(fedb({ id: 'Face_Pull', name: 'Face Pull', equipment: 'cable', primaryMuscles: ['shoulders'], secondaryMuscles: ['middle back'] }), map);
    expect(e.muscles.filter((m) => m.role === 'primary').map((m) => m.muscle_id)).toEqual(['rear_delts']);
    expect(e.muscles.some((m) => m.muscle_id === 'front_delts')).toBe(false);
  });
  it('moves lateral raises to side_delts', () => {
    const e = transformFedb(fedb({ name: 'Side Lateral Raise', equipment: 'dumbbell', primaryMuscles: ['shoulders'] }), map);
    expect(e.muscles).toEqual([
      { muscle_id: 'side_delts', role: 'primary' },
      { muscle_id: 'front_delts', role: 'secondary' },
    ]);
  });
  it('flags eccentric-heavy lifts and sets bodyweight factors', () => {
    expect(transformFedb(fedb({ name: 'Romanian Deadlift', primaryMuscles: ['hamstrings'] }), map).eccentric_heavy).toBe(true);
    const pu = transformFedb(fedb({ name: 'Pullups', equipment: 'body only', primaryMuscles: ['lats'] }), map);
    expect(pu.bw_factor).toBe(1);
    const push = transformFedb(fedb({ name: 'Pushups', equipment: 'body only' }), map);
    expect(push.bw_factor).toBe(0.64);
    const elevated = transformFedb(fedb({ name: 'Push-Ups With Feet Elevated', equipment: 'body only' }), map);
    expect(elevated.bw_factor).toBe(0.7);
    const barbell = transformFedb(fedb({ name: 'Barbell Bench Press' }), map);
    expect(barbell.bw_factor).toBeNull();
  });
  it('is idempotent', () => {
    const e = transformFedb(fedb({ name: 'Face Pull', primaryMuscles: ['shoulders'] }), map);
    expect(applyNameRules(e)).toEqual(e);
  });
});

describe('transformFedb', () => {
  it('builds a complete ExerciseDef', () => {
    expect(transformFedb(fedb({ id: 'Barbell_Bench_Press_-_Medium_Grip', name: 'Barbell Bench Press - Medium Grip', images: ['Barbell_Bench_Press_-_Medium_Grip/0.jpg'] }), map)).toEqual({
      id: 'barbell-bench-press-medium-grip',
      name: 'Barbell Bench Press - Medium Grip',
      source: 'free-exercise-db',
      category: 'strength',
      equipment: ['barbell'],
      equipment_alternatives: [],
      mechanic: 'compound',
      force: 'push',
      level: 'beginner',
      instructions: ['Do it.'],
      tracking_type: 'weight_reps',
      bw_factor: null,
      eccentric_heavy: false,
      straight_arm: false,
      muscles: [{ muscle_id: 'chest', role: 'primary' }],
      media: [
        {
          kind: 'image',
          source: 'fedb_img',
          url: 'https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/Barbell_Bench_Press_-_Medium_Grip/0.jpg',
          credit: 'free-exercise-db',
          license: 'Unlicense',
        },
      ],
      aliases: [],
    });
  });
});
