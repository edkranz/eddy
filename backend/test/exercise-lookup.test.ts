import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { loadCatalog, type CatalogExercise } from '../src/exercises/catalog';
import { assertKnownExercises, docExerciseIds, requireExercise } from '../src/exercises/resolve';
import { searchCatalog } from '../src/exercises/search';
import { suggestExercises } from '../src/exercises/suggest';
import { createTestUser } from './helpers';
import { seedTestExercises } from './m4-fixtures';

const ex = (id: string, name: string, extra: Partial<CatalogExercise> = {}): CatalogExercise => ({
  id, name, category: 'strength', equipment: ['barbell'], muscles: [{ muscle_id: 'chest', role: 'primary' }],
  equipmentAlternatives: [], aliases: [], tracking_type: 'weight_reps', straight_arm: false, custom: false, ...extra,
});
const catalog = new Map(
  [
    ex('barbell-bench-press-medium-grip', 'Barbell Bench Press - Medium Grip', { aliases: ['bench press'] }),
    ex('barbell-full-squat', 'Barbell Full Squat', { muscles: [{ muscle_id: 'quads', role: 'primary' }, { muscle_id: 'glutes', role: 'primary' }] }),
    ex('pullups', 'Pullups', { category: 'calisthenics', equipment: [], muscles: [{ muscle_id: 'lats', role: 'primary' }, { muscle_id: 'biceps', role: 'secondary' }] }),
    ex('cable-crossover', 'Cable Crossover', { equipment: ['cable'] }),
  ].map((e) => [e.id, e]),
);
const muscles = new Set(['chest', 'quads', 'glutes', 'lats', 'biceps']);

describe('suggestExercises', () => {
  it('ranks the closest names first', () => {
    expect(suggestExercises([...catalog.values()], 'bench-pres')[0]?.id).toBe('barbell-bench-press-medium-grip');
    expect(suggestExercises([...catalog.values()], 'pull up')[0]?.id).toBe('pullups');
  });
  it('also matches aliases', () => {
    expect(suggestExercises([...catalog.values()], 'bench pres')[0]?.id).toBe('barbell-bench-press-medium-grip');
  });
  it('returns nothing for unrelated text and at most 3 results', () => {
    expect(suggestExercises([...catalog.values()], 'zzzz')).toEqual([]);
    expect(suggestExercises([...catalog.values()], 'barbell').length).toBeLessThanOrEqual(3);
  });
});

describe('resolve', () => {
  it('lists unique exercise ids in document order', () => {
    const doc = { v: 1 as const, blocks: [{ kind: 'main' as const, items: [
      { exercise_id: 'b', sets: [{ type: 'normal' as const }] }, { exercise_id: 'a', sets: [{ type: 'normal' as const }] },
      { exercise_id: 'b', sets: [{ type: 'normal' as const }] },
    ] }] };
    expect(docExerciseIds(doc)).toEqual(['b', 'a']);
  });
  it('explains unknown ids with suggestions and structured details', () => {
    try {
      assertKnownExercises(['bench-pres', 'pullups'], catalog);
      throw new Error('expected a throw');
    } catch (e) {
      const err = e as { status: number; code: string; message: string; details: { unknown_exercises: { exercise_id: string; suggestions: { exercise_id: string }[] }[] } };
      expect(err.status).toBe(400);
      expect(err.code).toBe('bad_request');
      expect(err.message).toContain("exercise 'bench-pres' not found; did you mean 'barbell-bench-press-medium-grip'");
      expect(err.details.unknown_exercises).toHaveLength(1);
      expect(err.details.unknown_exercises[0]!.suggestions[0]!.exercise_id).toBe('barbell-bench-press-medium-grip');
    }
  });
  it('requireExercise returns the exercise or throws with a hint', () => {
    expect(requireExercise('pullups', catalog).name).toBe('Pullups');
    expect(() => requireExercise('nothing-like-it', catalog)).toThrow(/use search_exercises/);
  });
});

