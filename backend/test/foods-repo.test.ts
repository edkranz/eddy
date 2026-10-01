import { describe, it, expect } from 'vitest';
import { env } from 'cloudflare:test';
import { createTestUser } from './helpers';
import { api, insertCustomFood, insertGlobalFood } from './protein-helpers';
import {
  cacheFoods, escapeLike, findFoodByBarcode, getFoodById, referenceFoodsSince, searchLocalFoods,
} from '../src/foods/repo';
import type { Food } from '../src/foods/types';

describe('foods repo', () => {
  it('escapes LIKE metacharacters', () => {
    expect(escapeLike('50%_\\')).toBe('50\\%\\_\\\\');
  });

  it('searches global rows plus only the caller’s live custom rows', async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    await insertGlobalFood({ id: 'off-zorb-1', source: 'off', name: 'Zorbium whey isolate', protein: 80 });
    await insertCustomFood(a.userId, { id: 'c-zorb-a', name: 'Zorbium bar (mine)', protein: 30 });
    await insertCustomFood(a.userId, { id: 'c-zorb-del', name: 'Zorbium deleted', protein: 30, deleted: true });
    await insertCustomFood(b.userId, { id: 'c-zorb-b', name: 'Zorbium secret', protein: 30 });
    const ids = (await searchLocalFoods(env.DB, a.userId, 'zorbium')).map((f) => f.id).sort();
    expect(ids).toEqual(['c-zorb-a', 'off-zorb-1']);
  });

  it('returns [] for metacharacter-only queries instead of matching everything (Review Focus #5)', async () => {
    const a = await createTestUser(env);
    expect(await searchLocalFoods(env.DB, a.userId, '%')).toEqual([]);
    expect(await searchLocalFoods(env.DB, a.userId, '_ _')).toEqual([]);
  });

  it('parses servings JSON into objects', async () => {
    const a = await createTestUser(env);
    await insertGlobalFood({ id: 'off-9300000000031', source: 'off', name: 'Quornix bar', protein: 33.3, barcode: '9300000000031', servings: [{ label: '1 bar', grams: 60 }] });
    expect(await getFoodById(env.DB, a.userId, 'off-9300000000031')).toEqual({
      id: 'off-9300000000031', source: 'off', name: 'Quornix bar', brand: null, barcode: '9300000000031',
      protein_per_100g: 33.3, kcal_per_100g: null, servings: [{ label: '1 bar', grams: 60 }],
    });
  });

  it('does not return another user’s custom food by id', async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    await insertCustomFood(b.userId, { id: 'c-private', name: 'Private', protein: 10 });
    expect(await getFoodById(env.DB, a.userId, 'c-private')).toBeNull();
  });

  it('finds a cached barcode across UPC-A / EAN-13 forms (Review Focus #3)', async () => {
    const a = await createTestUser(env);
    await insertGlobalFood({ id: 'off-0093000000013', source: 'off', name: 'Upc bar', protein: 20, barcode: '0093000000013' });
    expect((await findFoodByBarcode(env.DB, a.userId, '093000000013'))?.id).toBe('off-0093000000013');
    await insertGlobalFood({ id: 'usda-555', source: 'usda', name: 'Upc12 bar', protein: 20, barcode: '094000000012' });
    expect((await findFoodByBarcode(env.DB, a.userId, '0094000000012'))?.id).toBe('usda-555');
  });

  it('prefers the caller’s custom food over a global row with the same barcode', async () => {
    const a = await createTestUser(env);
    await insertGlobalFood({ id: 'off-9300000000048', source: 'off', name: 'Global', protein: 20, barcode: '9300000000048' });
    await insertCustomFood(a.userId, { id: 'c-mine-48', name: 'Mine', protein: 25, barcode: '9300000000048' });
    expect((await findFoodByBarcode(env.DB, a.userId, '9300000000048'))?.id).toBe('c-mine-48');
  });

  it('upserts cached off/usda rows and ignores other sources', async () => {
    const a = await createTestUser(env);
    const food: Food = { id: 'off-9300000000055', source: 'off', name: 'v1', brand: 'B', barcode: '9300000000055', protein_per_100g: 10, kcal_per_100g: 100, servings: [] };
    await cacheFoods(env.DB, [food]);
    await cacheFoods(env.DB, [{ ...food, name: 'v2' }, { ...food, id: 'c-forged', source: 'custom' }]);
    expect((await getFoodById(env.DB, a.userId, food.id))?.name).toBe('v2');
    expect(await env.DB.prepare("SELECT id FROM foods WHERE id = 'c-forged'").first()).toBeNull();
    await cacheFoods(env.DB, []);
  });

  it('lists only AFCD reference rows newer than since', async () => {
    await insertGlobalFood({ id: 'afcd-fref001', source: 'afcd', name: 'Ref old', protein: 1, refVersion: 1 });
    await insertGlobalFood({ id: 'afcd-fref002', source: 'afcd', name: 'Ref new', protein: 1, refVersion: 1_000_000 });
    await insertGlobalFood({ id: 'off-ref-cache', source: 'off', name: 'Cache', protein: 1 });
    const ids = (await referenceFoodsSince(env.DB, 999_999)).map((f) => f.id);
    expect(ids).toEqual(['afcd-fref002']);
    expect((await referenceFoodsSince(env.DB, 0)).find((f) => f.id === 'afcd-fref001')?.ref_version).toBe(1);
  });

  it('includes foods in GET /v1/reference', async () => {
    const a = await createTestUser(env);
    await insertGlobalFood({ id: 'afcd-fref003', source: 'afcd', name: 'Ref via route', protein: 5, refVersion: 1 });
    const res = await api(a.accessToken, 'GET', '/v1/reference?since=0');
    expect(res.status).toBe(200);
    expect(res.body.foods).toEqual(expect.arrayContaining([expect.objectContaining({ id: 'afcd-fref003', ref_version: 1 })]));
    expect(res.body.foods.some((x: any) => x.id === 'off-ref-cache')).toBe(false);
  });
});
