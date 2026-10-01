import { toExerciseRow } from './emit';
import { applyExerciseDbMedia, type ExerciseDbMatches } from './exercisedb';
import { validateMuscleMap } from './muscles';
import { applyOverrides } from './overrides';
import { buildSkillRows, validateSkillRows, type SkillFile } from './skills';
import { transformFedb } from './transform';
import type { ExerciseDef, ExerciseOverride, FedbExercise, FedbMuscleMap, MuscleDef, Reference } from './types';
import { validateReference } from './validate';
import { assignRefVersions } from './versioning';

export interface BuildInputs {
  fedb: FedbExercise[];
  muscles: MuscleDef[];
  muscleMap: FedbMuscleMap;
  overrides: ExerciseOverride[];
  extras: ExerciseDef[];
  previous: Reference | null;
  /** ExerciseDB GIF matches (data/curated/exercisedb-matches.json). Omitted or {} adds no media. */
  exerciseDbMatches?: ExerciseDbMatches;
  /** M5 skill ladders (data/skills/*.json). Omitted means no skills. */
  skills?: SkillFile[];
}

/** Pure: sources in, validated Reference out. Throws with every problem listed when validation fails. */
export function buildReference(input: BuildInputs): Reference {
  const fedbMuscles = new Set(input.fedb.flatMap((e) => [...e.primaryMuscles, ...e.secondaryMuscles]));
  const mapErrors = validateMuscleMap(input.muscleMap, fedbMuscles);
  if (mapErrors.length > 0) throw new Error(`fedb-muscle-map.json:\n${mapErrors.join('\n')}`);

  const generated = input.fedb.map((e) => transformFedb(e, input.muscleMap));
  const defs = applyExerciseDbMedia(
    applyOverrides([...generated, ...input.extras], input.overrides),
    input.exerciseDbMatches ?? {},
  ).sort((a, b) => a.id.localeCompare(b.id));
  // M5: ladders are checked against the final exercise list (ids, tracking types), DAG and criterion schema.
  const skillRows = buildSkillRows(input.skills ?? [], 0);
  const skillErrors = validateSkillRows(skillRows, new Map(defs.map((d) => [d.id, d])));
  if (skillErrors.length > 0) throw new Error(`skill data invalid:\n  - ${skillErrors.join('\n  - ')}`);
  const versioned = assignRefVersions(input.previous, input.muscles, defs, skillRows);
  const ref: Reference = {
    version: versioned.version,
    muscles: versioned.muscles,
    exercises: defs.map((d) => toExerciseRow(d, versioned.exerciseVersions.get(d.id)!)),
    ...versioned.skills,
    foods: [],
  };
  const errors = validateReference(ref);
  if (errors.length > 0) throw new Error(`reference data is invalid:\n${errors.join('\n')}`);
  return ref;
}
