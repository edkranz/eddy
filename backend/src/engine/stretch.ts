import type { EngineExercise, EngineInput, EngineSet } from './types';

/** Spec §7.2: flexibility gains plateau around 10 min per muscle per week. */
export const STRETCH_TARGET_MIN_7D = 10;
export const STRETCH_WINDOW_MS = 7 * 24 * 60 * 60 * 1000;
/** A single logged set counts for at most 10 minutes (guards typos and stuck timers). */
export const MAX_STRETCH_SET_S = 600;

const PER_SIDE = new Set(['hold_per_side', 'reps_per_side']);

/**
 * True for stretch and mobility exercises, whose time counts toward the stretching dose (spec §7.2).
 * They add no fatigue and no weekly hard sets: set-events.ts `isFatiguingSet` excludes them (spec §7.1).
 */
export function isStretchExercise(ex: Pick<EngineExercise, 'category'> | { category: string } | undefined): boolean {
  return ex !== undefined && (ex.category === 'stretch' || ex.category === 'mobility');
}

const positive = (n: number | null | undefined): number | undefined =>
  typeof n === 'number' && Number.isFinite(n) && n > 0 ? n : undefined;

/** Seconds of stretch time a set contributes: hold_s, else duration_s; per-side tracking with side NULL counts both sides. */
export function stretchSecondsForSet(
  set: Pick<EngineSet, 'holdS' | 'durationS' | 'side'>,
  ex: Pick<EngineExercise, 'category' | 'trackingType'>,
): number {
  if (!isStretchExercise(ex)) return 0;
  const raw = positive(set.holdS) ?? positive(set.durationS);
  if (raw === undefined) return 0;
  const perSide = Math.min(raw, MAX_STRETCH_SET_S);
  return PER_SIDE.has(ex.trackingType) && set.side == null ? perSide * 2 : perSide;
}

/** Stretch minutes per primary muscle over (now − 7 d, now], rounded to 0.1. Muscles with no time are absent. */
export function stretchMinutes7d(input: Pick<EngineInput, 'now' | 'sets' | 'exercises'>): Map<string, number> {
  const from = input.now - STRETCH_WINDOW_MS;
  const seconds = new Map<string, number>();
  for (const s of input.sets) {
    if (s.at <= from || s.at > input.now) continue;
    const ex = input.exercises.get(s.exerciseId);
    if (!ex) continue;
    const t = stretchSecondsForSet(s, ex);
    if (t === 0) continue;
    for (const m of ex.muscles) {
      if (m.role === 'primary') seconds.set(m.muscleId, (seconds.get(m.muscleId) ?? 0) + t);
    }
  }
  return new Map([...seconds].map(([id, s]) => [id, Math.round((s / 60) * 10) / 10]));
}

/**
 * Muscles each seeded flexibility skill (M5, data/skills) targets, keyed by skill id
 * (training-science.md "Flexibility metrics"). Unioned with the primary muscles of exercises its steps reference.
 */
export const FLEX_SKILL_MUSCLES: Readonly<Record<string, readonly string[]>> = {
  'toe-touch': ['hamstrings', 'calves', 'lower_back'],
  'straight-leg-raise': ['hamstrings'],
  'front-splits-left': ['hamstrings', 'hip_flexors', 'quads'],
  'front-splits-right': ['hamstrings', 'hip_flexors', 'quads'],
  'middle-splits': ['adductors', 'hamstrings'],
  pancake: ['adductors', 'hamstrings', 'lower_back'],
  bridge: ['lats', 'chest', 'hip_flexors', 'abs', 'quads'],
  'deep-squat': ['adductors', 'glutes', 'calves'],
  'ankle-dorsiflexion': ['calves'],
  'overhead-shoulder': ['lats', 'chest', 'front_delts'],
};

/** Sorted, unique muscles targeted by the given flexibility skills. */
export function resolveFlexGoalMuscles(
  skillIds: string[],
  stepExercises: { skillId: string; exerciseId: string }[],
  exercises: Map<string, { muscles: { muscleId: string; role: string }[] }>,
): string[] {
  const goals = new Set(skillIds);
  const out = new Set<string>();
  for (const id of goals) for (const m of FLEX_SKILL_MUSCLES[id] ?? []) out.add(m);
  for (const step of stepExercises) {
    if (!goals.has(step.skillId)) continue;
    for (const m of exercises.get(step.exerciseId)?.muscles ?? []) if (m.role === 'primary') out.add(m.muscleId);
  }
  return [...out].sort();
}

/** Attaches stretch_min_7d to muscles targeted by active flexibility goals (spec §7.2); others are returned unchanged. */
export function withStretchMinutes<M extends { id: string }>(
  muscles: M[],
  input: Pick<EngineInput, 'now' | 'sets' | 'exercises' | 'flexibilityGoalMuscles'>,
): (M & { stretch_min_7d?: number })[] {
  const goal = new Set(input.flexibilityGoalMuscles ?? []);
  if (goal.size === 0) return muscles;
  const minutes = stretchMinutes7d(input);
  return muscles.map((m) => (goal.has(m.id) ? { ...m, stretch_min_7d: minutes.get(m.id) ?? 0 } : m));
}
