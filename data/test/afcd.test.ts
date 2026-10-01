import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { afcdRowsToFoods, KJ_PER_KCAL } from '../src/foods/afcd';
import {
  AFCD_LIMITATION_STATEMENT, AFCD_LICENCE_URL, AFCD_AUSTRALIAN_DATA, afcdNotice,
} from '../src/foods/attribution';

const fixture = JSON.parse(readFileSync(join(__dirname, 'fixtures/afcd-nutrient-profiles.sample.json'), 'utf8')) as unknown[][];

describe('afcdRowsToFoods', () => {
  it('maps the real rows to foods sorted by id', () => {
    const foods = afcdRowsToFoods(fixture);
    expect(foods.map((f) => f.id)).toEqual(['afcd-f002590', 'afcd-f002594', 'afcd-f002963', 'afcd-f003729', 'afcd-f005634']);
    expect(foods.find((f) => f.id === 'afcd-f003729')).toEqual({
      id: 'afcd-f003729', source: 'afcd', name: 'Egg, chicken, whole, raw', brand: null, barcode: null,
      protein_per_100g: 12.6, kcal_per_100g: 127.4, servings: [],
    });
  });

  it('converts kJ to kcal with 4.184 and rounds to 0.1', () => {
    expect(KJ_PER_KCAL).toBe(4.184);
    const chicken = afcdRowsToFoods(fixture).find((f) => f.id === 'afcd-f002594')!;
    expect(chicken.kcal_per_100g).toBe(98.5); // 412 / 4.184 = 98.47
  });

  it('skips non-numeric protein, blank rows and duplicate keys', () => {
    const ids = afcdRowsToFoods(fixture).map((f) => f.id);
    expect(ids).not.toContain('afcd-f999998');
    expect(ids.filter((i) => i === 'afcd-f003729')).toHaveLength(1);
  });

  it('accepts numeric strings', () => {
    const rows = [fixture[2]!, ['F000001', 1, 'x', 'Numeric strings', '418.4', '0', '0', ' 10.25 ']];
    expect(afcdRowsToFoods(rows)[0]).toMatchObject({ protein_per_100g: 10.25, kcal_per_100g: 100 });
  });

  it('throws a clear error when the header row is missing', () => {
    expect(() => afcdRowsToFoods(fixture.slice(3))).toThrow(/Public Food Key/);
  });

  it('throws a clear error when the protein column is missing', () => {
    const header = (fixture[2] as string[]).slice(0, 7);
    expect(() => afcdRowsToFoods([header])).toThrow(/protein \(g\)/);
  });
});

describe('AFCD attribution', () => {
  it('carries the verbatim FSANZ Limitation of Data Statement', () => {
    expect(AFCD_LIMITATION_STATEMENT.startsWith('There are limitations associated with food composition databases.')).toBe(true);
    expect(AFCD_LIMITATION_STATEMENT.length).toBeGreaterThan(400);
  });

  it('builds a notice with licence URL, limitation statement and Australian-data statement', () => {
    const notice = afcdNotice();
    expect(notice).toContain(AFCD_LICENCE_URL);
    expect(notice).toContain(AFCD_LIMITATION_STATEMENT);
    expect(notice).toContain(AFCD_AUSTRALIAN_DATA);
  });
});
