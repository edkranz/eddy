import { nutrientProblem, servingProblem } from './plausibility';
import { UpstreamError, type Fetcher, type Food, type FoodServing } from './types';

/** OFF asks for an identifying `AppName/Version (contact)` User-Agent. No personal address (contracts §0 item 13). */
export const OFF_USER_AGENT = 'Eddy/1.0 (+https://api.eddy.au)';
export const OFF_PRODUCT_URL = 'https://world.openfoodfacts.org/api/v2/product/';
export const OFF_SEARCH_URL = 'https://search.openfoodfacts.org/search';
export const OFF_FIELDS = 'code,product_name,product_name_en,brands,nutriments,serving_size,serving_quantity,serving_quantity_unit';
const TIMEOUT_MS = 5000;

export interface OffProduct {
  code?: string;
  product_name?: string;
  product_name_en?: string;
  brands?: string | string[];
  nutriments?: Record<string, unknown>;
  serving_size?: string;
  serving_quantity?: number | string;
  serving_quantity_unit?: string;
}

function num(v: unknown): number | null {
  const n = typeof v === 'string' && v.trim() !== '' ? Number(v) : v;
  return typeof n === 'number' && Number.isFinite(n) ? n : null;
}
const round = (n: number, dp: number): number => Math.round(n * 10 ** dp) / 10 ** dp;

export function offProductToFood(p: OffProduct): Food | null {
  const code = (p.code ?? '').trim();
  const name = (p.product_name?.trim() || p.product_name_en?.trim() || '').replace(/\s+/g, ' ');
  const n = p.nutriments ?? {};
  const protein = num(n['proteins_100g']);
  if (!/^\d{8,14}$/.test(code) || !name || protein === null || protein < 0 || protein > 100) return null;

  let kcal = num(n['energy-kcal_100g']);
  if (kcal === null) {
    const kj = num(n['energy-kj_100g']) ?? num(n['energy_100g']);
    kcal = kj === null ? null : kj / 4.184;
  }
  const brandRaw = Array.isArray(p.brands) ? p.brands[0] : p.brands?.split(',')[0];
  const servings: FoodServing[] = [];
  const qty = num(p.serving_quantity);
  const unit = (p.serving_quantity_unit ?? 'g').toLowerCase();
  if (qty !== null && qty > 0 && qty <= 2000 && (unit === 'g' || unit === 'ml')) {
    servings.push({ label: p.serving_size?.trim() || `${round(qty, 1)} ${unit}`, grams: round(qty, 1) });
  }
  return {
    id: `off-${code}`,
    source: 'off',
    name,
    brand: brandRaw?.trim() || null,
    barcode: code,
    protein_per_100g: round(protein, 2),
    kcal_per_100g: kcal === null ? null : round(kcal, 1),
    servings,
  };
}

async function getJson(fetcher: Fetcher, url: string): Promise<{ status: number; body: unknown }> {
  let res: Response;
  try {
    res = await fetcher(url, {
      headers: { 'user-agent': OFF_USER_AGENT, accept: 'application/json' },
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
  } catch (err) {
    throw new UpstreamError('off', `Open Food Facts request failed: ${(err as Error).message}`);
  }
  if (res.status === 404 || !res.ok) {
    await res.body?.cancel();
    if (res.status === 404) return { status: 404, body: null };
    throw new UpstreamError('off', `Open Food Facts returned HTTP ${res.status}`);
  }
  try {
    return { status: res.status, body: await res.json() };
  } catch {
    throw new UpstreamError('off', 'Open Food Facts returned invalid JSON');
  }
}

export async function offLookupBarcode(code: string, fetcher: Fetcher): Promise<Food | null> {
  const { status, body } = await getJson(fetcher, `${OFF_PRODUCT_URL}${encodeURIComponent(code)}?fields=${OFF_FIELDS}`);
  if (status === 404) return null;
  const b = body as { status?: number; product?: OffProduct } | null;
  if (b?.status !== 1 || !b.product) return null;
  return offProductToFood({ ...b.product, code: b.product.code ?? code });
}

/** search-a-licious takes Lucene syntax; strip every metacharacter and lower-case AND/OR/NOT. */
export function toLuceneQuery(q: string): string {
  return q.replace(/[+\-&|!(){}[\]^"~*?:\\/]/g, ' ').replace(/\s+/g, ' ').trim().toLowerCase();
}

export async function offSearch(q: string, fetcher: Fetcher, limit = 20): Promise<Food[]> {
  const clean = toLuceneQuery(q);
  if (!clean) return [];
  const url = `${OFF_SEARCH_URL}?q=${encodeURIComponent(clean)}&page_size=${limit}&langs=en&fields=${OFF_FIELDS}`;
  const { status, body } = await getJson(fetcher, url);
  if (status === 404) return [];
  const hits = (body as { hits?: OffProduct[] } | null)?.hits ?? [];
  return hits.flatMap((p) => {
    const food = offProductToFood(p);
    return food && !offProblem(p, food) ? [food] : [];
  });
}

/**
 * Why a search hit's label data is unusable, or null. Search drops these; a barcode scan still returns the product
 * (the user is holding it and can check the label).
 */
export function offProblem(p: OffProduct, food: Food): string | null {
  const n = p.nutriments ?? {};
  const grams = (p.serving_quantity_unit ?? 'g').toLowerCase() === 'g' ? num(p.serving_quantity) : null;
  return nutrientProblem({
    protein: food.protein_per_100g,
    carbs: num(n['carbohydrates_100g']),
    fat: num(n['fat_100g']),
    kcal: food.kcal_per_100g,
    alcohol: (num(n['alcohol_100g']) ?? 0) > 0,
  })
    ?? servingProblem(num(n['proteins_100g']), num(n['proteins_serving']), grams)
    ?? servingProblem(num(n['energy-kcal_100g']), num(n['energy-kcal_serving']), grams);
}
