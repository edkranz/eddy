import { describe, it, expect } from 'vitest';
import { offLookupBarcode, offProductToFood, offSearch, OFF_USER_AGENT, toLuceneQuery } from '../src/foods/off';
import { usdaFoodToFood, usdaLookupBarcode, usdaSearch } from '../src/foods/usda';
import { UpstreamError, type Fetcher } from '../src/foods/types';

interface Call { url: string; headers: Record<string, string> }
function fakeFetch(respond: (url: string) => Response | Promise<Response>): { fetcher: Fetcher; calls: Call[] } {
  const calls: Call[] = [];
  const fetcher: Fetcher = async (input, init) => {
    const url = input.toString();
    calls.push({ url, headers: Object.fromEntries(new Headers(init?.headers).entries()) });
    return respond(url);
  };
  return { fetcher, calls };
}
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

const nutella = {
  code: '3017620422003', product_name: 'Nutella', brands: 'Nutella, Ferrero',
  nutriments: { 'energy-kcal_100g': 539, 'energy-kj_100g': 2252, proteins_100g: 6.3 },
  serving_size: '15 g', serving_quantity: 15, serving_quantity_unit: 'g',
};
const quest = {
  fdcId: 2551309, description: 'COOKIES & CREAM PROTEIN BARS, COOKIES & CREAM', dataType: 'Branded',
  brandOwner: 'Quest Nutrition, LLC', brandName: 'QUEST', gtinUpc: '888849000029',
  servingSize: 60, servingSizeUnit: 'GRM', householdServingFullText: '1 bar',
  foodNutrients: [
    { nutrientId: 1003, nutrientName: 'Protein', unitName: 'G', value: 35 },
    { nutrientId: 1008, nutrientName: 'Energy', unitName: 'KCAL', value: 317 },
  ],
};

describe('Open Food Facts', () => {
  it('maps a product to a Food', () => {
    expect(offProductToFood(nutella)).toEqual({
      id: 'off-3017620422003', source: 'off', name: 'Nutella', brand: 'Nutella', barcode: '3017620422003',
      protein_per_100g: 6.3, kcal_per_100g: 539, servings: [{ label: '15 g', grams: 15 }],
    });
  });

  it('falls back to kJ, reads brand arrays, ignores non-gram servings and rejects products without protein or name', () => {
    const noKcal = offProductToFood({ ...nutella, brands: ['Pure Nutrition'], nutriments: { 'energy-kj_100g': 1360, proteins_100g: '30.3' }, serving_quantity_unit: 'oz' });
    expect(noKcal).toMatchObject({ brand: 'Pure Nutrition', kcal_per_100g: 325.0, protein_per_100g: 30.3, servings: [] });
    expect(offProductToFood({ ...nutella, nutriments: { 'energy-kcal_100g': 539 } })).toBeNull();
    expect(offProductToFood({ ...nutella, product_name: '  ', product_name_en: undefined })).toBeNull();
  });

  it('looks up a barcode with the Eddy User-Agent and a fields list', async () => {
    const { fetcher, calls } = fakeFetch(() => json({ status: 1, product: nutella }));
    expect((await offLookupBarcode('3017620422003', fetcher))?.id).toBe('off-3017620422003');
    expect(calls[0]!.url).toMatch(/^https:\/\/world\.openfoodfacts\.org\/api\/v2\/product\/3017620422003\?fields=code,product_name/);
    expect(calls[0]!.headers['user-agent']).toBe(OFF_USER_AGENT);
    expect(OFF_USER_AGENT).toBe('Eddy/1.0 (+https://api.eddy.au)');
  });

  it('treats 404 and status 0 as a miss', async () => {
    expect(await offLookupBarcode('9300633603628', fakeFetch(() => json({ status: 0, status_verbose: 'product not found' }, 404)).fetcher)).toBeNull();
    expect(await offLookupBarcode('9300633603628', fakeFetch(() => json({ status: 0 })).fetcher)).toBeNull();
  });

  it('raises UpstreamError on 429, 5xx, bad JSON and network failure (Review Focus #4)', async () => {
    await expect(offLookupBarcode('9300633603628', fakeFetch(() => json({}, 429)).fetcher)).rejects.toBeInstanceOf(UpstreamError);
    await expect(offLookupBarcode('9300633603628', fakeFetch(() => json({}, 503)).fetcher)).rejects.toBeInstanceOf(UpstreamError);
    await expect(offLookupBarcode('9300633603628', fakeFetch(() => new Response('<html>', { status: 200 })).fetcher)).rejects.toBeInstanceOf(UpstreamError);
    await expect(offLookupBarcode('9300633603628', fakeFetch(() => { throw new TypeError('network'); }).fetcher)).rejects.toThrow(/Open Food Facts request failed/);
  });

  it('strips Lucene syntax and lower-cases boolean operators (Review Focus #5)', () => {
    expect(toLuceneQuery('bar:(x) "whey" AND -soy*')).toBe('bar x whey and soy');
    expect(toLuceneQuery('"":()')).toBe('');
  });

  it('searches search-a-licious and maps hits', async () => {
    const { fetcher, calls } = fakeFetch(() => json({ hits: [{ ...nutella, brands: ['Nutella'] }, { code: '1', product_name: 'no protein', nutriments: {} }] }));
    const foods = await offSearch('nutella "go"', fetcher);
    expect(foods.map((f) => f.id)).toEqual(['off-3017620422003']);
    const url = new URL(calls[0]!.url);
    expect(url.origin + url.pathname).toBe('https://search.openfoodfacts.org/search');
    expect(url.searchParams.get('q')).toBe('nutella go');
    expect(url.searchParams.get('page_size')).toBe('20');
    expect(calls[0]!.headers['user-agent']).toBe(OFF_USER_AGENT);
  });

  it('does not call upstream for an empty cleaned query', async () => {
    const { fetcher, calls } = fakeFetch(() => json({ hits: [] }));
    expect(await offSearch('":', fetcher)).toEqual([]);
    expect(calls).toHaveLength(0);
  });
});

