import { z } from 'zod';
import { decodeRow, requireLiveRow, writeSyncedRow, writeSyncedRows, type WireRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { resolveNamed } from '../lib/resolve-named';
import { normalizeBarcode } from './barcode';
import { LogFoodItem, logFood, proteinToday } from './protein-service';
import { getFoodById } from './repo';
import type { FoodsDeps } from './service';

const r1 = (n: number) => Math.round(n * 10) / 10;
const bad = (message: string) => new ApiError(400, 'bad_request', message);
const IsoDateTime = z.string().datetime({ offset: true });
const Serving = z.object({ label: z.string().trim().min(1).max(60), grams: z.number().positive().max(5000) }).strict();

// ---------- food logs ----------

export const UpdateFoodLogInput = z.object({
  id: z.string().min(1).describe('Food log entry id from get_protein_log'),
  grams: z.number().positive().max(5000).nullable().optional().describe('New amount; protein and kcal are recomputed from the food unless you pass them'),
  protein_g: z.number().min(0).max(500).optional(),
  kcal: z.number().min(0).max(20000).nullable().optional(),
  at: IsoDateTime.optional(),
  note: z.string().trim().min(1).max(200).optional().describe('Display label of the entry'),
});
export type UpdateFoodLogInput = z.infer<typeof UpdateFoodLogInput>;

const foodLogNotFound = (id: string) => `food log entry '${id}' not found; call get_protein_log to list entry ids`;

function foodLogView(r: WireRow) {
  return {
    id: r.id as string, at: r.at as string, name: (r.note as string | null) ?? 'Quick add', food_id: (r.food_id as string | null) ?? null,
    grams: (r.grams as number | null) ?? null, protein_g: r.protein_g as number, kcal: (r.kcal as number | null) ?? null,
  };
}

export async function updateFoodLog(deps: FoodsDeps, input: UpdateFoodLogInput, now: number) {
  const row = await requireLiveRow(deps.db, deps.userId, 'food_logs', input.id, foodLogNotFound(input.id));
  const next: WireRow = { ...row };
  if (input.grams !== undefined) {
    next.grams = input.grams;
    const food = row.food_id ? await getFoodById(deps.db, deps.userId, row.food_id as string) : null;
    if (food && input.grams !== null) {
      if (input.protein_g === undefined) next.protein_g = r1((food.protein_per_100g * input.grams) / 100);
      if (input.kcal === undefined) next.kcal = food.kcal_per_100g === null ? null : Math.round((food.kcal_per_100g * input.grams) / 100);
    } else if (input.protein_g === undefined && input.grams !== null && typeof row.grams === 'number' && row.grams > 0) {
      // A quick add with grams: scale its protein with the amount.
      next.protein_g = r1(((row.protein_g as number) * input.grams) / row.grams);
    }
  }
  if (input.protein_g !== undefined) next.protein_g = r1(input.protein_g);
  if (input.kcal !== undefined) next.kcal = input.kcal;
  if (input.at !== undefined) next.at = new Date(input.at).toISOString();
  if (input.note !== undefined) next.note = input.note;
  const saved = await writeSyncedRow(deps.db, deps.userId, 'food_logs', next);
  return { entry: foodLogView(saved), today: await proteinToday(deps.db, deps.userId, now) };
}

export async function deleteFoodLog(deps: FoodsDeps, id: string, now: number) {
  const row = await requireLiveRow(deps.db, deps.userId, 'food_logs', id, foodLogNotFound(id));
  await writeSyncedRow(deps.db, deps.userId, 'food_logs', { ...row, deleted_at: new Date().toISOString() });
  return { deleted: foodLogView(row), today: await proteinToday(deps.db, deps.userId, now) };
}

// ---------- custom foods ----------

const foodFields = {
  name: z.string().trim().min(1).max(200),
  brand: z.string().trim().min(1).max(120),
  barcode: z.string().trim().min(1).max(20).describe('8-14 digit EAN/UPC'),
  protein_per_100g: z.number().min(0).max(100),
  kcal_per_100g: z.number().min(0).max(900),
  servings: z.array(Serving).max(10).describe('Named portions, e.g. [{"label":"1 scoop","grams":30}]'),
};

export const CreateCustomFoodInput = z.object({
  name: foodFields.name,
  brand: foodFields.brand.optional(),
  barcode: foodFields.barcode.optional(),
  protein_per_100g: foodFields.protein_per_100g,
  kcal_per_100g: foodFields.kcal_per_100g.optional(),
  servings: foodFields.servings.default([]),
});
export type CreateCustomFoodInput = z.infer<typeof CreateCustomFoodInput>;

export const UpdateCustomFoodInput = z.object({
  food: z.string().min(1).describe('Custom food id or exact name'),
  name: foodFields.name.optional(),
  brand: foodFields.brand.nullable().optional(),
  barcode: foodFields.barcode.nullable().optional(),
  protein_per_100g: foodFields.protein_per_100g.optional(),
  kcal_per_100g: foodFields.kcal_per_100g.nullable().optional(),
  servings: foodFields.servings.optional().describe('Replaces the serving list'),
});
export type UpdateCustomFoodInput = z.infer<typeof UpdateCustomFoodInput>;

function barcodeOf(raw: string | null | undefined): string | null {
  if (raw === null || raw === undefined) return null;
  const code = normalizeBarcode(raw);
  if (!code) throw bad(`barcode '${raw}' must be 8-14 digits (EAN-8, UPC-A, EAN-13 or GTIN-14)`);
  return code;
}

function customFoodView(r: WireRow) {
  return {
    id: r.id as string, source: 'custom', name: r.name as string, brand: (r.brand as string | null) ?? null, barcode: (r.barcode as string | null) ?? null,
    protein_per_100g: r.protein_per_100g as number, kcal_per_100g: (r.kcal_per_100g as number | null) ?? null,
    servings: Array.isArray(r.servings) ? r.servings : [],
  };
}

async function listCustomFoodRows(db: D1Database, userId: string): Promise<WireRow[]> {
  const { results } = await db.prepare('SELECT * FROM foods WHERE user_id = ? AND deleted_at IS NULL ORDER BY name').bind(userId).all<Record<string, unknown>>();
  return results.map((r) => decodeRow(SYNC_TABLES.foods!, r));
}

async function resolveCustomFood(db: D1Database, userId: string, query: string): Promise<WireRow> {
  const rows = await listCustomFoodRows(db, userId);
  try {
    return resolveNamed(rows as (WireRow & { id: string; name: string })[], query, 'custom food',
      'search with log_food(dry_run) or create it with create_custom_food');
  } catch (e) {
    const global = await getFoodById(db, userId, query);
    if (global && global.source !== 'custom') {
      throw bad(`food '${query}' (${global.name}) is a ${global.source} reference food; only custom foods can be changed. Create a custom copy with create_custom_food`);
    }
    throw e;
  }
}

export async function createCustomFood(db: D1Database, userId: string, input: CreateCustomFoodInput) {
  const row = await writeSyncedRow(db, userId, 'foods', {
    id: uuidv7(), name: input.name, brand: input.brand ?? null, barcode: barcodeOf(input.barcode),
    protein_per_100g: input.protein_per_100g, kcal_per_100g: input.kcal_per_100g ?? null, servings: input.servings,
  });
  return { food: customFoodView(row) };
}

export async function updateCustomFood(db: D1Database, userId: string, input: UpdateCustomFoodInput) {
  const row = await resolveCustomFood(db, userId, input.food);
  const saved = await writeSyncedRow(db, userId, 'foods', {
    ...row,
    name: input.name ?? row.name,
    brand: input.brand === undefined ? row.brand : input.brand,
    barcode: input.barcode === undefined ? row.barcode : barcodeOf(input.barcode),
    protein_per_100g: input.protein_per_100g ?? row.protein_per_100g,
    kcal_per_100g: input.kcal_per_100g === undefined ? row.kcal_per_100g : input.kcal_per_100g,
    servings: input.servings ?? row.servings ?? [],
  });
  return { food: customFoodView(saved), note: 'Past log entries keep their protein; only new logs use the new values.' };
}

export async function deleteCustomFood(db: D1Database, userId: string, query: string) {
  const row = await resolveCustomFood(db, userId, query);
  await writeSyncedRow(db, userId, 'foods', { ...row, deleted_at: new Date().toISOString() });
  return { deleted: row.id, name: row.name };
}

// ---------- saved meals ----------

export interface SavedMealItem { food_id: string | null; name: string; grams: number | null; protein_g: number; kcal: number | null }

export const CreateSavedMealInput = z.object({
  name: z.string().trim().min(1).max(120).describe('e.g. "Usual breakfast"'),
  items: z.array(LogFoodItem).min(1).max(30).describe('Same items as log_food: name + grams, food_id, or protein_g for a quick add'),
});
export type CreateSavedMealInput = z.infer<typeof CreateSavedMealInput>;

export const LogSavedMealInput = z.object({
  meal: z.string().min(1).describe('Saved meal id or name from list_saved_meals'),
  at: IsoDateTime.optional().describe('When it was eaten; defaults to now'),
  servings: z.number().positive().max(10).default(1).describe('Multiplier, e.g. 0.5 for half the meal'),
});
export type LogSavedMealInput = z.infer<typeof LogSavedMealInput>;

function mealItems(v: unknown): SavedMealItem[] {
  return Array.isArray(v) ? (v as SavedMealItem[]).filter((i) => i && typeof i.name === 'string' && typeof i.protein_g === 'number') : [];
}

function mealView(r: WireRow) {
  const items = mealItems(r.items);
  return { id: r.id as string, name: r.name as string, items, total_protein_g: r1(items.reduce((s, i) => s + i.protein_g, 0)) };
}

async function listMealRows(db: D1Database, userId: string): Promise<WireRow[]> {
  const { results } = await db.prepare('SELECT * FROM saved_meals WHERE user_id = ? AND deleted_at IS NULL ORDER BY name').bind(userId).all<Record<string, unknown>>();
  return results.map((r) => decodeRow(SYNC_TABLES.saved_meals!, r));
}

async function resolveMeal(db: D1Database, userId: string, query: string): Promise<WireRow> {
  return resolveNamed((await listMealRows(db, userId)) as (WireRow & { id: string; name: string })[], query, 'saved meal',
    'call list_saved_meals, or create it with create_saved_meal');
}

export async function listSavedMeals(db: D1Database, userId: string) {
  return { saved_meals: (await listMealRows(db, userId)).map(mealView) };
}

export async function createSavedMeal(deps: FoodsDeps, input: CreateSavedMealInput) {
  const resolved = await logFood(deps, { items: input.items, dry_run: true });
  const items: SavedMealItem[] = resolved.logged.map((i) => ({
    food_id: i.food_id, name: i.food_name ?? i.name, grams: i.grams, protein_g: i.protein_g, kcal: i.kcal,
  }));
  const row = await writeSyncedRow(deps.db, deps.userId, 'saved_meals', { id: uuidv7(), name: input.name, items });
  return { saved_meal: mealView(row), matched: resolved.logged.map((i) => ({ name: i.name, food_name: i.food_name, method: i.method })) };
}

export async function deleteSavedMeal(db: D1Database, userId: string, query: string) {
  const row = await resolveMeal(db, userId, query);
  await writeSyncedRow(db, userId, 'saved_meals', { ...row, deleted_at: new Date().toISOString() });
  return { deleted: row.id, name: row.name };
}

export async function logSavedMeal(deps: FoodsDeps, input: LogSavedMealInput, now: number) {
  const meal = mealView(await resolveMeal(deps.db, deps.userId, input.meal));
  if (meal.items.length === 0) throw bad(`saved meal '${meal.name}' has no items; delete it or create a new one`);
  const at = input.at ? new Date(input.at).toISOString() : new Date(now).toISOString();
  const k = input.servings;
  const rows = meal.items.map((i) => ({
    id: uuidv7(), at, food_id: i.food_id, grams: i.grams === null ? null : r1(i.grams * k), protein_g: r1(i.protein_g * k),
    kcal: i.kcal === null ? null : Math.round(i.kcal * k), note: i.name,
  }));
  const written = await writeSyncedRows(deps.db, deps.userId, rows.map((row) => ({ table: 'food_logs', row })));
  return {
    meal: meal.name, at, logged: written.map(foodLogView), total_protein_g: r1(rows.reduce((s, r) => s + r.protein_g, 0)),
    today: await proteinToday(deps.db, deps.userId, now),
  };
}
