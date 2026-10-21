import { assignFoodRefVersions, foodsChanged } from './foods/sql';
import type { FoodSeed, ReferenceFood } from './foods/types';
import type { SkillRows } from './skills';
import type { ExerciseDef, MuscleDef, MuscleRow, Reference } from './types';

/** Stable content key: the def fields only, in a fixed order, ignoring ref_version and sync bookkeeping. */
function exerciseKey(e: ExerciseDef): string {
  return JSON.stringify([
    e.id, e.name, e.source, e.category, e.equipment, e.equipment_alternatives ?? [], e.mechanic, e.force, e.level, e.instructions, e.tracking_type,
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
  /** Skill rows with their ref_version set (M5). A step whose prerequisites changed counts as changed. */
  skills: SkillRows;
  /** M9 AFCD foods with their ref_version. */
  foods: ReferenceFood[];
}

function skillKey(s: SkillRows['skills'][number]): string {
  return JSON.stringify([s.id, s.name, s.kind, s.straight_arm, s.description]);
}

function stepKey(st: SkillRows['skill_steps'][number], requires: string[]): string {
  return JSON.stringify([st.id, st.skill_id, st.sort, st.exercise_id, st.name, st.criterion, [...requires].sort()]);
}

function requiresByStep(prereqs: SkillRows['skill_step_prereqs']): Map<string, string[]> {
  const m = new Map<string, string[]>();
  for (const p of prereqs) m.set(p.step_id, [...(m.get(p.step_id) ?? []), p.requires_step_id]);
  return m;
}

/**
 * Decides the new reference version and each row's ref_version.
 * Unchanged rows keep their previous ref_version, so GET /v1/reference?since=N returns only real changes.
 * The version bumps by one only when something was added, changed or removed.
 */
export function assignRefVersions(
  prev: Reference | null,
  muscles: MuscleDef[],
  exercises: ExerciseDef[],
  skills: SkillRows = { skills: [], skill_steps: [], skill_step_prereqs: [] },
  foods: readonly FoodSeed[] = [],
): Versioned {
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

  const prevSkills = new Map((prev?.skills ?? []).map((s) => [s.id, s]));
  const prevSteps = new Map((prev?.skill_steps ?? []).map((s) => [s.id, s]));
  const prevRequires = requiresByStep(prev?.skill_step_prereqs ?? []);
  const requires = requiresByStep(skills.skill_step_prereqs);
  const skillRows = skills.skills.map((s) => {
    const old = prevSkills.get(s.id);
    const same = old !== undefined && skillKey(old) === skillKey(s);
    if (!same) changed = true;
    return { s, same, oldVersion: old?.ref_version };
  });
  const stepRows = skills.skill_steps.map((st) => {
    const old = prevSteps.get(st.id);
    const same = old !== undefined && stepKey(old, prevRequires.get(st.id) ?? []) === stepKey(st, requires.get(st.id) ?? []);
    if (!same) changed = true;
    return { st, same, oldVersion: old?.ref_version };
  });
  const skillIds = new Set(skills.skills.map((s) => s.id));
  if ([...prevSkills.keys()].some((id) => !skillIds.has(id))) changed = true;
  const stepIds = new Set(skills.skill_steps.map((s) => s.id));
  if ([...prevSteps.keys()].some((id) => !stepIds.has(id))) changed = true;

  if (foodsChanged(foods, prev?.foods ?? [])) changed = true;

  const version = changed ? next : prevVersion;
  return {
    version,
    muscles: muscleRows.map(({ m, same, oldVersion }) => ({ ...m, ref_version: same ? oldVersion! : version })),
    exerciseVersions: new Map(exerciseRows.map(({ id, same, oldVersion }) => [id, same ? oldVersion! : version])),
    skills: {
      skills: skillRows.map(({ s, same, oldVersion }) => ({ ...s, ref_version: same ? oldVersion! : version })),
      skill_steps: stepRows.map(({ st, same, oldVersion }) => ({ ...st, ref_version: same ? oldVersion! : version })),
      skill_step_prereqs: skills.skill_step_prereqs,
    },
    foods: assignFoodRefVersions(foods, prev?.foods ?? [], version),
  };
}
