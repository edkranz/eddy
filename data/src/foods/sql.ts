import { afcdNotice } from './attribution';
import { upsertSql } from '../sql';
import type { FoodSeed, ReferenceFood } from './types';

/** Fixed timestamp for AFCD rows (Release 3 publication month) so builds are deterministic. */
export const REFERENCE_FOOD_TIMESTAMP = '2025-12-01T00:00:00.000Z';

const FOOD_COLUMNS = [
  'id', 'user_id', 'source', 'name', 'brand', 'barcode', 'protein_per_100g', 'kcal_per_100g', 'servings', 'ref_version',
  'created_at', 'updated_at', 'deleted_at', 'server_seq',
];

function lit(v: string | number | null): string {
  if (v === null) return 'NULL';
  if (typeof v === 'number') return Number.isFinite(v) ? String(v) : 'NULL';
  if (/[\r\n]/.test(v)) throw new Error(`raw newline in SQL literal: ${v.slice(0, 60)}`);
  return `'${v.replace(/'/g, "''")}'`;
}

function sameContent(a: FoodSeed, b: FoodSeed): boolean {
  return a.name === b.name && a.source === b.source && a.protein_per_100g === b.protein_per_100g
    && a.kcal_per_100g === b.kcal_per_100g && JSON.stringify(a.servings) === JSON.stringify(b.servings);
}

/** True when a food was added, edited or removed since `previous` (drives the reference version bump). */
export function foodsChanged(next: readonly FoodSeed[], previous: readonly FoodSeed[]): boolean {
  if (next.length !== previous.length) return true;
  const prev = new Map(previous.map((f) => [f.id, f]));
  return next.some((f) => {
    const old = prev.get(f.id);
    return !old || !sameContent(old, f);
  });
}

/** Unchanged rows keep their ref_version so /v1/reference?since= deltas stay small. */
export function assignFoodRefVersions(next: readonly FoodSeed[], previous: readonly ReferenceFood[], version: number): ReferenceFood[] {
  const prev = new Map(previous.map((f) => [f.id, f]));
  return next.map((f) => {
    const old = prev.get(f.id);
    return { ...f, ref_version: old && sameContent(old, f) ? old.ref_version : version };
  });
}

/**
 * backend/seed/reference.sql lines for the foods: the FSANZ notice as `--` comments (the licence requires it
 * with every copy), then one INSERT per line (backend/vitest.config.ts runs the seed line by line).
 */
export function foodsToSql(foods: readonly ReferenceFood[]): string[] {
  if (foods.length === 0) return [];
  const header = afcdNotice().split('\n').map((l) => `-- ${l}`);
  const inserts = foods.map((f) => upsertSql('foods', ['id'], FOOD_COLUMNS, [
    lit(f.id), 'NULL', lit(f.source), lit(f.name), lit(f.brand), lit(f.barcode), lit(f.protein_per_100g),
    lit(f.kcal_per_100g), lit(JSON.stringify(f.servings)), lit(f.ref_version),
    lit(REFERENCE_FOOD_TIMESTAMP), lit(REFERENCE_FOOD_TIMESTAMP), 'NULL', '0',
  ]));
  return [...header, ...inserts];
}
