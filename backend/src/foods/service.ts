import { ApiError } from '../lib/errors';
import { nowIso } from '../lib/time';
import { barcodeKey, normalizeBarcode } from './barcode';
import { offLookupBarcode, offSearch } from './off';
import { rankFoods, tokenize, type RankedFood } from './rank';
import { cacheFoods, findFoodByBarcode, searchLocalFoods } from './repo';
import { UpstreamError, type Fetcher, type Food } from './types';
import { usdaLookupBarcode, usdaSearch } from './usda';

export interface FoodsDeps {
  db: D1Database;
  userId: string;
  fetcher: Fetcher;
  usdaApiKey: string;
  now?: () => string;
}

export const LOCAL_ENOUGH = 8;

export function mergeFoods(lists: readonly (readonly Food[])[], limit: number): Food[] {
  const ids = new Set<string>();
  const barcodes = new Set<string>();
  const out: Food[] = [];
  for (const food of lists.flat()) {
    if (ids.has(food.id)) continue;
    if (food.barcode && barcodes.has(barcodeKey(food.barcode))) continue;
    ids.add(food.id);
    if (food.barcode) barcodes.add(barcodeKey(food.barcode));
    out.push(food);
    if (out.length >= limit) break;
  }
  return out;
}

async function attempt<T>(errors: UpstreamError[], fn: () => Promise<T>, fallback: T): Promise<T> {
  try {
    return await fn();
  } catch (err) {
    if (err instanceof UpstreamError) {
      errors.push(err);
      return fallback;
    }
    throw err;
  }
}

function upstreamFailure(errors: UpstreamError[]): ApiError {
  return new ApiError(502, 'upstream_error', `Food lookup failed: ${errors.map((e) => e.message).join('; ')}`, {
    upstreams: errors.map((e) => e.upstream),
  });
}

/**
 * Local foods (AFCD, custom, cached) first; Open Food Facts then USDA only when local has too few confident matches.
 * Everything is ranked together: an upstream product must share the query's words to be offered at all, and comes
 * back `confidence: 'low'` with a warning when it is a dish or its numbers do not fit the food asked for.
 */
export async function searchFoods(deps: FoodsDeps, rawQ: string, limit = 25): Promise<RankedFood[]> {
  const q = rawQ.trim();
  if (tokenize(q).length === 0) throw new ApiError(400, 'bad_request', 'q must contain a word of at least 2 letters or digits');

  const local = await searchLocalFoods(deps.db, deps.userId, q, limit);
  const confident = local.filter((f) => f.confidence === 'high').length;
  if (confident >= LOCAL_ENOUGH) return local;

  const errors: UpstreamError[] = [];
  let attempted = 1;
  const off = await attempt(errors, () => offSearch(q, deps.fetcher), []);
  let usda: Food[] = [];
  if (confident + off.length < LOCAL_ENOUGH) {
    attempted++;
    usda = await attempt(errors, () => usdaSearch(q, deps.usdaApiKey, deps.fetcher), []);
  }
  // Only products that match the query by name are cached (and so found by later local searches).
  const online = rankFoods(q, mergeFoods([off, usda], 100), limit);
  if (online.length > 0) await cacheFoods(deps.db, online, (deps.now ?? nowIso)());

  const merged = rankFoods(q, mergeFoods([local, online], 2 * limit), limit);
  // Nothing found: a 502 only when no upstream answered at all. When one answered "no hits" and another failed
  // (USDA on DEMO_KEY is often rate-limited), the empty result is the best answer we have.
  if (merged.length === 0 && errors.length === attempted) throw upstreamFailure(errors);
  return merged;
}

export async function lookupBarcode(deps: FoodsDeps, raw: string): Promise<Food | null> {
  const code = normalizeBarcode(raw);
  if (!code) throw new ApiError(400, 'bad_request', 'barcode must be 8–14 digits');

  const cached = await findFoodByBarcode(deps.db, deps.userId, code);
  if (cached) return cached;

  const errors: UpstreamError[] = [];
  const food = (await attempt(errors, () => offLookupBarcode(code, deps.fetcher), null))
    ?? (await attempt(errors, () => usdaLookupBarcode(code, deps.usdaApiKey, deps.fetcher), null));
  if (food) {
    await cacheFoods(deps.db, [food], (deps.now ?? nowIso)());
    return food;
  }
  if (errors.length > 0) throw upstreamFailure(errors);
  return null;
}
