import { z } from 'zod';
import { reserveSeqStatement, SEQ_FROM_COUNTER } from '../db/seq';
import { loadFoodLogs, loadProteinContext } from '../engine/load';
import { proteinSummary, shiftLocalDate } from '../engine/protein';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { localDate, nowIso } from '../lib/time';
import type { ProteinState } from '../shared/training-state';
import type { Confidence, RankedFood } from './rank';
import { getFoodById } from './repo';
import { searchFoods, type FoodsDeps } from './service';
import type { Food, FoodSource } from './types';

export const LogFoodItem = z.object({
  name: z.string().trim().min(1).max(200)
    .describe('What was eaten, specific enough to search, e.g. "chicken breast, grilled" or "Chobani Fit yoghurt"'),
  grams: z.number().positive().max(5000).optional()
    .describe('Edible grams. Convert household measures yourself (1 large egg ≈ 50 g, 1 scoop whey ≈ 30 g)'),
  protein_g: z.number().min(0).max(500).optional()
    .describe('Protein in grams when the user states it. With no food_id this is a quick add'),
  kcal: z.number().min(0).max(20000).optional(),
  food_id: z.string().min(1).optional().describe('A food id from a previous log_food result, to skip searching'),
});
export type LogFoodItem = z.infer<typeof LogFoodItem>;

export const LogFoodInput = z.object({
  items: z.array(LogFoodItem).min(1).max(30),
  at: z.string().datetime({ offset: true }).optional().describe('When it was eaten (ISO-8601). Defaults to now'),
  dry_run: z.boolean().optional().describe('Resolve foods and return the result without saving'),
});
export type LogFoodInput = z.infer<typeof LogFoodInput>;

export const GetProteinLogInput = z.object({
  from: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional().describe('First local date (YYYY-MM-DD). Default: 6 days before `to`'),
  to: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional().describe('Last local date (YYYY-MM-DD). Default: today'),
});
export type GetProteinLogInput = z.infer<typeof GetProteinLogInput>;

export interface LoggedItem {
  id: string | null;
  name: string;
  food_id: string | null;
  food_name: string | null;
  /** afcd = Australian Food Composition Database, off = Open Food Facts, usda, custom; null for a quick add. */
  food_source: FoodSource | null;
  grams: number | null;
  protein_g: number;
  kcal: number | null;
  method: 'quick_add' | 'food_id' | 'search';
  /** How well a searched name matched; only 'high' is logged. null for quick add and food_id. */
  confidence: Confidence | null;
}
export interface LogFoodResult {
  dry_run: boolean;
  at: string;
  logged: LoggedItem[];
  total_protein_g: number;
  today: ProteinState;
}
export interface ProteinLogEntry { id: string; at: string; name: string; food_id: string | null; grams: number | null; protein_g: number }
export interface ProteinLogResult {
  from: string;
  to: string;
  timezone: string;
  target_g: number | null;
  avg_g: number;
  days: { date: string; total_g: number; entries: ProteinLogEntry[] }[];
}

const r1 = (n: number): number => Math.round(n * 10) / 10;
const MAX_RANGE_DAYS = 92;

async function resolveItem(deps: FoodsDeps, item: LogFoodItem): Promise<LoggedItem | string> {
  if (item.protein_g !== undefined && item.food_id === undefined) {
    return { id: null, name: item.name, food_id: null, food_name: null, food_source: null, grams: item.grams ?? null,
      protein_g: r1(item.protein_g), kcal: item.kcal ?? null, method: 'quick_add', confidence: null };
  }
  let food: Food | null;
  let method: LoggedItem['method'];
  let confidence: Confidence | null = null;
  if (item.food_id !== undefined) {
    food = await getFoodById(deps.db, deps.userId, item.food_id);
    if (!food) return `food_id '${item.food_id}' not found; log it by name + grams instead, or pass protein_g for a quick add`;
    method = 'food_id';
  } else {
    if (item.grams === undefined) return `item '${item.name}': pass grams (to look the food up) or protein_g (quick add)`;
    let found: RankedFood[];
    try {
      found = await searchFoods(deps, item.name, 3);
    } catch (err) {
      if (err instanceof ApiError && err.status === 502) {
        return `item '${item.name}': food lookup is temporarily unavailable; pass protein_g for a quick add`;
      }
      if (err instanceof ApiError && err.status === 400) return `item '${item.name}': name needs a word of at least 2 letters`;
      throw err;
    }
    const best = found[0];
    if (!best) return `no food matches '${item.name}'; rephrase it (e.g. "chicken breast, grilled") or pass protein_g for a quick add`;
    // Never log a doubtful match silently: list the candidates and let the caller choose.
    if (best.confidence !== 'high') return lowConfidenceError(item.name, found);
    food = best;
    confidence = best.confidence;
    method = 'search';
  }
  const grams = item.grams ?? food.servings[0]?.grams;
  if (grams === undefined) return `item '${item.name}': grams required for ${food.name} (it has no default serving)`;
  const protein = item.protein_g ?? (food.protein_per_100g * grams) / 100;
  const kcal = item.kcal ?? (food.kcal_per_100g === null ? null : (food.kcal_per_100g * grams) / 100);
  return { id: null, name: item.name, food_id: food.id, food_name: food.name, food_source: food.source, grams,
    protein_g: r1(protein), kcal: kcal === null ? null : Math.round(kcal), method, confidence };
}

