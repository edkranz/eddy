import { ApiError } from '../lib/errors';
import { loadCatalog, primaryMuscles, secondaryMuscles, type CatalogExercise } from './catalog';
import { suggestExercises } from './suggest';

export const EXERCISE_CATEGORIES = ['strength', 'calisthenics', 'stretch', 'mobility', 'cardio'] as const;
const DEFAULT_LIMIT = 20;
/** Equipment filter values that mean "no equipment" (stored as `[]`, contracts §12.3). */
const BODYWEIGHT = new Set(['bodyweight', 'body weight', 'body only', 'none']);
const MAX_LIMIT = 50;

export interface SearchQuery { q?: string; muscle?: string; equipment?: string; category?: string; limit?: number }
export interface SearchHit {
  exercise_id: string; name: string; category: string; equipment: string[];
  primary_muscles: string[]; secondary_muscles: string[]; tracking_type: string; custom: boolean;
}
export interface SearchResult { results: SearchHit[]; total: number; note?: string }

const norm = (s: string) => s.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();

export function searchCatalog(catalog: Iterable<CatalogExercise>, muscleIds: Set<string>, query: SearchQuery): SearchResult {
  const muscle = query.muscle?.trim().toLowerCase();
  if (muscle && !muscleIds.has(muscle)) {
    throw new ApiError(400, 'bad_request', `unknown muscle '${query.muscle}'; valid muscles: ${[...muscleIds].sort().join(', ')}`);
  }
  const category = query.category?.trim().toLowerCase();
  if (category && !(EXERCISE_CATEGORIES as readonly string[]).includes(category)) {
    throw new ApiError(400, 'bad_request', `unknown category '${query.category}'; valid categories: ${EXERCISE_CATEGORIES.join(', ')}`);
  }
  const equipment = query.equipment?.trim().toLowerCase();
  const tokens = query.q ? norm(query.q).split(' ').filter(Boolean) : [];
  const limit = Math.min(Math.max(query.limit ?? DEFAULT_LIMIT, 1), MAX_LIMIT);
  const all = [...catalog];

  const matches = all.filter((e) => {
    if (category && e.category !== category) return false;
    if (muscle && !e.muscles.some((m) => m.muscle_id === muscle)) return false;
    if (equipment) {
      const eq = e.equipment.map((x) => x.toLowerCase());
      if (BODYWEIGHT.has(equipment) ? eq.length > 0 : !eq.includes(equipment)) return false;
    }
    if (tokens.length) {
      const hay = norm(`${e.id} ${e.name} ${e.aliases.join(' ')}`);
      if (!tokens.every((t) => hay.includes(t))) return false;
    }
    return true;
  });

  const q = query.q ? norm(query.q) : '';
  const rank = (e: CatalogExercise) => (norm(e.name) === q || norm(e.id) === q ? 0 : norm(e.name).startsWith(q) ? 1 : 2);
  matches.sort((a, b) => rank(a) - rank(b) || a.name.localeCompare(b.name));

  const results = matches.slice(0, limit).map((e) => ({
    exercise_id: e.id, name: e.name, category: e.category, equipment: e.equipment,
    primary_muscles: primaryMuscles(e),
    secondary_muscles: secondaryMuscles(e),
    tracking_type: e.tracking_type, custom: e.custom,
  }));

  const out: SearchResult = { results, total: matches.length };
  if (matches.length === 0 && query.q) {
    const close = suggestExercises(all, query.q, 3);
    out.note = close.length
      ? `no exercise matches '${query.q}'; closest names: ${close.map((s) => `'${s.id}' (${s.name})`).join(', ')}`
      : `no exercise matches '${query.q}'; try fewer words or filter by muscle`;
  }
  return out;
}

export async function searchExercises(db: D1Database, userId: string, query: SearchQuery): Promise<SearchResult> {
  const catalog = await loadCatalog(db, userId);
  const { results } = await db.prepare('SELECT id FROM muscles').all<{ id: string }>();
  return searchCatalog(catalog.values(), new Set(results.map((r) => r.id)), query);
}
