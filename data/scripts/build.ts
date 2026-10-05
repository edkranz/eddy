import { existsSync } from 'node:fs';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { toJson, toSql } from '../src/emit';
import { afcdNotice } from '../src/foods/attribution';
import { buildFoods, writeDerivedFoods } from '../src/foods/build-foods';
import { buildReference } from '../src/pipeline';
import { loadSkillFiles } from '../src/skills';
import type { Reference } from '../src/types';

const root = new URL('../../', import.meta.url);
const at = (p: string) => new URL(p, root);
const readJson = async <T>(p: string): Promise<T> => JSON.parse(await readFile(at(p), 'utf8')) as T;

const fedbPath = 'data/sources/free-exercise-db.json';
if (!existsSync(at(fedbPath))) {
  console.error('Missing data/sources/free-exercise-db.json. Run `pnpm seed:fetch` first.');
  process.exit(1);
}
const jsonOut = 'ios/Eddy/Resources/reference.json';
const previous = existsSync(at(jsonOut)) ? await readJson<Reference>(jsonOut) : null;
// M9: AFCD foods. Built from data/sources/afcd/*.xlsx only after the FSANZ licence was accepted
// (pnpm -C data fetch:afcd --accept-afcd-licence); otherwise reuses data/derived/afcd-foods.json, or none.
const dataRoot = fileURLToPath(at('data/'));
const foods = await buildFoods({ dataRoot });

const ref = buildReference({
  fedb: await readJson(fedbPath),
  muscles: await readJson('data/curated/muscles.json'),
  muscleMap: await readJson('data/curated/fedb-muscle-map.json'),
  overrides: await readJson('data/curated/exercise-overrides.json'),
  extras: await readJson('data/curated/exercises-extra.json'),
  exerciseDbMatches: await readJson('data/curated/exercisedb-matches.json'),
  // v1.1: hand-picked YouTube demo clips for curated stretches and skill steps with no other media.
  youtubeClips: await readJson('data/curated/youtube-media.json'),
  // M5: skill ladders. An invalid file, unknown exercise or prerequisite cycle fails the build.
  skills: await loadSkillFiles(fileURLToPath(at('data/skills/'))),
  // M7: built-in guided routine templates (bundle-only). An unknown or non-guidable exercise fails the build.
  routineTemplates: await readJson('data/curated/routine-templates.json'),
  foods,
  previous,
});

await mkdir(at('backend/seed/'), { recursive: true });
await mkdir(at('ios/Eddy/Resources/'), { recursive: true });
await writeFile(at('backend/seed/reference.sql'), toSql(ref));
await writeFile(at(jsonOut), toJson(ref));
await writeDerivedFoods(dataRoot, ref.foods);
// The FSANZ licence requires its notice (licence URL + Limitation of Data Statement) with every copy of the data:
// the app bundles it for Settings → Acknowledgements.
await mkdir(at('ios/Eddy/Resources/Licenses/'), { recursive: true });
await writeFile(at('ios/Eddy/Resources/Licenses/AFCD-NOTICE.txt'), `${afcdNotice()}\n`);
await writeFile(at('data/version.json'), JSON.stringify({ version: ref.version }, null, 2) + '\n');
console.log(
  `reference v${ref.version}${previous && previous.version === ref.version ? ' (unchanged)' : ''}: ` +
    `${ref.muscles.length} muscles, ${ref.exercises.length} exercises, ` +
    `${ref.skills.length} skills, ${ref.skill_steps.length} steps, ${ref.skill_step_prereqs.length} prerequisites, ` +
    `${ref.routine_templates.length} routine templates, ${ref.foods.length} AFCD foods`,
);
