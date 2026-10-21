import type { Category, ExerciseDef, ExerciseMuscle, FedbExercise, FedbMuscleMap, Role, TrackingType } from './types';
import { stretchTrackingFromName } from './mobility';
import { CANONICAL_MUSCLES } from './vocab';

export const FEDB_IMAGE_BASE = 'https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/';

/** free-exercise-db id → our slug: lowercase, runs of non-alphanumerics become one '-'. */
export function slugify(fedbId: string): string {
  return fedbId.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '');
}

const FEDB_EQUIPMENT: Record<string, string[]> = {
  'body only': [],
  barbell: ['barbell'],
  'e-z curl bar': ['ez_bar'],
  dumbbell: ['dumbbell'],
  kettlebells: ['kettlebell'],
  cable: ['cable'],
  machine: ['machine'],
  bands: ['bands'],
  'medicine ball': ['medicine_ball'],
  'exercise ball': ['exercise_ball'],
  'foam roll': ['foam_roller'],
  // The catalogue never uses the catch-all `other`: each such exercise is given real kit, an alternative set or [] by
  // data/curated/exercise-overrides.json, and validateReference rejects any that slips through.
  other: [],
};

export function mapEquipment(equipment: string | null): string[] {
  if (equipment === null) return [];
  const mapped = FEDB_EQUIPMENT[equipment];
  if (!mapped) throw new Error(`unknown free-exercise-db equipment "${equipment}"`);
  return [...mapped];
}

export function mapCategory(fedbCategory: string, equipment: string[]): Category {
  if (fedbCategory === 'stretching') return 'stretch';
  if (fedbCategory === 'cardio') return 'cardio';
  return equipment.length === 0 ? 'calisthenics' : 'strength';
}

const ONE_SIDED = /\b(one|single)[- ](arm|leg|legged)\b|\balternat/i;

export function inferTrackingType(e: FedbExercise, category: Category, equipment: string[]): TrackingType {
  // M7: free-exercise-db stretches are holds, foam rolling (SMR) or rep drills, by name. Curated overrides still win.
  if (category === 'stretch') return stretchTrackingFromName(e.name);
  if (category === 'cardio') return /stair|elliptical|jump rope|rope jumping/i.test(e.name) ? 'duration' : 'distance_duration';
  if (e.force === 'static') return 'hold';
  if (equipment.length === 0) return ONE_SIDED.test(e.name) ? 'reps_per_side' : 'bodyweight_reps';
  return 'weight_reps';
}

const MUSCLE_ORDER = new Map<string, number>(CANONICAL_MUSCLES.map((m, i) => [m, i]));

/** Primaries first, then canonical muscle order. */
export function sortMuscles(muscles: ExerciseMuscle[]): ExerciseMuscle[] {
  return [...muscles].sort(
    (a, b) =>
      (a.role === b.role ? 0 : a.role === 'primary' ? -1 : 1) ||
      (MUSCLE_ORDER.get(a.muscle_id) ?? 99) - (MUSCLE_ORDER.get(b.muscle_id) ?? 99),
  );
}

export function mapMuscles(e: FedbExercise, map: FedbMuscleMap): ExerciseMuscle[] {
  const roles = new Map<string, Role>();
  const add = (id: string, role: Role) => {
    if (roles.get(id) !== 'primary') roles.set(id, role);
  };
  const targets = (name: string) => {
    const t = map[name];
    if (!t) throw new Error(`${e.id}: free-exercise-db muscle "${name}" is not in fedb-muscle-map.json`);
    return t;
  };
  for (const name of e.primaryMuscles) for (const t of targets(name)) add(t.muscle_id, t.weight >= 1 ? 'primary' : 'secondary');
  for (const name of e.secondaryMuscles) for (const t of targets(name)) add(t.muscle_id, 'secondary');
  return sortMuscles([...roles].map(([muscle_id, role]) => ({ muscle_id, role })));
}

function setRole(muscles: ExerciseMuscle[], id: string, role: Role | null): ExerciseMuscle[] {
  const rest = muscles.filter((m) => m.muscle_id !== id);
  return sortMuscles(role === null ? rest : [...rest, { muscle_id: id, role }]);
}

/**
 * Name-based refinements for patterns the coarse free-exercise-db muscles get wrong
 * (e.g. "shoulders" on a rear-delt fly). Curated overrides run after these and win.
 */
export function applyNameRules(ex: ExerciseDef): ExerciseDef {
  const name = ex.name;
  let muscles = ex.muscles;
  const has = (id: string) => muscles.some((m) => m.muscle_id === id);

  if (/rear delt|reverse fl(y|ies|yes)|face pull|rear lateral/i.test(name)) {
    muscles = setRole(muscles, 'rear_delts', 'primary');
    if (has('front_delts')) muscles = setRole(muscles, 'front_delts', null);
    if (has('side_delts')) muscles = setRole(muscles, 'side_delts', 'secondary');
  } else if (/lateral raise|side lateral|upright row/i.test(name)) {
    muscles = setRole(muscles, 'side_delts', 'primary');
    if (has('front_delts')) muscles = setRole(muscles, 'front_delts', 'secondary');
  }
  if (/oblique|russian twist|side bridge|side plank|woodchop|windmill/i.test(name)) {
    muscles = setRole(muscles, 'obliques', 'primary');
  }
  if (/leg raise|knee raise|knee hip raise|hanging pike/i.test(name) && !has('hip_flexors')) {
    muscles = setRole(muscles, 'hip_flexors', 'secondary');
  }

  const eccentric_heavy = ex.eccentric_heavy || /romanian|stiff[- ]leg|good morning|glute ham|nordic|negative|eccentric/i.test(name);

  let bw_factor = ex.bw_factor;
  if (bw_factor === null && (ex.tracking_type === 'bodyweight_reps' || ex.tracking_type === 'reps_per_side')) {
    if (/pull-?ups?|chin-?ups?|\bdips?\b|muscle.?up/i.test(name)) bw_factor = 1.0;
    else if (/push-?ups?.*feet elevated/i.test(name)) bw_factor = 0.7;
    else if (/push-?ups?/i.test(name)) bw_factor = 0.64;
  }
  return { ...ex, muscles, eccentric_heavy, bw_factor };
}

/** Converts one free-exercise-db record into an ExerciseDef (before curated overrides). */
export function transformFedb(e: FedbExercise, map: FedbMuscleMap): ExerciseDef {
  const equipment = mapEquipment(e.equipment);
  // Category and tracking were always inferred from "has kit at all"; free-exercise-db's `other` is kit, so keep that.
  const kit = e.equipment === 'other' ? ['other'] : equipment;
  const category = mapCategory(e.category, kit);
  const base: ExerciseDef = {
    id: slugify(e.id),
    name: e.name,
    source: 'free-exercise-db',
    category,
    equipment,
    equipment_alternatives: [],
    mechanic: e.mechanic,
    force: e.force,
    level: e.level,
    instructions: e.instructions,
    tracking_type: inferTrackingType(e, category, kit),
    bw_factor: null,
    eccentric_heavy: false,
    straight_arm: false,
    muscles: mapMuscles(e, map),
    media: e.images.map((path) => ({
      kind: 'image' as const,
      source: 'fedb_img' as const,
      url: FEDB_IMAGE_BASE + path,
      credit: 'free-exercise-db',
      license: 'Unlicense',
    })),
    aliases: [],
  };
  return applyNameRules(base);
}
