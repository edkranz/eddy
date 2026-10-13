import { describe, it, expect } from 'vitest';
import { env } from 'cloudflare:test';
import { createTestUser } from './helpers';
import { insertGlobalFood } from './protein-helpers';
import { searchFoods, type FoodsDeps } from '../src/foods/service';
import { logFood } from '../src/foods/protein-service';
import type { Fetcher } from '../src/foods/types';

// Regressions from the 13 Oct 2026 log_food report: generic names matched unrelated Open Food Facts products although
// AFCD had the food. AFCD rows are the real ones (also in seed/reference.sql); OFF hits are the products OFF returned.

const AFCD = [
  { id: 'afcd-f003721', name: 'Egg, chicken, whole, hard-boiled', protein: 12.4, kcal: 136 },
  { id: 'afcd-f003725', name: 'Egg, chicken, whole, poached', protein: 13.1, kcal: 132.6 },
  { id: 'afcd-f003729', name: 'Egg, chicken, whole, raw', protein: 12.6, kcal: 127.4 },
  { id: 'afcd-f006038', name: 'Noodle, rice stick, boiled, drained', protein: 2.5, kcal: 119 },
  { id: 'afcd-f007661', name: 'Rice, white, boiled or rice cooker, no added salt', protein: 3.1, kcal: 157.5 },
  { id: 'afcd-f007682', name: 'Rice, white, uncooked', protein: 7, kcal: 339.9 },
  { id: 'afcd-f007641', name: 'Rice, brown, boiled, no added salt', protein: 4.1, kcal: 165.6 },
];

const QUENELLES = {
  code: '3266140063405', product_name: 'Quenelles cèpes - façon persillade',
  nutriments: { proteins_100g: 7.1, 'energy-kcal_100g': 193, carbohydrates_100g: 16, fat_100g: 11 },
};
const PAD_SEE_EW = {
  code: '0851070006405', product_name: 'Pre-cooked pad see ew sauce, tofu and vegetables with rice noodles and sesame seeds real meal kit, pad see ew',
  serving_size: '90 g (90 g)', serving_quantity: 90,
  nutriments: { proteins_100g: 3.33, proteins_serving: 3, 'energy-kcal_100g': 211, 'energy-kcal_serving': 190, carbohydrates_100g: 33.33, fat_100g: 6.67 },
};
const JASMINE = {
  code: '0085239301821', product_name: 'Jasmine cooked rice', serving_size: '1 cup (160 g)', serving_quantity: 160,
  nutriments: { proteins_100g: 3.75, proteins_serving: 6, 'energy-kcal_100g': 225, 'energy-kcal_serving': 360, carbohydrates_100g: 48.12, fat_100g: 0.62 },
};

const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { 'content-type': 'application/json' } });
function offReturns(hits: unknown[]): Fetcher {
  return async (input) => json(new URL(input.toString()).host === 'api.nal.usda.gov' ? { foods: [] } : { hits });
}

async function deps(fetcher: Fetcher): Promise<FoodsDeps> {
  for (const f of AFCD) {
    await env.DB.prepare(
      `INSERT OR IGNORE INTO foods (id, user_id, source, name, brand, barcode, protein_per_100g, kcal_per_100g, servings, ref_version, created_at, updated_at, server_seq)
       VALUES (?, NULL, 'afcd', ?, NULL, NULL, ?, ?, '[]', 8, '2025-12-01T00:00:00.000Z', '2025-12-01T00:00:00.000Z', 0)`,
    ).bind(f.id, f.name, f.protein, f.kcal).run();
  }
  const { userId } = await createTestUser(env);
  return { db: env.DB, userId, fetcher, usdaApiKey: 'TEST' };
}

describe('generic food names prefer AFCD (bug report 13 Oct 2026)', () => {
  it('"egg, whole, cooked" matches a cooked AFCD whole egg, never the quenelles', async () => {
    const d = await deps(offReturns([QUENELLES]));
    const foods = await searchFoods(d, 'egg, whole, cooked');
    expect(foods[0]).toMatchObject({ source: 'afcd', confidence: 'high' });
    expect(foods[0]!.name).toMatch(/^Egg, chicken, whole, (hard-boiled|poached)$/);
    expect(foods.map((f) => f.id)).not.toContain('off-3266140063405');

    const res = await logFood(d, { items: [{ name: 'egg, whole, cooked', grams: 150 }], dry_run: true });
    expect(res.logged[0]).toMatchObject({ food_source: 'afcd', confidence: 'high', method: 'search' });
    expect(res.logged[0]!.protein_g).toBeGreaterThan(18);
  });

  it('"rice noodles, cooked" matches AFCD boiled rice noodles above the meal kit', async () => {
    const d = await deps(offReturns([PAD_SEE_EW]));
    const foods = await searchFoods(d, 'rice noodles, cooked');
    expect(foods[0]).toMatchObject({ id: 'afcd-f006038', confidence: 'high' });
    const kit = foods.find((f) => f.id === 'off-0851070006405');
    expect(kit).toMatchObject({ confidence: 'low', warning: expect.stringMatching(/mixed dish|meal kit/) });

    const res = await logFood(d, { items: [{ name: 'rice noodles, cooked', grams: 250 }], dry_run: true });
    expect(res.logged[0]).toMatchObject({ food_id: 'afcd-f006038', food_name: 'Noodle, rice stick, boiled, drained', food_source: 'afcd' });
  });

  it('"jasmine rice, cooked" matches AFCD boiled white rice and flags the 225 kcal/100 g product', async () => {
    const d = await deps(offReturns([JASMINE]));
    const foods = await searchFoods(d, 'jasmine rice, cooked');
    expect(foods[0]).toMatchObject({ id: 'afcd-f007661', confidence: 'high' });
    expect(foods.map((f) => f.id)).not.toContain('afcd-f007682'); // "uncooked" is not "cooked"
    const off = foods.find((f) => f.id === 'off-0085239301821');
    expect(off).toMatchObject({ confidence: 'low', warning: expect.stringMatching(/225 kcal/) });
  });

  it('log_food does not silently log a low-confidence match: it lists candidates with food_id', async () => {
    const d = await deps(offReturns([JASMINE]));
    await insertGlobalFood({ id: 'off-9300000000901', source: 'off', name: 'Zorbleberry cooked rice', protein: 3.8, kcal: 240 });
    await expect(logFood(d, { items: [{ name: 'zorbleberry rice, cooked', grams: 200 }] })).rejects.toMatchObject({
      status: 400,
      message: expect.stringMatching(/no confident match.*Zorbleberry cooked rice.*off-9300000000901.*240 kcal.*food_id/s),
    });
  });
});
