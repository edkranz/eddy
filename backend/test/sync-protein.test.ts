import { describe, it, expect } from 'vitest';
import { env } from 'cloudflare:test';
import { createTestUser } from './helpers';
import { api, insertGlobalFood } from './protein-helpers';
import { uuidv7 } from '../src/lib/ids';

const NOW = '2026-09-30T08:00:00.000Z';
const sc = { created_at: NOW, updated_at: NOW, deleted_at: null };

describe('sync: M9 protein tables', () => {
  it('round-trips a food_log', async () => {
    const { accessToken } = await createTestUser(env);
    const id = uuidv7();
    const row = { id, at: '2026-09-30T07:45:00.000Z', food_id: 'afcd-f003729', grams: 100, protein_g: 12.6, kcal: 127.4, note: 'Egg, chicken, whole, raw', ...sc };
    const res = await api(accessToken, 'POST', '/v1/sync', { cursor: 0, changes: [{ table: 'food_logs', row }] });
    expect(res.status).toBe(200);
    expect(res.body.rejected).toEqual([]);
    const pulled = res.body.changes.find((c: any) => c.table === 'food_logs' && c.row.id === id);
    expect(pulled.row).toMatchObject({ food_id: 'afcd-f003729', grams: 100, protein_g: 12.6, kcal: 127.4, note: 'Egg, chicken, whole, raw' });
    expect(pulled.row.server_seq).toBeGreaterThan(0);
  });

  it('stores saved_meals.items as JSON and returns a real array', async () => {
    const { accessToken } = await createTestUser(env);
    const id = uuidv7();
    const items = [
      { food_id: 'afcd-f003729', name: 'Egg, chicken, whole, raw', grams: 100, protein_g: 12.6, kcal: 127.4 },
      { food_id: null, name: 'Protein shake', grams: null, protein_g: 30, kcal: null },
    ];
    const res = await api(accessToken, 'POST', '/v1/sync', { cursor: 0, changes: [{ table: 'saved_meals', row: { id, name: 'Breakfast', items, ...sc } }] });
    expect(res.body.rejected).toEqual([]);
    const pulled = res.body.changes.find((c: any) => c.table === 'saved_meals' && c.row.id === id);
    expect(pulled.row.items).toEqual(items);
  });

  it('forces a pushed food to source=custom owned by the caller', async () => {
    const { accessToken, userId } = await createTestUser(env);
    const id = uuidv7();
    const row = { id, source: 'afcd', ref_version: 99, name: 'My shake', brand: null, barcode: '9300000000017', protein_per_100g: 25, kcal_per_100g: 120, servings: [{ label: '1 bottle', grams: 350 }], ...sc };
    const res = await api(accessToken, 'POST', '/v1/sync', { cursor: 0, changes: [{ table: 'foods', row }] });
    expect(res.body.rejected).toEqual([]);
    const stored = await env.DB.prepare('SELECT user_id, source, ref_version, servings FROM foods WHERE id = ?').bind(id).first<any>();
    expect(stored).toEqual({ user_id: userId, source: 'custom', ref_version: null, servings: JSON.stringify([{ label: '1 bottle', grams: 350 }]) });
  });

  it('rejects a push that targets a global cached food id and leaves it unchanged', async () => {
    const { accessToken } = await createTestUser(env);
    await insertGlobalFood({ id: 'off-9300000000024', source: 'off', name: 'Cached bar', protein: 30, barcode: '9300000000024' });
    const row = { id: 'off-9300000000024', name: 'Hijacked', brand: null, barcode: null, protein_per_100g: 1, kcal_per_100g: null, servings: [], ...sc };
    const res = await api(accessToken, 'POST', '/v1/sync', { cursor: 0, changes: [{ table: 'foods', row }] });
    expect(res.body.rejected).toEqual([expect.objectContaining({ table: 'foods', id: 'off-9300000000024' })]);
    const stored = await env.DB.prepare('SELECT name, user_id FROM foods WHERE id = ?').bind('off-9300000000024').first<any>();
    expect(stored).toEqual({ name: 'Cached bar', user_id: null });
  });

  it('rejects a push whose uuid id belongs to a global food row', async () => {
    const { accessToken } = await createTestUser(env);
    const id = uuidv7();
    await insertGlobalFood({ id, source: 'usda', name: 'Global uuid row', protein: 30 });
    const row = { id, name: 'Hijacked', brand: null, barcode: null, protein_per_100g: 1, kcal_per_100g: null, servings: [], ...sc };
    const res = await api(accessToken, 'POST', '/v1/sync', { cursor: 0, changes: [{ table: 'foods', row }] });
    expect(res.body.rejected).toEqual([{ table: 'foods', id, reason: 'forbidden' }]);
    const stored = await env.DB.prepare('SELECT name, user_id FROM foods WHERE id = ?').bind(id).first<any>();
    expect(stored).toEqual({ name: 'Global uuid row', user_id: null });
  });

  it('never pulls global foods or another user’s food logs', async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    await insertGlobalFood({ id: 'afcd-ftest01', source: 'afcd', name: 'Global row', protein: 10, refVersion: 1 });
    const id = uuidv7();
    await api(a.accessToken, 'POST', '/v1/sync', { cursor: 0, changes: [{ table: 'food_logs', row: { id, at: NOW, food_id: null, grams: null, protein_g: 20, kcal: null, note: 'Quick add', ...sc } }] });
    const res = await api(b.accessToken, 'POST', '/v1/sync', { cursor: 0, changes: [] });
    const ids = res.body.changes.map((c: any) => c.row.id);
    expect(ids).not.toContain(id);
    expect(ids).not.toContain('afcd-ftest01');
  });
});
