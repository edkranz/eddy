import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { buildRoutineTemplates, isGuidableExercise, type CuratedExercise, type RoutineTemplateSource } from '../src/mobility';

const read = <T>(rel: string) => JSON.parse(readFileSync(fileURLToPath(new URL(rel, import.meta.url)), 'utf8')) as T;
const extras = read<CuratedExercise[]>('../curated/exercises-extra.json');
const sources = read<RoutineTemplateSource[]>('../curated/routine-templates.json');
const byId = new Map(extras.map((e) => [e.id, e]));

describe('isGuidableExercise', () => {
  it.each([
    [{ category: 'stretch', tracking_type: 'hold_per_side' }, true],
    [{ category: 'strength', tracking_type: 'hold' }, true],
    [{ category: 'mobility', tracking_type: 'duration' }, true],
    [{ category: 'mobility', tracking_type: 'reps_per_side' }, true],
    [{ category: 'stretch', tracking_type: 'bodyweight_reps' }, true],
    [{ category: 'calisthenics', tracking_type: 'bodyweight_reps' }, false],
    [{ category: 'strength', tracking_type: 'weight_reps' }, false],
  ])('%o → %s', (ex, expected) => expect(isGuidableExercise(ex)).toBe(expected));
});

describe('buildRoutineTemplates', () => {
  it('builds the five bundled templates with computed focus muscles', () => {
    const built = buildRoutineTemplates(sources, byId);
    expect(built.map((t) => t.id)).toEqual([
      'morning-10-min-mobility', 'hip-opener-10-min', 'post-leg-day-cooldown', 'hips-hamstrings-splits-prep', 'shoulders-t-spine',
    ]);
    expect(built[0]!.focus_muscles).toEqual([
      'adductors', 'calves', 'glutes', 'hamstrings', 'hip_flexors', 'lats', 'lower_back', 'obliques', 'quads', 'upper_back',
    ]);
    expect(built[1]!.focus_muscles).toEqual(['abductors', 'adductors', 'glutes', 'hip_flexors', 'quads']);
    expect(built[3]!.focus_muscles).toEqual(['abductors', 'adductors', 'glutes', 'hamstrings', 'hip_flexors', 'quads']);
    expect(built.every((t) => t.doc.guided === true)).toBe(true);
  });

  const one = (doc: unknown): RoutineTemplateSource[] => [{ id: 'x', name: 'X', description: 'd', doc } as RoutineTemplateSource];

  it('rejects unknown exercises, non-guided docs, non-guidable items and missing times', () => {
    expect(() => buildRoutineTemplates(one({ v: 1, guided: true, blocks: [{ kind: 'main', items: [{ exercise_id: 'nope', sets: [{ type: 'normal', hold_s: 30 }] }] }] }), byId))
      .toThrow('routine template x: unknown exercise nope');
    expect(() => buildRoutineTemplates(one({ v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'pigeon-stretch', sets: [{ type: 'normal', hold_s: 30 }] }] }] }), byId))
      .toThrow('built-in templates must set guided: true');
    const withBench = new Map(byId).set('bench', { id: 'bench', category: 'strength', tracking_type: 'weight_reps', muscles: [] } as unknown as CuratedExercise);
    expect(() => buildRoutineTemplates(one({ v: 1, guided: true, blocks: [{ kind: 'main', items: [{ exercise_id: 'bench', sets: [{ type: 'normal', reps_min: 5 }] }] }] }), withBench))
      .toThrow('bench is not guidable');
    expect(() => buildRoutineTemplates(one({ v: 1, guided: true, blocks: [{ kind: 'main', items: [{ exercise_id: 'pigeon-stretch', sets: [{ type: 'normal' }] }] }] }), byId))
      .toThrow('pigeon-stretch set 1 needs hold_s > 0');
    expect(() => buildRoutineTemplates(one({ v: 1, guided: true, blocks: [{ kind: 'main', items: [{ exercise_id: 'hip-cars', sets: [{ type: 'normal', reps_min: 5 }] }] }] }), byId))
      .toThrow('hip-cars set 1 needs reps_min > 0 and duration_s > 0');
  });
});
