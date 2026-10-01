/** Optional: match data/sources/exercisedb.json to our reference exercises → data/curated/exercisedb-matches.json. */
import { readFileSync, writeFileSync } from 'node:fs';
import { matchExerciseDb, type ExerciseDbItem, type OurExercise } from '../src/exercisedb';

interface ReferenceExercise { id: string; name: string; source: string; aliases: string[] | string }

const theirs = JSON.parse(readFileSync(new URL('../sources/exercisedb.json', import.meta.url), 'utf8')) as ExerciseDbItem[];
const reference = JSON.parse(
  readFileSync(new URL('../../ios/Eddy/Resources/reference.json', import.meta.url), 'utf8'),
) as { exercises: ReferenceExercise[] };

const ours: OurExercise[] = reference.exercises
  .filter((e) => e.source !== 'custom')
  .map((e) => ({ id: e.id, name: e.name, aliases: Array.isArray(e.aliases) ? e.aliases : (JSON.parse(e.aliases) as string[]) }));

const matches = matchExerciseDb(ours, theirs);
const sorted = Object.fromEntries(Object.entries(matches).sort(([a], [b]) => a.localeCompare(b)));
writeFileSync(new URL('../curated/exercisedb-matches.json', import.meta.url), `${JSON.stringify(sorted, null, 2)}\n`);
console.log(`matched ${Object.keys(sorted).length} of ${ours.length} exercises (${theirs.length} ExerciseDB items)`);