describe('USDA FoodData Central', () => {
  it('maps a branded food, title-casing ALL-CAPS text', () => {
    expect(usdaFoodToFood(quest)).toEqual({
      id: 'usda-2551309', source: 'usda', name: 'Cookies & Cream Protein Bars, Cookies & Cream', brand: 'Quest',
      barcode: '888849000029', protein_per_100g: 35, kcal_per_100g: 317, servings: [{ label: '1 bar', grams: 60 }],
    });
  });

  it('falls back to Atwater energy and rejects foods without protein', () => {
    const foundation = { fdcId: 330137, description: 'Yogurt, Greek, plain, nonfat', dataType: 'Foundation',
      foodNutrients: [{ nutrientId: 1003, unitName: 'G', value: 10.3 }, { nutrientId: 2047, unitName: 'KCAL', value: 61 }] };
    expect(usdaFoodToFood(foundation)).toMatchObject({ name: 'Yogurt, Greek, plain, nonfat', kcal_per_100g: 61, servings: [], barcode: null });
    expect(usdaFoodToFood({ fdcId: 1, description: 'Water', foodNutrients: [] })).toBeNull();
  });

  it('looks up a barcode by plain UPC query and matches gtinUpc ignoring leading zeros', async () => {
    const { fetcher, calls } = fakeFetch(() => json({ foods: [{ ...quest, fdcId: 1, gtinUpc: '999999999999' }, quest] }));
    expect((await usdaLookupBarcode('0888849000029', 'KEY', fetcher))?.id).toBe('usda-2551309');
    const url = new URL(calls[0]!.url);
    expect(url.searchParams.get('query')).toBe('888849000029');
    expect(url.searchParams.get('dataType')).toBe('Branded');
    expect(url.searchParams.get('api_key')).toBe('KEY');
  });

  it('returns null when no result carries the scanned GTIN', async () => {
    expect(await usdaLookupBarcode('9300633603628', 'KEY', fakeFetch(() => json({ foods: [quest] })).fetcher)).toBeNull();
  });

  it('searches Foundation and SR Legacy for text queries', async () => {
    const { fetcher, calls } = fakeFetch(() => json({ foods: [quest] }));
    expect(await usdaSearch('greek yogurt', 'KEY', fetcher)).toHaveLength(1);
    expect(new URL(calls[0]!.url).searchParams.get('dataType')).toBe('Foundation,SR Legacy');
  });

  it('strips query syntax before searching, and skips upstream when nothing is left (Review Focus #5)', async () => {
    const { fetcher, calls } = fakeFetch(() => json({ foods: [] }));
    await usdaSearch('bar:(x) "whey" -soy*', 'KEY', fetcher);
    expect(new URL(calls[0]!.url).searchParams.get('query')).toBe('bar x whey soy');
    expect(await usdaSearch('":()', 'KEY', fetcher)).toEqual([]);
    expect(calls).toHaveLength(1);
  });

  it('raises UpstreamError on 403/429', async () => {
    await expect(usdaSearch('x y', 'BAD', fakeFetch(() => json({ error: 'API_KEY_INVALID' }, 403)).fetcher)).rejects.toMatchObject({ upstream: 'usda' });
  });
});

