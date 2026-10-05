import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { validateMuscleMap, validateMuscles } from '../src/muscles';
import type { FedbMuscleMap, MuscleDef } from '../src/types';

const muscles = JSON.parse(readFileSync(new URL('../curated/muscles.json', import.meta.url), 'utf8')) as MuscleDef[];
const map = JSON.parse(readFileSync(new URL('../curated/fedb-muscle-map.json', import.meta.url), 'utf8')) as FedbMuscleMap;

/** The 17 muscle names used by free-exercise-db. */
const FEDB_MUSCLES = [
  'abdominals', 'abductors', 'adductors', 'biceps', 'calves', 'chest', 'forearms', 'glutes', 'hamstrings', 'lats',
  'lower back', 'middle back', 'neck', 'quadriceps', 'shoulders', 'traps', 'triceps',
];

describe('curated/muscles.json', () => {
  it('is valid', () => {
    expect(validateMuscles(muscles)).toEqual([]);
  });
  it('uses the spec defaults: C = 8, weekly 10–20, tau 36h only for quads, hamstrings and glutes', () => {
    for (const m of muscles) {
      expect(m.capacity_c).toBe(8);
      expect([m.weekly_target_min, m.weekly_target_max]).toEqual([10, 20]);
    }
    expect(muscles.filter((m) => m.tau_h === 36).map((m) => m.id).sort()).toEqual(['glutes', 'hamstrings', 'quads']);
  });
  it('catches mistakes', () => {
    const broken = muscles.map((m) => (m.id === 'chest' ? { ...m, musclemap_ids: ['pecs'], tau_h: 12 } : m));
    expect(validateMuscles(broken)).toEqual(['chest: invalid body map region id "pecs"', 'chest: tau_h must be 24, 30 or 36']);
    expect(validateMuscles(muscles.slice(1))[0]).toMatch(/canonical list/);
  });
});

describe('curated/fedb-muscle-map.json', () => {
  it('maps every free-exercise-db muscle', () => {
    expect(validateMuscleMap(map, FEDB_MUSCLES)).toEqual([]);
    expect(Object.keys(map).sort()).toEqual([...FEDB_MUSCLES].sort());
  });
  it('splits shoulders into front (primary) and side (demoted) delts', () => {
    expect(map.shoulders).toEqual([
      { muscle_id: 'front_delts', weight: 1 },
      { muscle_id: 'side_delts', weight: 0.5 },
    ]);
  });
  it('reports unmapped names', () => {
    expect(validateMuscleMap({}, ['chest'])).toEqual(['fedb muscle "chest" is not mapped']);
  });
});

describe('equipment vocabulary', () => {
  // docs/superpowers/plans/01-reconciliation.md R2: parallettes is added for M5.
  it('includes parallettes', async () => {
    const { EQUIPMENT } = await import('../src/vocab');
    expect(EQUIPMENT).toContain('parallettes');
    expect(EQUIPMENT[EQUIPMENT.length - 1]).toBe('other');
  });
});
