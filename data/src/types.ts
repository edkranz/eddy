/** One entry of free-exercise-db dist/exercises.json. */
export interface FedbExercise {
  id: string;
  name: string;
  force: string | null;
  level: string;
  mechanic: string | null;
  equipment: string | null;
  primaryMuscles: string[];
  secondaryMuscles: string[];
  instructions: string[];
  category: string;
  images: string[];
}

export type Region = 'upper' | 'arms' | 'core' | 'lower';

export interface MuscleDef {
  id: string;
  name: string;
  region: Region;
  musclemap_ids: string[];
  tau_h: number;
  capacity_c: number;
  weekly_target_min: number;
  weekly_target_max: number;
}

/** free-exercise-db muscle name → canonical muscles. weight 1 keeps the role; weight < 1 demotes primary to secondary. */
export type FedbMuscleMap = Record<string, { muscle_id: string; weight: number }[]>;

export type Role = 'primary' | 'secondary';
export interface ExerciseMuscle {
  muscle_id: string;
  role: Role;
}

export const CATEGORIES = ['strength', 'calisthenics', 'stretch', 'mobility', 'cardio'] as const;
export type Category = (typeof CATEGORIES)[number];

export const TRACKING_TYPES = [
  'weight_reps', 'bodyweight_reps', 'hold', 'reps_per_side', 'hold_per_side', 'duration', 'distance_duration',
] as const;
export type TrackingType = (typeof TRACKING_TYPES)[number];

export type { Media } from './media';
import type { Media } from './media';

/** An exercise before versioning: exactly the reference columns of `exercises` minus sync bookkeeping. */
export interface ExerciseDef {
  id: string;
  name: string;
  source: 'free-exercise-db' | 'curated';
  category: Category;
  equipment: string[];
  /** Other equipment sets the exercise can be done with (any one set fully owned is enough). `[]` inside means bodyweight. */
  equipment_alternatives: string[][];
  mechanic: string | null;
  force: string | null;
  level: string | null;
  instructions: string[];
  tracking_type: TrackingType;
  bw_factor: number | null;
  eccentric_heavy: boolean;
  straight_arm: boolean;
  muscles: ExerciseMuscle[];
  media: Media[];
  aliases: string[];
}

/** Per-exercise corrections. Fields present replace the generated value, except `aliases`, which are appended. */
export interface ExerciseOverride {
  id: string;
  name?: string;
  category?: Category;
  equipment?: string[];
  equipment_alternatives?: string[][];
  tracking_type?: TrackingType;
  bw_factor?: number | null;
  eccentric_heavy?: boolean;
  straight_arm?: boolean;
  muscles?: ExerciseMuscle[];
  aliases?: string[];
}

export interface MuscleRow extends MuscleDef {
  ref_version: number;
}

export interface ExerciseRow extends ExerciseDef {
  user_id: null;
  ref_version: number;
  created_at: string;
  updated_at: string;
  deleted_at: null;
  server_seq: 0;
}

import type { ReferenceFood } from './foods/types';
import type { RoutineTemplate } from './mobility';
import type { PrereqRow, SkillRow, SkillStepRow } from './skills';

/** The shape of ios/Eddy/Resources/reference.json and of GET /v1/reference (contracts §6, §9). */
export interface Reference {
  version: number;
  muscles: MuscleRow[];
  exercises: ExerciseRow[];
  skills: SkillRow[];
  skill_steps: SkillStepRow[];
  skill_step_prereqs: PrereqRow[];
  /** M9: AFCD reference foods (empty until the FSANZ licence is accepted and the xlsx is built). */
  foods: ReferenceFood[];
  /** M7: built-in guided routine templates. Bundle-only: not in D1, not in GET /v1/reference. */
  routine_templates: RoutineTemplate[];
}
