/**
 * Optional: match data/sources/exercisedb.json (pnpm fetch:exercisedb) to our reference exercises.
 * Writes data/curated/exercisedb-matches.json (the build input) and data/curated/exercisedb-unmatched.json (a record
 * of exercises with no confident match). Hand decisions live in data/curated/exercisedb-review.json. Review the
 * diff of the matches file before committing it.
 */
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { matchExerciseDb, type ExerciseDbItem, type ExerciseDbReview, type OurExercise } from '../src/exercisedb';

interface ReferenceExercise { id: string; name: string; source: string; aliases: string[] | string; equipment: string[] | string }

const curated = (f: string) => new URL(`../curated/${f}`, import.meta.url);
const list = (v: string[] | string): string[] => (Array.isArray(v) ? v : (JSON.parse(v) as string[]));

const theirs = JSON.parse(readFileSync(new URL('../sources/exercisedb.json', import.meta.url), 'utf8')) as ExerciseDbItem[];
const reference = JSON.parse(
  readFileSync(new URL('../../ios/Eddy/Resources/reference.json', import.meta.url), 'utf8'),
) as { exercises: ReferenceExercise[] };
const review: ExerciseDbReview = existsSync(curated('exercisedb-review.json'))
  ? (JSON.parse(readFileSync(curated('exercisedb-review.json'), 'utf8')) as ExerciseDbReview)
  : {};

const ours: OurExercise[] = reference.exercises
  .filter((e) => e.source !== 'custom')
  .map((e) => ({ id: e.id, name: e.name, aliases: list(e.aliases), equipment: list(e.equipment) }));

const matches = matchExerciseDb(ours, theirs, review);
const sorted = Object.fromEntries(Object.entries(matches).sort(([a], [b]) => a.localeCompare(b)));
const unmatched = ours.map((e) => e.id).filter((id) => !(id in matches)).sort();
writeFileSync(curated('exercisedb-matches.json'), `${JSON.stringify(sorted, null, 2)}\n`);
writeFileSync(curated('exercisedb-unmatched.json'), `${JSON.stringify(unmatched, null, 2)}\n`);
console.log(`matched ${Object.keys(sorted).length} of ${ours.length} exercises (${theirs.length} ExerciseDB items); ${unmatched.length} unmatched`);
