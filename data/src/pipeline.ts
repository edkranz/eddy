import { toExerciseRow } from './emit';
import { applyExerciseDbMedia, type ExerciseDbMatches } from './exercisedb';
import { validateMuscleMap } from './muscles';
import { applyOverrides } from './overrides';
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
  const versioned = assignRefVersions(input.previous, input.muscles, defs);
  const ref: Reference = {
    version: versioned.version,
    muscles: versioned.muscles,
    exercises: defs.map((d) => toExerciseRow(d, versioned.exerciseVersions.get(d.id)!)),
    skills: [],
    skill_steps: [],
    skill_step_prereqs: [],
    foods: [],
  };
  const errors = validateReference(ref);
  if (errors.length > 0) throw new Error(`reference data is invalid:\n${errors.join('\n')}`);
  return ref;
}
