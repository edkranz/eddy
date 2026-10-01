import { ApiError } from '../lib/errors';
import { nowIso } from '../lib/time';
import { barcodeKey, normalizeBarcode } from './barcode';
import { offLookupBarcode, offSearch } from './off';
import { tokenize } from './rank';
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

export async function searchFoods(deps: FoodsDeps, rawQ: string, limit = 25): Promise<Food[]> {
  const q = rawQ.trim();
  if (tokenize(q).length === 0) throw new ApiError(400, 'bad_request', 'q must contain a word of at least 2 letters or digits');

  const local = await searchLocalFoods(deps.db, deps.userId, q, limit);
  if (local.length >= LOCAL_ENOUGH) return local;

  const errors: UpstreamError[] = [];
  let attempted = 1;
  const off = await attempt(errors, () => offSearch(q, deps.fetcher), []);
  let usda: Food[] = [];
  if (local.length + off.length < LOCAL_ENOUGH) {
    attempted++;
    usda = await attempt(errors, () => usdaSearch(q, deps.usdaApiKey, deps.fetcher), []);
  }
  const online = mergeFoods([off, usda], limit);
  if (online.length > 0) await cacheFoods(deps.db, online, (deps.now ?? nowIso)());

  const merged = mergeFoods([local, online], limit);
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