function lowConfidenceError(name: string, candidates: readonly RankedFood[]): string {
  const list = candidates.map((f) => {
    const kcal = f.kcal_per_100g === null ? '' : `, ${f.kcal_per_100g} kcal`;
    return `"${f.name}" (food_id ${f.id}, ${f.source}, per 100 g ${f.protein_per_100g} g protein${kcal}${f.warning ? `; ${f.warning}` : ''})`;
  });
  return `item '${name}': no confident match. Candidates: ${list.join('; ')}. ` +
    'Pass the right food_id with grams, rephrase the name, add it with create_custom_food, or pass protein_g for a quick add';
}

export async function logFood(deps: FoodsDeps, rawInput: unknown): Promise<LogFoodResult> {
  const input = LogFoodInput.parse(rawInput);
  const now = (deps.now ?? nowIso)();
  const at = input.at ? new Date(input.at).toISOString() : now;

  const resolved: LoggedItem[] = [];
  const errors: string[] = [];
  for (const item of input.items) {
    const r = await resolveItem(deps, item);
    if (typeof r === 'string') errors.push(r);
    else resolved.push(r);
  }
  if (errors.length > 0) throw new ApiError(400, 'bad_request', errors.join('\n'), { errors });

  if (!input.dry_run) {
    // One transaction: the seqs are reserved with the rows that use them (db/seq.ts), so all items land or none.
    const n = resolved.length;
    const stmt = deps.db.prepare(
      `INSERT INTO food_logs (id, user_id, at, food_id, grams, protein_g, kcal, note, created_at, updated_at, deleted_at, server_seq)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ${SEQ_FROM_COUNTER})`,
    );
    for (const r of resolved) r.id = uuidv7();
    await deps.db.batch([
      reserveSeqStatement(deps.db, deps.userId, n),
      ...resolved.map((r, i) =>
        stmt.bind(r.id, deps.userId, at, r.food_id, r.grams, r.protein_g, r.kcal, r.food_name ?? r.name, now, now, deps.userId, n - 1 - i)),
    ]);
  }

  const today = await proteinToday(deps.db, deps.userId, Date.parse(now));
  return {
    dry_run: input.dry_run ?? false,
    at,
    logged: resolved,
    total_protein_g: r1(resolved.reduce((s, r) => s + r.protein_g, 0)),
    today,
  };
}

/** Today's protein summary (TrainingState.protein) after a write. */
export async function proteinToday(db: D1Database, userId: string, nowMs: number): Promise<ProteinState> {
  const ctx = await loadProteinContext(db, userId);
  return proteinSummary({ now: nowMs, timezone: ctx.timezone, bodyweightKg: ctx.bodyweightKg,
    proteinGPerKg: ctx.proteinGPerKg, foodLogs: await loadFoodLogs(db, userId, nowMs) });
}

export async function getProteinLog(deps: FoodsDeps, rawInput: unknown): Promise<ProteinLogResult> {
  const input = GetProteinLogInput.parse(rawInput ?? {});
  const ctx = await loadProteinContext(deps.db, deps.userId);
  const today = localDate((deps.now ?? nowIso)(), ctx.timezone);
  const to = input.to ?? today;
  const from = input.from ?? shiftLocalDate(to, -6);
  if (from > to) throw new ApiError(400, 'bad_request', `from (${from}) is after to (${to})`);
  const span = (Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000 + 1;
  if (span > MAX_RANGE_DAYS) throw new ApiError(400, 'bad_request', `range is ${span} days; the maximum is ${MAX_RANGE_DAYS}`);

  // UTC window wide enough for any offset (−12h … +14h), then filter by local date.
  const lo = new Date(Date.parse(`${from}T00:00:00Z`) - 14 * 3_600_000).toISOString();
  const hi = new Date(Date.parse(`${to}T00:00:00Z`) + 36 * 3_600_000).toISOString();
  const { results } = await deps.db
    .prepare(
      `SELECT l.id, l.at, l.food_id, l.grams, l.protein_g, l.note, f.name AS food_name
       FROM food_logs l LEFT JOIN foods f ON f.id = l.food_id AND (f.user_id IS NULL OR f.user_id = l.user_id)
       WHERE l.user_id = ? AND l.deleted_at IS NULL AND l.at >= ? AND l.at < ? ORDER BY l.at`,
    )
    .bind(deps.userId, lo, hi)
    .all<{ id: string; at: string; food_id: string | null; grams: number | null; protein_g: number; note: string | null; food_name: string | null }>();

  const days: ProteinLogResult['days'] = [];
  for (let d = from; d <= to; d = shiftLocalDate(d, 1)) days.push({ date: d, total_g: 0, entries: [] });
  const byDate = new Map(days.map((d) => [d.date, d]));
  for (const r of results) {
    const day = byDate.get(localDate(r.at, ctx.timezone));
    if (!day) continue;
    day.entries.push({ id: r.id, at: r.at, name: r.note ?? r.food_name ?? 'Quick add', food_id: r.food_id, grams: r.grams, protein_g: r.protein_g });
    day.total_g = r1(day.total_g + r.protein_g);
  }
  const logged = days.filter((d) => d.entries.length > 0);
  const target = ctx.bodyweightKg !== null && ctx.bodyweightKg > 0 ? r1(ctx.proteinGPerKg * ctx.bodyweightKg) : null;
  return {
    from, to, timezone: ctx.timezone, target_g: target,
    avg_g: logged.length ? r1(logged.reduce((s, d) => s + d.total_g, 0) / logged.length) : 0,
    days,
  };
}
