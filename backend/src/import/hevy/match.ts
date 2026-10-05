import hevyTitles from '../../../../data/curated/hevy-aliases.json';
import { searchTokens } from '../../exercises/ranking';
import type { ExerciseRow } from '../../exercises/repo';
import { normalizeName, rankByName } from '../../lib/fuzzy';

/** Fuzzy matches at or above this trigram similarity are accepted without asking the user. */
export const AUTO_ACCEPT = 0.9;

/** Score given to a match on the base name when the Hevy equipment qualifier agrees with the exercise. */
export const QUALIFIED_BASE_SCORE = 0.95;

export type MatchMethod = 'curated' | 'exact' | 'alias' | 'map' | 'fuzzy';

/** data/curated/hevy-aliases.json: Hevy's own exercise titles → our exercise ids, hand-checked. */
export const HEVY_TITLES: Readonly<Record<string, string>> = hevyTitles;

/** Hevy's "(Equipment)" suffixes → the equipment an exercise must list to match. */
const QUALIFIER_EQUIPMENT: Record<string, readonly string[]> = {
  barbell: ['barbell', 'ez_bar'],
  dumbbell: ['dumbbell'],
  machine: ['machine'],
  'smith machine': ['machine'],
  'machine plates': ['machine'],
  cable: ['cable'],
  kettlebell: ['kettlebell'],
  band: ['bands'],
  'ez bar': ['ez_bar'],
};

/** Words that only restate the equipment; the remaining words name the movement. */
const EQUIPMENT_WORDS = new Set(['barbell', 'dumbbell', 'machine', 'smith', 'cable', 'kettlebell', 'band', 'ez', 'bar', 'plate']);

function splitQualifier(name: string): { base: string; equipment: readonly string[] | undefined } | null {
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
 * Matches Hevy exercise names in this order:
 * 1. the curated Hevy title table (`data/curated/hevy-aliases.json`);
 * 2. exact name, then alias (after normalisation, which moves Hevy's "(Equipment)" to the front);
 * 3. the user's saved hevy_exercise_map;
 * 4. the base name without the qualifier, when the exercise has that equipment;
 * 5. trigram similarity ≥ AUTO_ACCEPT, but only for an exercise that has the qualifier's equipment and contains
 *    every movement word of the Hevy name ("Bulgarian Split Squat" never becomes "Split Squat").
 * Anything else stays unmatched with the top 3 suggestions for the user to confirm.
 */
export function matchHevyNames(
  names: readonly string[],
  exercises: readonly ExerciseRow[],
  userMap: ReadonlyMap<string, string>,
  curated: Readonly<Record<string, string>> = HEVY_TITLES,
): MatchResult[] {
  const sorted = [...exercises].sort((a, b) => a.id.localeCompare(b.id));
  const byId = new Map(sorted.map((e) => [e.id, e]));
  const byTitle = new Map<string, string>();
  for (const [title, id] of Object.entries(curated)) if (byId.has(id)) byTitle.set(normalizeName(title), id);
  const byName = new Map<string, string>();
  const byAlias = new Map<string, string>();
  const words = new Map<string, Set<string>>();
  for (const e of sorted) {
    const n = normalizeName(e.name);
    if (!byName.has(n)) byName.set(n, e.id);
    for (const a of e.aliases) {
      const k = normalizeName(a);
      if (!byAlias.has(k)) byAlias.set(k, e.id);
    }
    words.set(e.id, new Set([e.name, ...e.aliases].flatMap(searchTokens)));
  }
  const hasEquipment = (e: ExerciseRow, wanted: readonly string[] | undefined) => !wanted || wanted.some((w) => e.equipment.includes(w));

  return names.map((hevyName) => {
    const key = normalizeName(hevyName);
    const found = (exercise_id: string, method: MatchMethod, score = 1): MatchResult => ({ hevy_name: hevyName, exercise_id, method, score, suggestions: [] });
    const curatedId = byTitle.get(key);
    if (curatedId) return found(curatedId, 'curated');
    const exact = byName.get(key);
    if (exact) return found(exact, 'exact');
    const alias = byAlias.get(key);
    if (alias) return found(alias, 'alias');
    const mapped = userMap.get(hevyName);
    if (mapped && byId.has(mapped)) return found(mapped, 'map');

    // "Leg Extension (Machine)" → "Leg Extensions", but only when the exercise really uses that equipment.
    const q = splitQualifier(hevyName);
    if (q?.equipment) {
      const baseKey = normalizeName(q.base);
      const id = byName.get(baseKey) ?? byAlias.get(baseKey);
      if (id && hasEquipment(byId.get(id)!, q.equipment)) return found(id, 'fuzzy', QUALIFIED_BASE_SCORE);
    }

    const ranked = rankByName(hevyName, sorted, (e) => [e.name, ...e.aliases], 3);
    const suggestions = ranked.map((r) => ({ exercise_id: r.item.id, name: r.item.name, score: r.score }));
    const movement = searchTokens(q?.base ?? hevyName).filter((w) => !EQUIPMENT_WORDS.has(w));
    const accept = ranked.find(
      (r) => r.score >= AUTO_ACCEPT && hasEquipment(r.item, q?.equipment) && movement.every((w) => words.get(r.item.id)!.has(w)),
    );
    if (accept) return { hevy_name: hevyName, exercise_id: accept.item.id, method: 'fuzzy', score: accept.score, suggestions };
    return { hevy_name: hevyName, exercise_id: null, method: null, score: ranked[0]?.score ?? 0, suggestions };
  });
}
