import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

async function setup() {
  const u = await createTestUser(env);
  return { ...u, client: await connectDirect(u.userId) };
}

type Food = { id: string; source: string; name: string; brand: string | null; barcode: string | null; protein_per_100g: number; kcal_per_100g: number | null; servings: { label: string; grams: number }[] };
type Entry = { id: string; name: string; food_id: string | null; grams: number | null; protein_g: number; kcal: number | null; at: string };
type Meal = { id: string; name: string; items: { food_id: string | null; name: string; grams: number | null; protein_g: number }[]; total_protein_g: number };

describe('custom food tools', () => {
  it('creates, updates and deletes custom foods', async () => {
    const { client, userId } = await setup();
    const { food } = await callJson<{ food: Food }>(client, 'create_custom_food', {
      name: 'Protein pancakes', brand: 'Home', protein_per_100g: 20, kcal_per_100g: 220, servings: [{ label: '1 pancake', grams: 60 }], barcode: '9300601000004',
    });
    expect(food).toMatchObject({ source: 'custom', name: 'Protein pancakes', barcode: '9300601000004', servings: [{ label: '1 pancake', grams: 60 }] });
    const upd = await callJson<{ food: Food }>(client, 'update_custom_food', { food: 'protein pancakes', protein_per_100g: 22, brand: null });
    expect(upd.food).toMatchObject({ id: food.id, protein_per_100g: 22, brand: null, kcal_per_100g: 220 });
    const row = await env.DB.prepare('SELECT source, user_id, server_seq FROM foods WHERE id = ?').bind(food.id).first<{ source: string; user_id: string; server_seq: number }>();
    expect(row).toMatchObject({ source: 'custom', user_id: userId });
    expect(row!.server_seq).toBeGreaterThan(0);
    await callJson(client, 'delete_custom_food', { food: food.id });
    expect(await callError(client, 'update_custom_food', { food: food.id, name: 'x' })).toMatch(/not found/);
  });

  it('suggests close names and refuses reference foods and bad barcodes', async () => {
    const { client } = await setup();
    await callJson(client, 'create_custom_food', { name: 'Protein pancakes', protein_per_100g: 20 });
    expect(await callError(client, 'update_custom_food', { food: 'protien pancake', name: 'x' })).toMatch(/did you mean 'Protein pancakes'/);
    expect(await callError(client, 'create_custom_food', { name: 'Bar', protein_per_100g: 30, barcode: 'abc' })).toMatch(/barcode 'abc' must be 8-14 digits/);
    const now = new Date().toISOString();
    await env.DB.prepare(`INSERT OR IGNORE INTO foods (id, user_id, source, name, protein_per_100g, servings, ref_version, created_at, updated_at, server_seq)
                          VALUES ('afcd-test-egg', NULL, 'afcd', 'Egg, whole, raw', 12.6, '[]', 1, ?, ?, 0)`).bind(now, now).run();
    expect(await callError(client, 'delete_custom_food', { food: 'afcd-test-egg' })).toMatch(/afcd reference food; only custom foods can be changed/);
  });
});

describe('food log tools', () => {
  it('updates (recomputing protein) and deletes log entries', async () => {
    const { client } = await setup();
    const { food } = await callJson<{ food: Food }>(client, 'create_custom_food', { name: 'Skyr', protein_per_100g: 10, kcal_per_100g: 60 });
    const logged = await callJson<{ logged: Entry[] }>(client, 'log_food', { items: [{ name: 'skyr', food_id: food.id, grams: 200 }, { name: 'Shake', protein_g: 30 }] });
    const [skyr, shake] = logged.logged;
    const upd = await callJson<{ entry: Entry; today: { today_g: number } }>(client, 'update_food_log', { id: skyr!.id, grams: 300 });
    expect(upd.entry).toMatchObject({ grams: 300, protein_g: 30, kcal: 180 });
    expect(upd.today.today_g).toBe(60);
    const fixed = await callJson<{ entry: Entry }>(client, 'update_food_log', { id: shake!.id, protein_g: 25, note: 'Whey shake' });
    expect(fixed.entry).toMatchObject({ protein_g: 25, name: 'Whey shake' });
    const del = await callJson<{ today: { today_g: number } }>(client, 'delete_food_log', { id: skyr!.id });
    expect(del.today.today_g).toBe(25);
    expect(await callError(client, 'update_food_log', { id: skyr!.id, grams: 1 })).toMatch(/food log entry .* not found; call get_protein_log/);
  });
});