describe('nutrient plausibility (search results)', () => {
  const product = (nutriments: Record<string, unknown>, extra: Record<string, unknown> = {}) =>
    ({ code: '9300000000505', product_name: 'Plausi bar', nutriments, ...extra });

  it('reads per-100 g values, not per-serving ones (OFF jasmine rice: 225 kcal per 100 g, 360 per 160 g cup)', () => {
    const jasmine = product({ proteins_100g: 3.75, proteins_serving: 6, 'energy-kcal_100g': 225, 'energy-kcal_serving': 360 },
      { serving_size: '1 cup (160 g)', serving_quantity: 160 });
    expect(offProductToFood(jasmine)).toMatchObject({ protein_per_100g: 3.75, kcal_per_100g: 225, servings: [{ label: '1 cup (160 g)', grams: 160 }] });
  });

  it('drops impossible or inconsistent products from search but still returns them for a barcode scan', async () => {
    const bad = [
      product({ proteins_100g: 30, 'energy-kcal_100g': 1200 }), // > 900 kcal per 100 g
      product({ proteins_100g: 40, carbohydrates_100g: 60, fat_100g: 20, 'energy-kcal_100g': 580 }), // 120 g of macros in 100 g
      product({ proteins_100g: 25, carbohydrates_100g: 5, fat_100g: 2, 'energy-kcal_100g': 400 }), // Atwater says ~138 kcal
      product({ proteins_100g: 12, proteins_serving: 12, 'energy-kcal_100g': 300 }, { serving_quantity: 40 }), // per-serving value in the 100 g field
    ];
    const good = product({ proteins_100g: 3.75, carbohydrates_100g: 48.12, fat_100g: 0.62, 'energy-kcal_100g': 225, proteins_serving: 6 },
      { code: '0085239301821', serving_quantity: 160 });
    const foods = await offSearch('plausi', fakeFetch(() => json({ hits: [...bad.map((b, i) => ({ ...b, code: `930000000051${i}` })), good] })).fetcher);
    expect(foods.map((f) => f.id)).toEqual(['off-0085239301821']);
    expect(await offLookupBarcode('9300000000505', fakeFetch(() => json({ status: 1, product: bad[0] })).fetcher)).not.toBeNull();
  });

  it('applies the same checks to USDA search results', async () => {
    const nutrient = (nutrientId: number, unitName: string, value: number) => ({ nutrientId, unitName, value });
    const usda = (fdcId: number, kcal: number) => ({ fdcId, description: 'Rice, white, cooked',
      foodNutrients: [nutrient(1003, 'G', 2.7), nutrient(1005, 'G', 28), nutrient(1004, 'G', 0.3), nutrient(1008, 'KCAL', kcal)] });
    const foods = await usdaSearch('rice', 'KEY', fakeFetch(() => json({ foods: [usda(1, 130), usda(2, 900)] })).fetcher);
    expect(foods.map((f) => f.id)).toEqual(['usda-1']);
  });
});
