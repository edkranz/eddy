/**
 * Optional: match data/sources/exercisedb.json (pnpm fetch:exercisedb) to our reference exercises.
 * Writes data/curated/exercisedb-matches.json (the build input) and data/curated/exercisedb-unmatched.json (a record
 * of exercises with no confident match). Hand decisions live in data/curated/exercisedb-review.json. Review the
 * diff of the matches file before committing it.
 */
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { matchExerciseDb, type ExerciseDbItem, type ExerciseDbReview, type OurExercise } from '../src/exercisedb';
import { headStatuses } from '../src/polite-fetch';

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

// Hotlinked GIFs must exist: some catalogue entries point at a missing file. Check each matched GIF once (HEAD,
// paced, cached in data/sources/), drop items whose GIF is gone, and re-match until every match resolves.
const statusFile = new URL('../sources/exercisedb-gif-status.json', import.meta.url);
const statuses: Record<string, number> = existsSync(statusFile) ? (JSON.parse(readFileSync(statusFile, 'utf8')) as Record<string, number>) : {};
const dead = new Set<string>();
let matches = matchExerciseDb(ours, theirs, review);
for (;;) {
  const checked = await headStatuses(Object.values(matches).map((m) => m.gif_url), {
    userAgent: 'Eddy-data-build/1.1 (+https://eddy.au; GIF existence check)',
    delayMs: Number(process.env.EXERCISEDB_DELAY_MS ?? 750),
    cache: {
      get: (url) => statuses[url],
      set: (url, status) => {
        statuses[url] = status;
        writeFileSync(statusFile, JSON.stringify(statuses, null, 2));
      },
    },
    log: console.warn,
  });
  const newlyDead = [...checked].filter(([url, status]) => status !== 200 && !dead.has(url)).map(([url]) => url);
  if (newlyDead.length === 0) break;
  for (const url of newlyDead) dead.add(url);
  console.log(`${newlyDead.length} matched GIFs are missing; re-matching without them`);
  const manualDead = Object.entries(review.manual ?? {}).filter(([, id]) => dead.has(theirs.find((t) => t.exerciseId === id)?.gifUrl ?? ''));
  if (manualDead.length > 0) throw new Error(`manual pairings with a missing GIF: ${manualDead.map(([k, v]) => `${k} → ${v}`).join(', ')}`);
  matches = matchExerciseDb(ours, theirs.filter((t) => !dead.has(t.gifUrl)), review);
}
const sorted = Object.fromEntries(Object.entries(matches).sort(([a], [b]) => a.localeCompare(b)));
const unmatched = ours.map((e) => e.id).filter((id) => !(id in matches)).sort();
writeFileSync(curated('exercisedb-matches.json'), `${JSON.stringify(sorted, null, 2)}\n`);
writeFileSync(curated('exercisedb-unmatched.json'), `${JSON.stringify(unmatched, null, 2)}\n`);
console.log(`matched ${Object.keys(sorted).length} of ${ours.length} exercises (${theirs.length} ExerciseDB items, ${dead.size} with a missing GIF); ${unmatched.length} unmatched`);
