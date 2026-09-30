import type { ExerciseDef, MuscleDef, MuscleRow, Reference } from './types';

/** Stable content key: the def fields only, in a fixed order, ignoring ref_version and sync bookkeeping. */
function exerciseKey(e: ExerciseDef): string {
  return JSON.stringify([
    e.id, e.name, e.source, e.category, e.equipment, e.mechanic, e.force, e.level, e.instructions, e.tracking_type,
    e.bw_factor, e.eccentric_heavy, e.straight_arm, e.muscles, e.media, e.aliases,
  ]);
}

function muscleKey(m: MuscleDef): string {
  return JSON.stringify([
    m.id, m.name, m.region, m.musclemap_ids, m.tau_h, m.capacity_c, m.weekly_target_min, m.weekly_target_max,
  ]);
}

export interface Versioned {
  version: number;
  muscles: MuscleRow[];
  exerciseVersions: Map<string, number>;
}

/**
 * Decides the new reference version and each row's ref_version.
 * Unchanged rows keep their previous ref_version, so GET /v1/reference?since=N returns only real changes.
 * The version bumps by one only when something was added, changed or removed.
 */
export function assignRefVersions(prev: Reference | null, muscles: MuscleDef[], exercises: ExerciseDef[]): Versioned {
  const prevVersion = prev?.version ?? 0;
  const prevMuscles = new Map((prev?.muscles ?? []).map((m) => [m.id, m]));
  const prevExercises = new Map((prev?.exercises ?? []).map((e) => [e.id, e]));
  const next = prevVersion + 1;

  let changed = prev === null;
  const muscleRows = muscles.map((m) => {
    const old = prevMuscles.get(m.id);
    const same = old !== undefined && muscleKey(old) === muscleKey(m);
    if (!same) changed = true;
    return { m, same, oldVersion: old?.ref_version };
  });
  const exerciseRows = exercises.map((e) => {
    const old = prevExercises.get(e.id);
    const same = old !== undefined && exerciseKey(old) === exerciseKey(e);
    if (!same) changed = true;
    return { id: e.id, same, oldVersion: old?.ref_version };
  });
  const ids = new Set(exercises.map((e) => e.id));
  if ([...prevExercises.keys()].some((id) => !ids.has(id))) changed = true;
  const muscleIds = new Set(muscles.map((m) => m.id));
  if ([...prevMuscles.keys()].some((id) => !muscleIds.has(id))) changed = true;

  const version = changed ? next : prevVersion;
  return {
    version,
    muscles: muscleRows.map(({ m, same, oldVersion }) => ({ ...m, ref_version: same ? oldVersion! : version })),
    exerciseVersions: new Map(exerciseRows.map(({ id, same, oldVersion }) => [id, same ? oldVersion! : version])),
  };
}
