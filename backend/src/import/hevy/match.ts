import type { ExerciseRow } from '../../exercises/repo';
import { normalizeName, rankByName } from '../../lib/fuzzy';

/** Fuzzy matches at or above this trigram similarity are accepted without asking the user. */
export const AUTO_ACCEPT = 0.9;

/** Score given to a match on the base name when the Hevy equipment qualifier agrees with the exercise. */
export const QUALIFIED_BASE_SCORE = 0.95;

export type MatchMethod = 'exact' | 'alias' | 'map' | 'fuzzy';

/** Hevy's "(Equipment)" suffixes → our equipment vocabulary. */
const QUALIFIER_EQUIPMENT: Record<string, string> = {
  barbell: 'barbell',
  dumbbell: 'dumbbell',
  machine: 'machine',
  'smith machine': 'machine',
  cable: 'cable',
  kettlebell: 'kettlebell',
  band: 'bands',
  'ez bar': 'ez_bar',
};

function splitQualifier(name: string): { base: string; equipment: string | undefined } | null {
  const m = /^(.*\S)\s*\(([^)]+)\)\s*$/.exec(name);
  return m ? { base: m[1]!, equipment: QUALIFIER_EQUIPMENT[m[2]!.trim().toLowerCase()] } : null;
}

export interface Suggestion {
  exercise_id: string;
  name: string;
  score: number;
}

export interface MatchResult {
  hevy_name: string;
  exercise_id: string | null;
  method: MatchMethod | null;
  score: number;
  suggestions: Suggestion[];
}

/**
 * Matches Hevy exercise names in spec order: exact name or alias (after normalisation), then the user's saved
 * hevy_exercise_map, then fuzzy: first the base name without Hevy's "(Equipment)" suffix when the equipment agrees,
 * then trigram similarity. Fuzzy results below AUTO_ACCEPT stay unmatched, with the top 3 suggestions.
 */
export function matchHevyNames(
  names: readonly string[],
  exercises: readonly ExerciseRow[],
  userMap: ReadonlyMap<string, string>,
): MatchResult[] {
  const sorted = [...exercises].sort((a, b) => a.id.localeCompare(b.id));
  const byName = new Map<string, string>();
  const byAlias = new Map<string, string>();
  for (const e of sorted) {
    const n = normalizeName(e.name);
    if (!byName.has(n)) byName.set(n, e.id);
    for (const a of e.aliases) {
      const k = normalizeName(a);
      if (!byAlias.has(k)) byAlias.set(k, e.id);
    }
  }
  const byId = new Map(sorted.map((e) => [e.id, e]));

  return names.map((hevyName) => {
    const key = normalizeName(hevyName);
    const exact = byName.get(key);
    if (exact) return { hevy_name: hevyName, exercise_id: exact, method: 'exact', score: 1, suggestions: [] };
    const alias = byAlias.get(key);
    if (alias) return { hevy_name: hevyName, exercise_id: alias, method: 'alias', score: 1, suggestions: [] };
    const mapped = userMap.get(hevyName);
    if (mapped && byId.has(mapped)) return { hevy_name: hevyName, exercise_id: mapped, method: 'map', score: 1, suggestions: [] };

    // "Leg Extension (Machine)" → "Leg Extensions", but only when the exercise really uses that equipment.
    const q = splitQualifier(hevyName);
    if (q?.equipment) {
      const baseKey = normalizeName(q.base);
      const id = byName.get(baseKey) ?? byAlias.get(baseKey);
      if (id && byId.get(id)!.equipment.includes(q.equipment)) {
        return { hevy_name: hevyName, exercise_id: id, method: 'fuzzy', score: QUALIFIED_BASE_SCORE, suggestions: [] };
      }
    }

    const ranked = rankByName(hevyName, sorted, (e) => [e.name, ...e.aliases], 3);
    const suggestions = ranked.map((r) => ({ exercise_id: r.item.id, name: r.item.name, score: r.score }));
    const best = ranked[0];
    if (best && best.score >= AUTO_ACCEPT) {
      return { hevy_name: hevyName, exercise_id: best.item.id, method: 'fuzzy', score: best.score, suggestions };
    }
    return { hevy_name: hevyName, exercise_id: null, method: null, score: best?.score ?? 0, suggestions };
  });
}
