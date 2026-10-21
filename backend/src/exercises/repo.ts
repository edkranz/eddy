import { parseJsonColumn, parseStringSets } from '../lib/json';

export interface ExerciseMuscle {
  muscle_id: string;
  role: 'primary' | 'secondary';
}

export interface ExerciseRow {
  id: string;
  user_id: string | null;
  name: string;
  source: string;
  category: string;
  equipment: string[];
  /** Other equipment sets that also work (`[]` inside means bodyweight). Always an array of string arrays. */
  equipment_alternatives: string[][];
  mechanic: string | null;
  force: string | null;
  level: string | null;
  tracking_type: string;
  bw_factor: number | null;
  eccentric_heavy: boolean;
  straight_arm: boolean;
  muscles: ExerciseMuscle[];
  aliases: string[];
}

type Raw = Record<string, unknown>;

function toRow(r: Raw): ExerciseRow {
  return {
    id: r.id as string,
    user_id: (r.user_id as string | null) ?? null,
    name: r.name as string,
    source: r.source as string,
    category: r.category as string,
    equipment: parseJsonColumn<string[]>(r.equipment) ?? [],
    equipment_alternatives: parseStringSets(r.equipment_alternatives),
    mechanic: (r.mechanic as string | null) ?? null,
    force: (r.force as string | null) ?? null,
    level: (r.level as string | null) ?? null,
    tracking_type: r.tracking_type as string,
    bw_factor: (r.bw_factor as number | null) ?? null,
    eccentric_heavy: r.eccentric_heavy === 1,
    straight_arm: r.straight_arm === 1,
    muscles: parseJsonColumn<ExerciseMuscle[]>(r.muscles) ?? [],
    aliases: parseJsonColumn<string[]>(r.aliases) ?? [],
  };
}

/** Global reference exercises plus the user's own custom ones, excluding tombstones. About 1k rows. */
export async function loadExercises(db: D1Database, userId: string): Promise<ExerciseRow[]> {
  const { results } = await db
    .prepare(
      `SELECT id, user_id, name, source, category, equipment, equipment_alternatives, mechanic, force, level, tracking_type, bw_factor,
              eccentric_heavy, straight_arm, muscles, aliases
       FROM exercises WHERE deleted_at IS NULL AND (user_id IS NULL OR user_id = ?)`,
    )
    .bind(userId)
    .all<Raw>();
  return results.map(toRow);
}

export function primaryMuscles(e: { muscles: readonly ExerciseMuscle[] }): string[] {
  return e.muscles.filter((m) => m.role === 'primary').map((m) => m.muscle_id);
}

export function secondaryMuscles(e: { muscles: readonly ExerciseMuscle[] }): string[] {
  return e.muscles.filter((m) => m.role === 'secondary').map((m) => m.muscle_id);
}
