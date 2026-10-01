import { describe, it, expect } from 'vitest';
import { mkdtemp, mkdir, readFile, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { readFileSync } from 'node:fs';
import { assignFoodRefVersions, foodsChanged, foodsToSql, REFERENCE_FOOD_TIMESTAMP } from '../src/foods/sql';
import { buildFoods, writeDerivedFoods } from '../src/foods/build-foods';
import type { FoodSeed, ReferenceFood } from '../src/foods/types';
import { buildReference, type BuildInputs } from '../src/pipeline';
import { toJson, toSql } from '../src/emit';
import type { MuscleDef, FedbMuscleMap } from '../src/types';

const seed = (id: string, name: string, protein = 10): FoodSeed => ({
  id, source: 'afcd', name, brand: null, barcode: null, protein_per_100g: protein, kcal_per_100g: 100, servings: [],
});
const fixture = JSON.parse(readFileSync(join(__dirname, 'fixtures/afcd-nutrient-profiles.sample.json'), 'utf8')) as unknown[][];

describe('assignFoodRefVersions', () => {
  it('keeps the old ref_version for unchanged rows and stamps new/changed rows', () => {
    const previous: ReferenceFood[] = [
      { ...seed('afcd-a', 'A'), ref_version: 3 },
      { ...seed('afcd-b', 'B'), ref_version: 3 },
    ];
    const next = [seed('afcd-a', 'A'), seed('afcd-b', 'B', 11), seed('afcd-c', 'C')];
    expect(assignFoodRefVersions(next, previous, 7).map((f) => [f.id, f.ref_version])).toEqual([
      ['afcd-a', 3], ['afcd-b', 7], ['afcd-c', 7],
    ]);
  });

  it('reports changes: added, edited and removed rows', () => {
    const previous: ReferenceFood[] = [{ ...seed('afcd-a', 'A'), ref_version: 3 }];
    expect(foodsChanged([seed('afcd-a', 'A')], previous)).toBe(false);
    expect(foodsChanged([seed('afcd-a', 'A', 12)], previous)).toBe(true);
    expect(foodsChanged([seed('afcd-a', 'A'), seed('afcd-b', 'B')], previous)).toBe(true);
    expect(foodsChanged([], previous)).toBe(true);
    expect(foodsChanged([], [])).toBe(false);
  });
});

describe('foodsToSql', () => {
  it('returns no lines for no foods', () => {
    expect(foodsToSql([])).toEqual([]);
  });

  it('escapes quotes, writes NULLs and the FSANZ notice as comments, one statement per line', () => {
    const lines = foodsToSql([{ ...seed('afcd-x', "Cow's milk"), kcal_per_100g: null, ref_version: 2 }]);
    expect(lines[0]).toMatch(/^-- Food composition data: Food Standards Australia New Zealand/);
    const inserts = lines.filter((l) => !l.startsWith('--'));
    expect(inserts).toHaveLength(1);
    expect(inserts[0]).toMatch(/^INSERT OR REPLACE INTO foods \(id, user_id, source, name/);
    expect(inserts[0]).toContain(`('afcd-x', NULL, 'afcd', 'Cow''s milk', NULL, NULL, 10, NULL, '[]', 2, '${REFERENCE_FOOD_TIMESTAMP}', '${REFERENCE_FOOD_TIMESTAMP}', NULL, 0)`);
    expect(lines.every((l) => !l.includes('\n'))).toBe(true);
  });
});

describe('buildFoods', () => {
  async function tempRoot(): Promise<string> {
    return mkdtemp(join(tmpdir(), 'eddy-foods-'));
  }

  it('skips with a message when there is no source and no derived file', async () => {
    const root = await tempRoot();
    const logs: string[] = [];
    expect(await buildFoods({ dataRoot: root, log: (m) => logs.push(m) })).toEqual([]);
    expect(logs.join('\n')).toMatch(/AFCD source not found.*skipping foods/s);
  });

  it('reuses the committed derived file when the source is absent', async () => {
    const root = await tempRoot();
    await mkdir(join(root, 'derived'), { recursive: true });
    await writeFile(join(root, 'derived/afcd-foods.json'), JSON.stringify([{ ...seed('afcd-a', 'A'), ref_version: 2 }]));
    const logs: string[] = [];
    expect(await buildFoods({ dataRoot: root, log: (m) => logs.push(m) })).toEqual([seed('afcd-a', 'A')]);
    expect(logs.join('\n')).toMatch(/reusing 1 foods/);
  });

  it('builds from the xlsx sheet', async () => {
    const root = await tempRoot();
    await mkdir(join(root, 'sources/afcd'), { recursive: true });
    await writeFile(join(root, 'sources/afcd/AFCD Release 3 - Nutrient profiles.xlsx'), 'stub');
    const foods = await buildFoods({
      dataRoot: root, log: () => {},
      readSheets: async () => [{ sheet: 'Contents', data: [] }, { sheet: 'All solids & liquids per 100 g', data: fixture }],
    });
    expect(foods).toHaveLength(5);
  });

  it('fails loudly when the workbook lacks the expected sheet', async () => {
    const root = await tempRoot();
    await mkdir(join(root, 'sources/afcd'), { recursive: true });
    await writeFile(join(root, 'sources/afcd/nutrient profiles.xlsx'), 'stub');
    await expect(buildFoods({ dataRoot: root, log: () => {}, readSheets: async () => [{ sheet: 'Other', data: [] }] }))
      .rejects.toThrow(/All solids & liquids per 100 g/);
  });

  it('writes the derived json and notice only when there are foods', async () => {
    const root = await tempRoot();
    await writeDerivedFoods(root, []);
    await expect(readFile(join(root, 'derived/afcd-foods.json'), 'utf8')).rejects.toThrow();
    const foods = [{ ...seed('afcd-a', 'A'), ref_version: 4 }];
    await writeDerivedFoods(root, foods);
    expect(JSON.parse(await readFile(join(root, 'derived/afcd-foods.json'), 'utf8'))).toEqual(foods);
    expect(await readFile(join(root, 'derived/AFCD-NOTICE.txt'), 'utf8')).toContain('Limitation of Data Statement');
  });
});

describe('foods in the reference build', () => {
  const read = <T>(p: string): T => JSON.parse(readFileSync(new URL(p, import.meta.url), 'utf8')) as T;
  const base = (over: Partial<BuildInputs> = {}): BuildInputs => ({
    fedb: [], muscles: read<MuscleDef[]>('../curated/muscles.json'), muscleMap: read<FedbMuscleMap>('../curated/fedb-muscle-map.json'),
    overrides: [], extras: [], previous: null, ...over,
  });

  it('versions foods with the rest of the reference and emits them to SQL and JSON', () => {
    const v1 = buildReference(base({ foods: [seed('afcd-a', 'A')] }));
    expect(v1.foods).toEqual([{ ...seed('afcd-a', 'A'), ref_version: 1 }]);
    expect(buildReference(base({ previous: v1, foods: [seed('afcd-a', 'A')] })).version).toBe(1);
    const v2 = buildReference(base({ previous: v1, foods: [seed('afcd-a', 'A'), seed('afcd-b', 'B')] }));
    expect(v2.version).toBe(2);
    expect(v2.foods.map((f) => [f.id, f.ref_version])).toEqual([['afcd-a', 1], ['afcd-b', 2]]);
    expect(toSql(v2)).toContain("INSERT OR REPLACE INTO foods (id, user_id, source, name, brand, barcode, protein_per_100g, kcal_per_100g, servings, ref_version, created_at, updated_at, deleted_at, server_seq) VALUES ('afcd-b'");
    expect(JSON.parse(toJson(v2)).foods).toHaveLength(2);
  });

  it('bumps the version when foods are removed', () => {
    const v1 = buildReference(base({ foods: [seed('afcd-a', 'A')] }));
    expect(buildReference(base({ previous: v1, foods: [] })).version).toBe(2);
  });
});
