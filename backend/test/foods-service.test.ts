import { describe, it, expect } from 'vitest';
import { env } from 'cloudflare:test';
import { createTestUser } from './helpers';
import { insertGlobalFood } from './protein-helpers';
import { lookupBarcode, searchFoods, type FoodsDeps } from '../src/foods/service';
import { getFoodById } from '../src/foods/repo';
import { ApiError } from '../src/lib/errors';
import type { Fetcher } from '../src/foods/types';

type Route = (url: URL) => Response | Promise<Response>;
function upstream(routes: { off?: Route; offSearch?: Route; usda?: Route }): { fetcher: Fetcher; hits: string[] } {
  const hits: string[] = [];
  const fetcher: Fetcher = async (input) => {
    const url = new URL(input.toString());
    if (url.host === 'world.openfoodfacts.org') { hits.push('off'); return (routes.off ?? (() => json({ status: 0 }, 404)))(url); }
    if (url.host === 'search.openfoodfacts.org') { hits.push('offSearch'); return (routes.offSearch ?? (() => json({ hits: [] })))(url); }
    if (url.host === 'api.nal.usda.gov') { hits.push('usda'); return (routes.usda ?? (() => json({ foods: [] })))(url); }
    throw new Error(`unexpected ${url}`);
  };
  return { fetcher, hits };
}
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { 'content-type': 'application/json' } });
const offHit = (code: string, name: string) => ({ code, product_name: name, brands: ['Brandy'], nutriments: { proteins_100g: 20, 'energy-kcal_100g': 400 } });
const usdaHit = (fdcId: number, gtinUpc: string, name: string) => ({ fdcId, description: name, gtinUpc, foodNutrients: [{ nutrientId: 1003, unitName: 'G', value: 30 }] });

async function deps(fetcher: Fetcher): Promise<FoodsDeps> {
  const { userId } = await createTestUser(env);
  return { db: env.DB, userId, fetcher, usdaApiKey: 'TEST' };
}

describe('searchFoods', () => {
  it('rejects queries without a 2-character token (Review Focus #5)', async () => {
    const d = await deps(upstream({}).fetcher);
    await expect(searchFoods(d, 'a')).rejects.toMatchObject({ status: 400, code: 'bad_request' });
    await expect(searchFoods(d, '%_')).rejects.toBeInstanceOf(ApiError);
  });

  it('answers from D1 alone when local has enough results', async () => {
    for (let i = 0; i < 8; i++) await insertGlobalFood({ id: `off-quasar-${i}`, source: 'off', name: `Quasarflake ${i}`, protein: 10 });
    const u = upstream({});
    const d = await deps(u.fetcher);
    expect(await searchFoods(d, 'quasarflake')).toHaveLength(8);
    expect(u.hits).toEqual([]);
  });

  it('falls through to OFF then USDA, merges local first, dedupes and caches', async () => {
    await insertGlobalFood({ id: 'afcd-fplix01', source: 'afcd', name: 'Plixberry, raw', protein: 1, refVersion: 1 });
    const u = upstream({
      offSearch: () => json({ hits: [offHit('9300000000062', 'Plixberry bar'), offHit('9300000000062', 'Plixberry bar dup')] }),
      usda: () => json({ foods: [usdaHit(7001, '9300000000062', 'PLIXBERRY BAR'), usdaHit(7002, '', 'PLIXBERRY JAM')] }),
    });
    const d = await deps(u.fetcher);
    const ids = (await searchFoods(d, 'plixberry')).map((f) => f.id);
    expect(ids).toEqual(['afcd-fplix01', 'off-9300000000062', 'usda-7002']);
    expect(u.hits).toEqual(['offSearch', 'usda']);
    expect((await getFoodById(env.DB, d.userId, 'off-9300000000062'))?.name).toBe('Plixberry bar');
    expect(await getFoodById(env.DB, d.userId, 'usda-7002')).not.toBeNull();
  });

  it('returns local results when OFF is rate-limited (Review Focus #4)', async () => {
    await insertGlobalFood({ id: 'afcd-fvorp01', source: 'afcd', name: 'Vorpalnut, raw', protein: 5, refVersion: 1 });
    const d = await deps(upstream({ offSearch: () => json({}, 429), usda: () => json({}, 500) }).fetcher);
    expect((await searchFoods(d, 'vorpalnut')).map((f) => f.id)).toEqual(['afcd-fvorp01']);
  });

  it('502s only when nothing was found and an upstream failed', async () => {
    const d = await deps(upstream({ offSearch: () => json({}, 429), usda: () => json({}, 500) }).fetcher);
    await expect(searchFoods(d, 'nothingmatchesthis')).rejects.toMatchObject({ status: 502, code: 'upstream_error' });
  });

  it('returns [] when OFF answered with nothing and only USDA failed (e.g. DEMO_KEY rate limit)', async () => {
    const d = await deps(upstream({ usda: () => json({ error: { code: 'OVER_RATE_LIMIT' } }, 429) }).fetcher);
    expect(await searchFoods(d, 'nothingmatchesusdadown')).toEqual([]);
  });

  it('returns [] when every source answered with nothing', async () => {
    const d = await deps(upstream({}).fetcher);
    expect(await searchFoods(d, 'nothingmatcheseither')).toEqual([]);
  });
});

describe('lookupBarcode', () => {
  it('rejects malformed codes', async () => {
    const d = await deps(upstream({}).fetcher);
    await expect(lookupBarcode(d, 'abc')).rejects.toMatchObject({ status: 400, code: 'bad_request' });
  });

  it('serves the other UPC/EAN form from the cache with no upstream call (Review Focus #3)', async () => {
    await insertGlobalFood({ id: 'off-0093000000020', source: 'off', name: 'Cached upc', protein: 20, barcode: '0093000000020' });
    const u = upstream({});
    const d = await deps(u.fetcher);
    expect((await lookupBarcode(d, '093000000020'))?.id).toBe('off-0093000000020');
    expect(u.hits).toEqual([]);
  });

  it('falls back from an OFF miss to USDA, caches, then serves from cache', async () => {
    const u = upstream({ usda: () => json({ foods: [usdaHit(8001, '093000000037', 'USDA ONLY BAR')] }) });
    const d = await deps(u.fetcher);
    expect((await lookupBarcode(d, '0093000000037'))?.id).toBe('usda-8001');
    expect(u.hits).toEqual(['off', 'usda']);
    expect((await lookupBarcode(d, '093000000037'))?.id).toBe('usda-8001');
    expect(u.hits).toEqual(['off', 'usda']);
  });

  it('returns null on a clean miss', async () => {
    const d = await deps(upstream({}).fetcher);
    expect(await lookupBarcode(d, '9300000000079')).toBeNull();
  });

  it('502s when OFF failed and USDA has no match (Review Focus #4)', async () => {
    const d = await deps(upstream({ off: () => json({}, 503) }).fetcher);
    await expect(lookupBarcode(d, '9300000000086')).rejects.toMatchObject({ status: 502, code: 'upstream_error', details: { upstreams: ['off'] } });
  });

  it('still answers from USDA when OFF failed', async () => {
    const d = await deps(upstream({ off: () => json({}, 503), usda: () => json({ foods: [usdaHit(8002, '9300000000093', 'RESCUE BAR')] }) }).fetcher);
    expect((await lookupBarcode(d, '9300000000093'))?.id).toBe('usda-8002');
  });
});
