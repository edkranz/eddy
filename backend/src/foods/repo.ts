import { nowIso } from '../lib/time';
import { barcodeVariants } from './barcode';
import { maxMissing, rankFoods, SYNONYMS, tokenize, type RankedFood } from './rank';
import { FoodServing, type Food, type FoodSource } from './types';

interface FoodRow {
  id: string;
  user_id: string | null;
  source: FoodSource;
  name: string;
  brand: string | null;
  barcode: string | null;
  protein_per_100g: number;
  kcal_per_100g: number | null;
  servings: string;
  ref_version: number | null;
}

const COLS = 'id, user_id, source, name, brand, barcode, protein_per_100g, kcal_per_100g, servings, ref_version';
const VISIBLE = 'deleted_at IS NULL AND (user_id IS NULL OR user_id = ?)';

function parseServings(raw: string): Food['servings'] {
  try {
    const parsed = FoodServing.array().safeParse(JSON.parse(raw));
    return parsed.success ? parsed.data : [];
  } catch {
    return [];
  }
}

export function rowToFood(r: FoodRow): Food {
  return {
    id: r.id,
    source: r.source,
    name: r.name,
    brand: r.brand,
    barcode: r.barcode,
    protein_per_100g: r.protein_per_100g,
    kcal_per_100g: r.kcal_per_100g,
    servings: parseServings(r.servings),
  };
}

export function escapeLike(s: string): string {
  return s.replace(/[\\%_]/g, (m) => `\\${m}`);
}

/**
 * Candidates are rows with enough query tokens (or their synonyms) somewhere in the name or brand; rankFoods then
 * scores them properly. Allowing a missing token keeps "jasmine rice, cooked" from falling through to Open Food Facts.
 */
export async function searchLocalFoods(db: D1Database, userId: string, q: string, limit = 25): Promise<RankedFood[]> {
  const tokens = tokenize(q);
  if (tokens.length === 0) return [];
  const like = "LIKE ? ESCAPE '\\'";
  const binds: string[] = [];
  const hits = tokens.map((t) => {
    const alts = [t, ...(SYNONYMS[t] ?? [])];
    binds.push(...alts.map((a) => `%${escapeLike(a)}%`), `%${escapeLike(t)}%`);
    return `(CASE WHEN ${alts.map(() => `name ${like}`).join(' OR ')} OR IFNULL(brand, '') ${like} THEN 1 ELSE 0 END)`;
  });
  const { results } = await db
    .prepare(
      `SELECT ${COLS} FROM (SELECT ${COLS}, ${hits.join(' + ')} AS hits FROM foods WHERE ${VISIBLE})
       WHERE hits >= ? ORDER BY hits DESC LIMIT 300`,
    )
    .bind(...binds, userId, tokens.length - maxMissing(tokens.length))
    .all<FoodRow>();
  return rankFoods(q, results.map(rowToFood), limit);
}

export async function getFoodById(db: D1Database, userId: string, id: string): Promise<Food | null> {
  const row = await db.prepare(`SELECT ${COLS} FROM foods WHERE ${VISIBLE} AND id = ?`).bind(userId, id).first<FoodRow>();
  return row ? rowToFood(row) : null;
}

export async function findFoodByBarcode(db: D1Database, userId: string, code: string): Promise<Food | null> {
  const variants = barcodeVariants(code);
  const row = await db
    .prepare(
      `SELECT ${COLS} FROM foods WHERE ${VISIBLE} AND barcode IN (${variants.map(() => '?').join(', ')})
       ORDER BY (user_id IS NULL) ASC, updated_at DESC LIMIT 1`,
    )
    .bind(userId, ...variants)
    .first<FoodRow>();
  return row ? rowToFood(row) : null;
}

/** Caches Open Food Facts / USDA results as global rows. Never touches AFCD or custom rows. */
export async function cacheFoods(db: D1Database, foods: readonly Food[], now: string = nowIso()): Promise<void> {
  const cacheable = foods.filter((f) => f.source === 'off' || f.source === 'usda');
  if (cacheable.length === 0) return;
  const stmt = db.prepare(
    `INSERT INTO foods (id, user_id, source, name, brand, barcode, protein_per_100g, kcal_per_100g, servings, ref_version, created_at, updated_at, server_seq)
     VALUES (?, NULL, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?, 0)
     ON CONFLICT(id) DO UPDATE SET name = excluded.name, brand = excluded.brand, barcode = excluded.barcode,
       protein_per_100g = excluded.protein_per_100g, kcal_per_100g = excluded.kcal_per_100g,
       servings = excluded.servings, updated_at = excluded.updated_at
     WHERE foods.user_id IS NULL AND foods.source IN ('off', 'usda')`,
  );
  await db.batch(cacheable.map((f) => stmt.bind(
    f.id, f.source, f.name, f.brand, f.barcode, f.protein_per_100g, f.kcal_per_100g, JSON.stringify(f.servings), now, now,
  )));
}

export async function referenceFoodsSince(db: D1Database, since: number): Promise<(Food & { ref_version: number })[]> {
  const { results } = await db
    .prepare(`SELECT ${COLS} FROM foods WHERE user_id IS NULL AND source = 'afcd' AND deleted_at IS NULL AND ref_version > ? ORDER BY id`)
    .bind(since)
    .all<FoodRow>();
  return results.map((r) => ({ ...rowToFood(r), ref_version: r.ref_version ?? 0 }));
}