describe('searchCatalog', () => {
  it('filters by text, muscle, equipment and category', () => {
    expect(searchCatalog(catalog.values(), muscles, { q: 'bench' }).results.map((r) => r.exercise_id)).toEqual(['barbell-bench-press-medium-grip']);
    expect(searchCatalog(catalog.values(), muscles, { muscle: 'glutes' }).results.map((r) => r.exercise_id)).toEqual(['barbell-full-squat']);
    expect(searchCatalog(catalog.values(), muscles, { equipment: 'cable' }).results.map((r) => r.exercise_id)).toEqual(['cable-crossover']);
    expect(searchCatalog(catalog.values(), muscles, { category: 'calisthenics' }).results.map((r) => r.exercise_id)).toEqual(['pullups']);
  });
  it('matches aliases and reports primary and secondary muscles', () => {
    const hit = searchCatalog(catalog.values(), muscles, { q: 'bench press' }).results[0]!;
    expect(hit.exercise_id).toBe('barbell-bench-press-medium-grip');
    const pull = searchCatalog(catalog.values(), muscles, { q: 'pullups' }).results[0]!;
    expect(pull.primary_muscles).toEqual(['lats']);
    expect(pull.secondary_muscles).toEqual(['biceps']);
  });
  it('rejects unknown muscles and categories with the valid values', () => {
    expect(() => searchCatalog(catalog.values(), muscles, { muscle: 'pecs' })).toThrow(/unknown muscle 'pecs'; valid muscles: biceps, chest/);
    expect(() => searchCatalog(catalog.values(), muscles, { category: 'yoga' })).toThrow(/valid categories: strength, calisthenics/);
  });
  it('adds a note with suggestions when text matches nothing', () => {
    const r = searchCatalog(catalog.values(), muscles, { q: 'benchh pres flarg' });
    expect(r.results).toEqual([]);
    expect(r.note).toMatch(/closest names: 'barbell-bench-press-medium-grip'/);
  });
  it('treats bodyweight / body only as no equipment', () => {
    expect(searchCatalog(catalog.values(), muscles, { equipment: 'bodyweight' }).results.map((r) => r.exercise_id)).toEqual(['pullups']);
    expect(searchCatalog(catalog.values(), muscles, { equipment: 'body only' }).results.map((r) => r.exercise_id)).toEqual(['pullups']);
  });
  it('caps results at the limit', () => {
    expect(searchCatalog(catalog.values(), muscles, { limit: 2 }).results).toHaveLength(2);
    expect(searchCatalog(catalog.values(), muscles, { limit: 2 }).total).toBe(4);
  });
});

describe('loadCatalog', () => {
  it("includes the user's custom exercises with parsed JSON columns", async () => {
    const { userId } = await createTestUser(env);
    const ids = await seedTestExercises(userId);
    const cat = await loadCatalog(env.DB, userId);
    const bench = cat.get(ids.bench);
    expect(bench?.equipment).toEqual(['barbell']);
    expect(bench?.muscles[0]).toEqual({ muscle_id: 'chest', role: 'primary' });
    expect(bench?.custom).toBe(true);
  });

  it('reads equipment_alternatives, treating anything but an array of string arrays as none', async () => {
    const { userId } = await createTestUser(env);
    const ids = await seedTestExercises(userId);
    const set = (v: string) => env.DB.prepare(`UPDATE exercises SET equipment_alternatives = ? WHERE id = ?`).bind(v, ids.bench).run();
    await set('[["ghd"],[]]');
    expect((await loadCatalog(env.DB, userId)).get(ids.bench)?.equipmentAlternatives).toEqual([['ghd'], []]);
    await set('["ghd"]');
    expect((await loadCatalog(env.DB, userId)).get(ids.bench)?.equipmentAlternatives).toEqual([]);
    await set('not json');
    expect((await loadCatalog(env.DB, userId)).get(ids.bench)?.equipmentAlternatives).toEqual([]);
    expect((await loadCatalog(env.DB, userId)).get('hyperextensions-back-extensions')?.equipmentAlternatives).toBeDefined();
  });
});
