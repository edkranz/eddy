import { ApiError } from './errors';
import { rankByName } from './fuzzy';

/** Below this trigram similarity a candidate is noise, not a suggestion (same as exercises/suggest.ts). */
const MIN_SCORE = 0.2;

/**
 * Finds a user-owned record (custom food, saved meal, routine folder…) by id, or by case-insensitive name.
 * Unknown values answer with "did you mean" suggestions (closest names, with ids), or with `listHint`.
 */
export function resolveNamed<T extends { id: string; name: string }>(items: readonly T[], query: string, what: string, listHint: string): T {
  const byId = items.find((i) => i.id === query);
  if (byId) return byId;
  const key = query.trim().toLowerCase();
  const byName = items.filter((i) => i.name.trim().toLowerCase() === key);
  if (byName.length === 1) return byName[0]!;
  if (byName.length > 1) {
    throw new ApiError(400, 'bad_request', `${what} name '${query}' is ambiguous; pass one of these ids: ${byName.map((i) => i.id).join(', ')}`);
  }
  const suggestions = rankByName(query, items, (i) => [i.name], 3).filter((r) => r.score >= MIN_SCORE).map((r) => r.item);
  if (suggestions.length > 0) {
    throw new ApiError(404, 'not_found', `${what} '${query}' not found; did you mean ${suggestions.map((s) => `'${s.name}' (id ${s.id})`).join(', ')}?`,
      { suggestions: suggestions.map((s) => ({ id: s.id, name: s.name })) });
  }
  throw new ApiError(404, 'not_found', `${what} '${query}' not found; ${listHint}`);
}
