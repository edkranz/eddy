import { sortMuscles } from './transform';
import type { ExerciseDef, ExerciseOverride } from './types';

/** Applies curated overrides by id. Throws when an override names an unknown exercise. */
export function applyOverrides(exercises: ExerciseDef[], overrides: ExerciseOverride[]): ExerciseDef[] {
  const byId = new Map(exercises.map((e) => [e.id, e]));
  for (const o of overrides) {
    const e = byId.get(o.id);
    if (!e) throw new Error(`override for unknown exercise "${o.id}"`);
    const { id: _id, aliases, muscles, ...fields } = o;
    byId.set(o.id, {
      ...e,
      ...fields,
      muscles: muscles ? sortMuscles(muscles) : e.muscles,
      aliases: [...new Set([...e.aliases, ...(aliases ?? [])])],
    });
  }
  return exercises.map((e) => byId.get(e.id)!);
}
