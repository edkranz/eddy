import { categoryProblem } from './plausibility';
import type { Food, FoodSource } from './types';

const SOURCE_WEIGHT: Record<FoodSource, number> = { custom: 3, afcd: 2, off: 1, usda: 0 };

function fold(s: string): string {
  return s.toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '');
}

/** Plural → stem that prefix-matches the singular: eggs→egg, tomatoes→tomato, berries→berr. Mirrored in FoodRanker.swift. */
function stem(t: string): string {
  if (t.length <= 3) return t;
  if (t.endsWith('ies')) return t.slice(0, -3);
  if (t.endsWith('oes')) return t.slice(0, -2);
  if (t.endsWith('es') && !t.endsWith('ses')) return t.slice(0, -2);
  if (t.endsWith('s') && !t.endsWith('ss')) return t.slice(0, -1);
  return t;
}

function queryWords(q: string): string[] {
  return fold(q).split(/[^a-z0-9]+/).filter((t) => t.length >= 2).slice(0, 6);
}

export function tokenize(q: string): string[] {
  return queryWords(q).map(stem);
}

/**
 * Query token → words AFCD uses instead. AFCD names the cooking method ("boiled", "poached"), never "cooked", and
 * files jasmine and basmati as white rice. A synonym is matched as a word prefix, like the token itself; the first
 * one is the usual meaning (cooked rice or eggs are boiled) and scores a little higher.
 */
export const SYNONYMS: Readonly<Record<string, readonly string[]>> = {
  cooked: ['boiled', 'steamed', 'poached', 'microwaved', 'baked', 'roasted', 'grilled', 'fried', 'scrambled', 'casseroled', 'stewed', 'simmered', 'braised'],
  raw: ['uncooked'],
  uncooked: ['raw', 'dry'],
  jasmine: ['white'],
  basmati: ['white'],
  yogurt: ['yoghurt'],
  shrimp: ['prawn'],
  ground: ['mince'],
};

/** A name with one of these words is the opposite of what was asked for, as is "un" + the token ("uncooked"). */
const OPPOSITES: Readonly<Record<string, readonly string[]>> = {
  cooked: ['raw', 'dry'],
  raw: ['cooked', ...(SYNONYMS.cooked ?? [])],
};

/** Query words a food may lack and still be offered: none for 1–2 words, then fewer than half (1 of 3–4, 2 of 5–6). */
export function maxMissing(tokenCount: number): number {
  return Math.floor((tokenCount - 1) / 2);
}

/** Name words that make a packaged product a dish rather than a single food, unless the query uses them too. */
const COMPOSITE_WORDS = ['kit', 'meal', 'with', 'and', 'sauce', 'dish', 'bowl', 'salad', 'soup', 'curry', 'stir', 'sandwich', 'wrap', 'pizza', 'pie', 'burger'];
const COMPOSITE_EXTRA_WORDS = 8;

export type Confidence = 'high' | 'low';
export interface MatchInfo {
  /** high: every query word is in the name (synonyms count), it is not a dish, and its numbers are plausible. */
  confidence: Confidence;
  /** Why the match is low confidence; absent when high. */
  warning?: string;
}
export type RankedFood = Food & MatchInfo;

interface Rankable {
  id: string;
  name: string;
  brand: string | null;
  source: FoodSource;
  protein_per_100g?: number;
  kcal_per_100g?: number | null;
}

/** Points for one query token: whole word 10, synonym 9 or 8, word prefix 6, substring 2, missing 0, opposite -1. */
function tokenScore(t: string, words: readonly string[], hay: string): number {
  if (words.includes(`un${t}`) || OPPOSITES[t]?.some((o) => words.includes(o))) return -1;
  if (words.includes(t)) return 10;
  const syn = SYNONYMS[t]?.findIndex((s) => words.some((w) => w.startsWith(s))) ?? -1;
  if (syn >= 0) return syn === 0 ? 9 : 8;
  if (words.some((w) => w.startsWith(t))) return 6;
  return hay.includes(t) ? 2 : 0;
}

