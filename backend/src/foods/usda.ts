import { barcodeKey } from './barcode';
import { nutrientProblem } from './plausibility';
import { UpstreamError, type Fetcher, type Food, type FoodServing } from './types';

export const USDA_SEARCH_URL = 'https://api.nal.usda.gov/fdc/v1/foods/search';
export const USDA_PROTEIN = 1003;
export const USDA_ENERGY_KCAL = 1008;
const USDA_CARBS = 1005;
const USDA_FAT = 1004;
const USDA_ALCOHOL = 1018;
const USDA_ENERGY_ATWATER = [2047, 2048];
const TIMEOUT_MS = 5000;

interface UsdaNutrient {
  nutrientId?: number;
  unitName?: string;
  value?: number;
}

export interface UsdaFood {
  fdcId: number;
  description?: string;
  dataType?: string;
  brandOwner?: string;
  brandName?: string;
  gtinUpc?: string;
  servingSize?: number;
  servingSizeUnit?: string;
  householdServingFullText?: string;
  foodNutrients?: UsdaNutrient[];
}

const round = (n: number, dp: number): number => Math.round(n * 10 ** dp) / 10 ** dp;

/** "COOKIES & CREAM BARS" → "Cookies & Cream Bars"; mixed-case text is left alone. */
function tidyCaps(s: string): string {
  const t = s.trim();
  if (!/[A-Z]/.test(t) || t !== t.toUpperCase()) return t;
  return t.toLowerCase().replace(/(^|[\s,&(\-/])([a-z])/g, (_m, p: string, c: string) => p + c.toUpperCase());
}

function nutrientValue(f: UsdaFood, id: number, unit: string): number | null {
  const n = (f.foodNutrients ?? []).find((x) => x.nutrientId === id && x.unitName?.toUpperCase() === unit);
  return typeof n?.value === 'number' && Number.isFinite(n.value) ? n.value : null;
}

export function usdaFoodToFood(f: UsdaFood): Food | null {
  const protein = nutrientValue(f, USDA_PROTEIN, 'G');
  const name = tidyCaps(f.description ?? '');
  if (!f.fdcId || !name || protein === null || protein < 0 || protein > 100) return null;
  const kcal = nutrientValue(f, USDA_ENERGY_KCAL, 'KCAL')
    ?? USDA_ENERGY_ATWATER.map((id) => nutrientValue(f, id, 'KCAL')).find((v) => v !== null) ?? null;
  const unit = f.servingSizeUnit?.toLowerCase();
  const servings: FoodServing[] = [];
  if (f.servingSize && f.servingSize > 0 && f.servingSize <= 2000 && (unit === 'g' || unit === 'grm' || unit === 'ml' || unit === 'mlt')) {
    servings.push({ label: f.householdServingFullText?.trim() || `${round(f.servingSize, 1)} g`, grams: round(f.servingSize, 1) });
  }
  return {
    id: `usda-${f.fdcId}`,
    source: 'usda',
    name,
    brand: tidyCaps(f.brandName || f.brandOwner || '') || null,
    barcode: f.gtinUpc && /^\d{8,14}$/.test(f.gtinUpc) ? f.gtinUpc : null,
    protein_per_100g: round(protein, 2),
    kcal_per_100g: kcal === null ? null : round(kcal, 1),
    servings,
  };
}

async function searchRaw(params: Record<string, string>, apiKey: string, fetcher: Fetcher): Promise<UsdaFood[]> {
  const url = new URL(USDA_SEARCH_URL);
  url.searchParams.set('api_key', apiKey);
  for (const [k, v] of Object.entries(params)) url.searchParams.set(k, v);
  let res: Response;
  try {
    res = await fetcher(url.toString(), { headers: { accept: 'application/json' }, signal: AbortSignal.timeout(TIMEOUT_MS) });
  } catch (err) {
    throw new UpstreamError('usda', `USDA FoodData Central request failed: ${(err as Error).message}`);
  }
  if (!res.ok) {
    await res.body?.cancel();
    throw new UpstreamError('usda', `USDA FoodData Central returned HTTP ${res.status}`);
  }
  try {
    return ((await res.json()) as { foods?: UsdaFood[] }).foods ?? [];
  } catch {
    throw new UpstreamError('usda', 'USDA FoodData Central returned invalid JSON');
  }
}

/** FDC full-text matches gtinUpc as a token; UPC-A (12 digits) is the stored form for most US products. */
function usdaBarcodeQuery(code: string): string {
  if (code.length === 13 && code.startsWith('0')) return code.slice(1);
  if (code.length === 14 && code.startsWith('00')) return code.slice(2);
  return code;
}

export async function usdaLookupBarcode(code: string, apiKey: string, fetcher: Fetcher): Promise<Food | null> {
  const foods = await searchRaw({ query: usdaBarcodeQuery(code), dataType: 'Branded', pageSize: '10' }, apiKey, fetcher);
  const key = barcodeKey(code);
  const hit = foods.find((f) => f.gtinUpc && barcodeKey(f.gtinUpc) === key);
  return hit ? usdaFoodToFood(hit) : null;
}

/** FDC's query syntax treats quotes, colons, +/- and wildcards specially; keep only letters, digits and spaces. */
function usdaTextQuery(q: string): string {
  return q.replace(/[^\p{L}\p{N}\s]/gu, ' ').replace(/\s+/g, ' ').trim();
}

export async function usdaSearch(q: string, apiKey: string, fetcher: Fetcher, limit = 15): Promise<Food[]> {
  const query = usdaTextQuery(q);
  if (!query) return [];
  const foods = await searchRaw({ query, dataType: 'Foundation,SR Legacy', pageSize: String(limit) }, apiKey, fetcher);
  return foods.flatMap((f) => {
    const food = usdaFoodToFood(f);
    const problem = food && nutrientProblem({
      protein: food.protein_per_100g,
      carbs: nutrientValue(f, USDA_CARBS, 'G'),
      fat: nutrientValue(f, USDA_FAT, 'G'),
      kcal: food.kcal_per_100g,
      alcohol: (nutrientValue(f, USDA_ALCOHOL, 'G') ?? 0) > 0,
    });
    return food && !problem ? [food] : [];
  });
}
