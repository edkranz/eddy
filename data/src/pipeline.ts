import { toExerciseRow } from './emit';
import { applyExerciseDbMedia, type ExerciseDbMatches } from './exercisedb';
import { validateMuscleMap } from './muscles';
import { buildRoutineTemplates, type RoutineTemplateSource } from './mobility';
import { applyOverrides } from './overrides';
import { buildSkillRows, validateSkillRows, type SkillFile } from './skills';
import { transformFedb } from './transform';
import type { FoodSeed } from './foods/types';
import type { ExerciseDef, ExerciseOverride, FedbExercise, FedbMuscleMap, MuscleDef, Reference } from './types';
import { validateReference } from './validate';
import { assignRefVersions } from './versioning';
import { applyYoutubeMedia, type YoutubeClip } from './youtube';

export interface BuildInputs {
  fedb: FedbExercise[];
  muscles: MuscleDef[];
  muscleMap: FedbMuscleMap;
  overrides: ExerciseOverride[];
  extras: ExerciseDef[];
  previous: Reference | null;
  /** ExerciseDB GIF matches (data/curated/exercisedb-matches.json). Omitted or {} adds no media. */
  exerciseDbMatches?: ExerciseDbMatches;
  /** v1.1 hand-picked YouTube demo clips (data/curated/youtube-media.json). Omitted means none. */
  youtubeClips?: YoutubeClip[];
  /** M5 skill ladders (data/skills/*.json). Omitted means no skills. */
  skills?: SkillFile[];
  /** M7 built-in routine templates (data/curated/routine-templates.json). Omitted means none. */
  routineTemplates?: RoutineTemplateSource[];
  /** M9 AFCD foods (data/src/foods/build-foods.ts). Omitted means none. */
  foods?: FoodSeed[];
}

/** Curated extras may omit equipment_alternatives; the catalogue column is always present. */
const withAlternatives = (e: ExerciseDef): ExerciseDef => ({ ...e, equipment_alternatives: e.equipment_alternatives ?? [] });

/** Pure: sources in, validated Reference out. Throws with every problem listed when validation fails. */
export function buildReference(input: BuildInputs): Reference {
  const fedbMuscles = new Set(input.fedb.flatMap((e) => [...e.primaryMuscles, ...e.secondaryMuscles]));
  const mapErrors = validateMuscleMap(input.muscleMap, fedbMuscles);
  if (mapErrors.length > 0) throw new Error(`fedb-muscle-map.json:\n${mapErrors.join('\n')}`);

  const generated = input.fedb.map((e) => transformFedb(e, input.muscleMap));
  // Media is appended before versioning, so a new GIF or clip bumps only that row's ref_version.
  const defs = applyYoutubeMedia(
    applyExerciseDbMedia(applyOverrides([...generated, ...input.extras.map(withAlternatives)], input.overrides), input.exerciseDbMatches ?? {}),
    input.youtubeClips ?? [],
  ).sort((a, b) => a.id.localeCompare(b.id));
  // M5: ladders are checked against the final exercise list (ids, tracking types), DAG and criterion schema.
  const skillRows = buildSkillRows(input.skills ?? [], 0);
  const skillErrors = validateSkillRows(skillRows, new Map(defs.map((d) => [d.id, d])));
  if (skillErrors.length > 0) throw new Error(`skill data invalid:\n  - ${skillErrors.join('\n  - ')}`);
  // M7: templates are checked against the final exercise list (ids, guidable tracking, set timing).
  const routineTemplates = buildRoutineTemplates(input.routineTemplates ?? [], new Map(defs.map((d) => [d.id, d])));
  const versioned = assignRefVersions(input.previous, input.muscles, defs, skillRows, input.foods ?? []);
  const ref: Reference = {
    version: versioned.version,
    muscles: versioned.muscles,
    exercises: defs.map((d) => toExerciseRow(d, versioned.exerciseVersions.get(d.id)!)),
    ...versioned.skills,
    foods: versioned.foods,
    routine_templates: routineTemplates,
  };
  const errors = validateReference(ref);
  if (errors.length > 0) throw new Error(`reference data is invalid:\n${errors.join('\n')}`);
  return ref;
}