interface Scored {
  score: number;
  /** Indexes into the query tokens. */
  missing: number[];
  composite: boolean;
}

/**
 * null when the name contradicts the query or lacks too many of its words. The base scoring (tokens, first word,
 * source, length) mirrors iOS FoodRanker.swift; synonyms, opposites, missing words and dishes are server-only.
 */
export function scoreFood(tokens: readonly string[], food: Omit<Rankable, 'id'>): Scored | null {
  const hay = fold(`${food.name} ${food.brand ?? ''}`);
  const words = hay.split(/[^a-z0-9]+/).filter(Boolean);
  let score = 0;
  let literal = 0;
  const missing: number[] = [];
  for (const [i, t] of tokens.entries()) {
    const s = tokenScore(t, words, hay);
    if (s < 0) return null;
    if (s === 0) missing.push(i);
    if (s === 10 || s === 6) literal++;
    score += s;
  }
  // A partial match needs more than half of the query's own words (not synonyms: "white" + "boiled" is also cabbage).
  if (missing.length > 0 && literal < tokens.length - maxMissing(tokens.length)) return null;
  const first = tokens[0];
  if (first !== undefined && words[0]?.startsWith(first)) score += 5;
  score += SOURCE_WEIGHT[food.source];
  score -= Math.min(words.length, 20) * 0.2;

  // Packaged dishes and meal kits mention the food among many others ("... with rice noodles ... meal kit").
  let composite = false;
  if (food.source === 'off' || food.source === 'usda') {
    const nameWords = fold(food.name).split(/[^a-z0-9]+/).filter(Boolean);
    const extra = nameWords.filter((w) => !tokens.some((t) => w.startsWith(t)));
    composite = extra.length > COMPOSITE_EXTRA_WORDS || extra.some((w) => COMPOSITE_WORDS.includes(w));
    if (composite) score -= 8;
  }
  return { score, missing, composite };
}

function matchInfo(words: readonly string[], tokens: readonly string[], food: Rankable, s: Scored): MatchInfo {
  const warnings: string[] = [];
  if (s.missing.length > 0) warnings.push(`name lacks ${s.missing.map((i) => `"${words[i]}"`).join(', ')}`);
  if (s.composite) warnings.push('looks like a mixed dish or meal kit, not a single food');
  // AFCD and the user's own foods are trusted; upstream label data is checked against the food asked for.
  if ((food.source === 'off' || food.source === 'usda') && food.protein_per_100g !== undefined) {
    const problem = categoryProblem(tokens, { protein_per_100g: food.protein_per_100g, kcal_per_100g: food.kcal_per_100g ?? null });
    if (problem) warnings.push(problem);
  }
  return warnings.length === 0 ? { confidence: 'high' } : { confidence: 'low', warning: warnings.join('; ') };
}

/**
 * Order: confident custom and AFCD foods, confident upstream products, then every low-confidence match; by score
 * within each. Foods that contradict the query or lack too many of its words are dropped.
 */
export function rankFoods<T extends Rankable>(q: string, foods: readonly T[], limit = 25): (T & MatchInfo)[] {
  const words = queryWords(q);
  const tokens = words.map(stem);
  if (tokens.length === 0) return [];
  const seen = new Set<string>();
  const scored: { food: T & MatchInfo; score: number }[] = [];
  for (const food of foods) {
    if (seen.has(food.id)) continue;
    seen.add(food.id);
    const s = scoreFood(tokens, food);
    if (!s) continue;
    // Re-ranking an already ranked list (local + online) replaces the old match info.
    const { confidence: _c, warning: _w, ...rest } = food as T & Partial<MatchInfo>;
    scored.push({ food: { ...(rest as T), ...matchInfo(words, tokens, food, s) }, score: s.score });
  }
  const tier = (f: Rankable & MatchInfo): number => (f.confidence === 'low' ? 2 : f.source === 'custom' || f.source === 'afcd' ? 0 : 1);
  scored.sort((a, b) => tier(a.food) - tier(b.food) || b.score - a.score || a.food.name.localeCompare(b.food.name));
  return scored.slice(0, limit).map((s) => s.food);
}
