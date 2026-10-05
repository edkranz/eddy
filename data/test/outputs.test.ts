import { existsSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { toJson, toSql } from '../src/emit';
import { buildReference } from '../src/pipeline';
import { loadSkillFiles } from '../src/skills';
import type { Reference } from '../src/types';
import { validateReference } from '../src/validate';

const root = new URL('../../', import.meta.url);
const jsonPath = new URL('ios/Eddy/Resources/reference.json', root);
const sqlPath = new URL('backend/seed/reference.sql', root);
const sourcesPath = new URL('data/sources/free-exercise-db.json', root);
const foodsPath = new URL('data/derived/afcd-foods.json', root);
const read = <T>(u: URL): T => JSON.parse(readFileSync(u, 'utf8')) as T;

describe('committed reference outputs', () => {
  const ref = read<Reference>(jsonPath);
  const byId = new Map(ref.exercises.map((e) => [e.id, e]));

  it('pass schema validation', () => {
    expect(validateReference(ref)).toEqual([]);
    expect(ref.exercises.length).toBeGreaterThan(870);
  });

  it('have the SQL seed at the same version', () => {
    expect(readFileSync(sqlPath, 'utf8')).toContain(`VALUES ('version', '${ref.version}') ON CONFLICT`);
    expect(read<{ version: number }>(new URL('data/version.json', root)).version).toBe(ref.version);
  });

  it('carry the curated bodyweight factors and muscle fixes', () => {
    expect(byId.get('pullups')).toMatchObject({ bw_factor: 1, equipment: ['pull_up_bar'], tracking_type: 'bodyweight_reps' });
    expect(byId.get('pushups')!.bw_factor).toBe(0.64);
    expect(byId.get('dips-triceps-version')).toMatchObject({ bw_factor: 1, equipment: ['dip_bars'] });
    expect(byId.get('face-pull')!.muscles.filter((m) => m.role === 'primary').map((m) => m.muscle_id)).toEqual(['rear_delts', 'traps']);
    expect(byId.get('standing-military-press')!.muscles.slice(0, 2)).toEqual([
      { muscle_id: 'front_delts', role: 'primary' },
      { muscle_id: 'side_delts', role: 'secondary' },
    ]);
    expect(byId.get('plank')!.tracking_type).toBe('hold');
    expect(byId.get('romanian-deadlift')!.eccentric_heavy).toBe(true);
  });

  it.skipIf(!existsSync(sourcesPath))('are up to date with the sources (rebuild with `pnpm seed:build`)', async () => {
    const rebuilt = buildReference({
      fedb: read(sourcesPath),
      muscles: read(new URL('data/curated/muscles.json', root)),
      muscleMap: read(new URL('data/curated/fedb-muscle-map.json', root)),
      overrides: read(new URL('data/curated/exercise-overrides.json', root)),
      extras: read(new URL('data/curated/exercises-extra.json', root)),
      exerciseDbMatches: read(new URL('data/curated/exercisedb-matches.json', root)),
      youtubeClips: read(new URL('data/curated/youtube-media.json', root)),
      skills: await loadSkillFiles(fileURLToPath(new URL('data/skills/', root))),
      routineTemplates: read(new URL('data/curated/routine-templates.json', root)),
      // AFCD foods are committed as data/derived/afcd-foods.json once the licence is accepted.
      foods: existsSync(foodsPath) ? read(foodsPath) : undefined,
      previous: ref,
    });
    expect(toJson(rebuilt)).toBe(readFileSync(jsonPath, 'utf8'));
    expect(toSql(rebuilt)).toBe(readFileSync(sqlPath, 'utf8'));
  });
});
