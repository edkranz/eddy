/**
 * Closest-name suggestions for unknown exercise ids (spec §8 errors).
 * Reuses M1's trigram matcher (`lib/fuzzy.ts`) over the id (dashes as spaces), the name and any aliases.
 */
import { rankByName } from '../lib/fuzzy';

/** Below this trigram similarity a candidate is noise, not a suggestion. */
const MIN_SCORE = 0.2;

export function suggestExercises<T extends { id: string; name: string; aliases?: readonly string[] }>(
  candidates: readonly T[],
  query: string,
  limit = 3,
): T[] {
  return rankByName(query.replace(/[-_]+/g, ' '), candidates, (c) => [c.name, c.id.replace(/[-_]+/g, ' '), ...(c.aliases ?? [])], limit)
    .filter((r) => r.score >= MIN_SCORE)
    .map((r) => r.item);
}