describe('saved meal tools', () => {
  it('creates, lists, logs (scaled) and deletes saved meals', async () => {
    const { client, userId } = await setup();
    const { food } = await callJson<{ food: Food }>(client, 'create_custom_food', { name: 'Oats', protein_per_100g: 13 });
    const created = await callJson<{ saved_meal: Meal }>(client, 'create_saved_meal', {
      name: 'Usual breakfast', items: [{ name: 'oats', food_id: food.id, grams: 80 }, { name: 'Whey', protein_g: 24 }],
    });
    expect(created.saved_meal).toMatchObject({ name: 'Usual breakfast', total_protein_g: 34.4 });
    expect(created.saved_meal.items[0]).toMatchObject({ food_id: food.id, name: 'Oats', grams: 80, protein_g: 10.4 });
    const list = await callJson<{ saved_meals: Meal[] }>(client, 'list_saved_meals');
    expect(list.saved_meals.map((m) => m.name)).toEqual(['Usual breakfast']);

    const logged = await callJson<{ logged: Entry[]; total_protein_g: number; today: { today_g: number } }>(client, 'log_saved_meal', { meal: 'usual breakfast', servings: 0.5 });
    expect(logged.logged.map((e) => [e.name, e.protein_g, e.grams])).toEqual([['Oats', 5.2, 40], ['Whey', 12, null]]);
    expect(logged.total_protein_g).toBe(17.2);
    expect(logged.today.today_g).toBe(17.2);
    const n = await env.DB.prepare('SELECT COUNT(*) AS n FROM food_logs WHERE user_id = ? AND server_seq > 0').bind(userId).first<{ n: number }>();
    expect(n?.n).toBe(2);

    expect(await callError(client, 'log_saved_meal', { meal: 'usual brekfast' })).toMatch(/did you mean 'Usual breakfast'/);
    await callJson(client, 'delete_saved_meal', { meal: created.saved_meal.id });
    expect((await callJson<{ saved_meals: Meal[] }>(client, 'list_saved_meals')).saved_meals).toEqual([]);
  });

  it("never reads or changes another user's foods, logs or meals", async () => {
    const a = await setup();
    const b = await setup();
    const { food } = await callJson<{ food: Food }>(a.client, 'create_custom_food', { name: 'Secret bar', protein_per_100g: 30 });
    const meal = await callJson<{ saved_meal: Meal }>(a.client, 'create_saved_meal', { name: 'Lunch', items: [{ name: 'Shake', protein_g: 30 }] });
    const entry = (await callJson<{ logged: Entry[] }>(a.client, 'log_food', { items: [{ name: 'Shake', protein_g: 30 }] })).logged[0]!;
    expect(await callError(b.client, 'update_custom_food', { food: food.id, name: 'Mine' })).toMatch(/not found/);
    expect(await callError(b.client, 'delete_custom_food', { food: 'Secret bar' })).toMatch(/not found/);
    expect(await callError(b.client, 'log_saved_meal', { meal: meal.saved_meal.id })).toMatch(/not found/);
    expect(await callError(b.client, 'delete_saved_meal', { meal: 'Lunch' })).toMatch(/not found/);
    expect(await callError(b.client, 'update_food_log', { id: entry.id, protein_g: 1 })).toMatch(/not found/);
    expect(await callError(b.client, 'delete_food_log', { id: entry.id })).toMatch(/not found/);
    expect((await callJson<{ saved_meals: Meal[] }>(b.client, 'list_saved_meals')).saved_meals).toEqual([]);
    const row = await env.DB.prepare('SELECT protein_g, deleted_at FROM food_logs WHERE id = ?').bind(entry.id).first();
    expect(row).toEqual({ protein_g: 30, deleted_at: null });
  });
});
