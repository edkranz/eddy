import { ApiError } from '../lib/errors';
import { resolveEquipmentProfile } from '../profiles/service';
import { availableSet, BODYWEIGHT_EQUIPMENT, isDoable } from './doable';
import { loadCatalog, primaryMuscles, secondaryMuscles, type CatalogExercise } from './catalog';
import { rankExercises, searchTokens } from './ranking';
import { loadExerciseSettingsMap } from './settings';
import { suggestExercises } from './suggest';

export const EXERCISE_CATEGORIES = ['strength', 'calisthenics', 'stretch', 'mobility', 'cardio'] as const;
const DEFAULT_LIMIT = 20;
const MAX_LIMIT = 50;

export interface SearchQuery {
  q?: string; muscle?: string; equipment?: string; category?: string; limit?: number;
  /** Equipment profile id or name: only exercises doable with it (resolved by `searchExercises`). */
  equipmentProfile?: string;
  /** #39 - Exercise preferences: avoided exercises are left out unless this is true. */
  includeAvoided?: boolean;
}
export interface SearchHit {
  exercise_id: string; name: string; category: string; equipment: string[];
  /** Other equipment sets that also work (`[]` inside means body weight), so the coach can see why it fits a profile. */
  equipment_alternatives: string[][];
  primary_muscles: string[]; secondary_muscles: string[]; tracking_type: string; custom: boolean;
  /** The athlete's preference for this exercise (set_exercise_settings), or null. */
  preference: 'avoid' | 'prefer' | null;
}
export interface SearchResult { results: SearchHit[]; total: number; note?: string }

/**
 * Filters by muscle, equipment and category, then ranks text matches with the shared algorithm in `ranking.ts`
 * (exact > starts with > whole words > word prefixes > fuzzy > alias; preferred exercises, then logged ones, lead
 * their tier). Without `q` the results are alphabetical, preferred first. Avoided exercises are left out unless
 * `query.includeAvoided`.
 */
export function searchCatalog(
  catalog: Iterable<CatalogExercise>,
  muscleIds: Set<string>,
  query: SearchQuery,
  history: ReadonlyMap<string, number> = new Map(),
  /** The equipment of the resolved `equipmentProfile`; only exercises doable with it are kept. */
  profileEquipment: readonly string[] | null = null,
  /** exercise_id → the athlete's preference (#39 - Exercise preferences). */
  preferences: ReadonlyMap<string, 'avoid' | 'prefer'> = new Map(),
): SearchResult {
  const muscle = query.muscle?.trim().toLowerCase();
  if (muscle && !muscleIds.has(muscle)) {
    throw new ApiError(400, 'bad_request', `unknown muscle '${query.muscle}'; valid muscles: ${[...muscleIds].sort().join(', ')}`);
  }
  const category = query.category?.trim().toLowerCase();
  if (category && !(EXERCISE_CATEGORIES as readonly string[]).includes(category)) {
    throw new ApiError(400, 'bad_request', `unknown category '${query.category}'; valid categories: ${EXERCISE_CATEGORIES.join(', ')}`);
  }
  const equipment = query.equipment?.trim().toLowerCase();
  const limit = Math.min(Math.max(query.limit ?? DEFAULT_LIMIT, 1), MAX_LIMIT);
  const all = [...catalog];
  const have = profileEquipment ? availableSet(profileEquipment) : null;

  const filtered = all.filter((e) => {
    if (category && e.category !== category) return false;
    if (muscle && !e.muscles.some((m) => m.muscle_id === muscle)) return false;
    if (equipment) {
      const eq = e.equipment.map((x) => x.toLowerCase());
      if (BODYWEIGHT_EQUIPMENT.has(equipment) ? eq.length > 0 : !eq.includes(equipment)) return false;
    }
    if (have && !isDoable(e, have)) return false;
    return true;
  });
  const hasText = searchTokens(query.q ?? '').length > 0;
  const preferred = new Set([...preferences].filter(([, p]) => p === 'prefer').map(([id]) => id));
  const ranked = hasText
    ? rankExercises(query.q!, filtered, { history, preferred }).map((r) => r.item)
    : filtered.sort((a, b) => Number(preferred.has(b.id)) - Number(preferred.has(a.id)) || a.name.localeCompare(b.name));
  const matches = query.includeAvoided ? ranked : ranked.filter((e) => preferences.get(e.id) !== 'avoid');
  const hiddenAvoided = ranked.length - matches.length;

  const results = matches.slice(0, limit).map((e): SearchHit => ({
    exercise_id: e.id, name: e.name, category: e.category, equipment: e.equipment,
    equipment_alternatives: e.equipmentAlternatives,
    primary_muscles: primaryMuscles(e),
    secondary_muscles: secondaryMuscles(e),
    tracking_type: e.tracking_type, custom: e.custom,
    preference: preferences.get(e.id) ?? null,
  }));

  const out: SearchResult = { results, total: matches.length };
  if (hiddenAvoided > 0) {
    out.note = `${hiddenAvoided} avoided exercise${hiddenAvoided === 1 ? '' : 's'} left out; pass include_avoided to see ${hiddenAvoided === 1 ? 'it' : 'them'}`;
  }
  if (matches.length === 0 && query.q) {
    const close = suggestExercises(query.includeAvoided ? all : all.filter((e) => preferences.get(e.id) !== 'avoid'), query.q, 3);
    const none = close.length
      ? `no exercise matches '${query.q}'; closest names: ${close.map((s) => `'${s.id}' (${s.name})`).join(', ')}`
      : `no exercise matches '${query.q}'; try fewer words or filter by muscle`;
    out.note = out.note ? `${none}. ${out.note}` : none;
  }
  return out;
}

/** exercise_id → how many live workout entries the user has for it. */
export async function exerciseHistory(db: D1Database, userId: string): Promise<Map<string, number>> {
  const { results } = await db
    .prepare(`SELECT exercise_id, COUNT(*) AS n FROM workout_exercises WHERE user_id = ? AND deleted_at IS NULL GROUP BY exercise_id`)
    .bind(userId)
    .all<{ exercise_id: string; n: number }>();
  return new Map(results.map((r) => [r.exercise_id, r.n]));
}

export async function searchExercises(db: D1Database, userId: string, query: SearchQuery): Promise<SearchResult> {
  const catalog = await loadCatalog(db, userId);
  const { results } = await db.prepare('SELECT id FROM muscles').all<{ id: string }>();
  const history = query.q ? await exerciseHistory(db, userId) : new Map<string, number>();
  const profile = query.equipmentProfile ? await resolveEquipmentProfile(db, userId, query.equipmentProfile) : null;
  const preferences = new Map<string, 'avoid' | 'prefer'>();
  for (const [id, s] of await loadExerciseSettingsMap(db, userId)) if (s.preference) preferences.set(id, s.preference);
  return searchCatalog(catalog.values(), new Set(results.map((r) => r.id)), query, history, profile ? profile.equipment : null, preferences);
}
