import { loadExercises, type ExerciseMuscle, type ExerciseRow } from './repo';

export type MuscleRole = ExerciseMuscle['role'];

/** The exercise fields the planner, validator and MCP tools need. */
export interface CatalogExercise {
  id: string;
  name: string;
  category: string;
  /** Contracts §12.3 vocabulary; `[]` means body weight only. */
  equipment: string[];
  /** Other equipment sets the exercise can be done with; `[]` inside means bodyweight. Doable when `equipment` or any set is owned. */
  equipmentAlternatives: string[][];
  muscles: ExerciseMuscle[];
  aliases: string[];
  tracking_type: string;
  straight_arm: boolean;
  /** free-exercise-db difficulty (beginner/intermediate/expert); search ranks easier, more common lifts first. */
  level?: string | null;
  /** True for the user's own custom exercise. */
  custom: boolean;
}

export function toCatalogExercise(row: ExerciseRow): CatalogExercise {
  return {
    id: row.id,
    name: row.name,
    category: row.category,
    equipment: row.equipment,
    equipmentAlternatives: row.equipment_alternatives,
    muscles: row.muscles,
    aliases: row.aliases,
    tracking_type: row.tracking_type,
    straight_arm: row.straight_arm,
    level: row.level,
    custom: row.user_id !== null,
  };
}

/** Global exercises plus the user's custom ones (M1 `loadExercises` already drops tombstones), keyed by id. */
export async function loadCatalog(db: D1Database, userId: string): Promise<Map<string, CatalogExercise>> {
  const map = new Map<string, CatalogExercise>();
  for (const row of await loadExercises(db, userId)) map.set(row.id, toCatalogExercise(row));
  return map;
}

export { primaryMuscles, secondaryMuscles } from './repo';
