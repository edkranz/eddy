import { ApiError } from '../lib/errors';
import type { TemplateDoc } from '../shared/template-doc';
import type { CatalogExercise } from './catalog';
import { suggestExercises } from './suggest';

export function docExerciseIds(doc: TemplateDoc): string[] {
  const seen = new Set<string>();
  for (const block of doc.blocks) for (const item of block.items) seen.add(item.exercise_id);
  return [...seen];
}

function describeUnknown(id: string, catalog: Map<string, CatalogExercise>) {
  const suggestions = suggestExercises([...catalog.values()], id, 3).map((e) => ({ exercise_id: e.id, name: e.name }));
  const text = suggestions.length
    ? `exercise '${id}' not found; did you mean ${suggestions.map((s) => `'${s.exercise_id}' (${s.name})`).join(', ')}?`
    : `exercise '${id}' not found; use search_exercises to find a valid id`;
  return { exercise_id: id, suggestions, text };
}

export function assertKnownExercises(ids: string[], catalog: Map<string, CatalogExercise>): void {
  const unknown = ids.filter((id) => !catalog.has(id)).map((id) => describeUnknown(id, catalog));
  if (unknown.length === 0) return;
  throw new ApiError(400, 'bad_request', unknown.map((u) => u.text).join('; '), {
    unknown_exercises: unknown.map(({ exercise_id, suggestions }) => ({ exercise_id, suggestions })),
  });
}

export function requireExercise(id: string, catalog: Map<string, CatalogExercise>): CatalogExercise {
  const e = catalog.get(id);
  if (e) return e;
  const u = describeUnknown(id, catalog);
  throw new ApiError(404, 'not_found', u.text, { unknown_exercises: [{ exercise_id: id, suggestions: u.suggestions }] });
}
