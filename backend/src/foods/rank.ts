import type { FoodSource } from './types';

const SOURCE_WEIGHT: Record<FoodSource, number> = { custom: 3, afcd: 2, off: 1, usda: 0 };

function fold(s: string): string {
  return s.toLowerCase().normalize('NFKD').replace(/[\u0300-\u036f]/g, '');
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

export function tokenize(q: string): string[] {
  return fold(q).split(/[^a-z0-9]+/).filter((t) => t.length >= 2).slice(0, 6).map(stem);
}

interface Rankable {
  id: string;
  name: string;
  brand: string | null;
  source: FoodSource;
}

/** -1 when any token is missing. Mirrored in iOS FoodRanker.swift – keep in sync. */
export function scoreFood(tokens: readonly string[], food: Omit<Rankable, 'id'>): number {
  const hay = fold(`${food.name} ${food.brand ?? ''}`);
  const words = hay.split(/[^a-z0-9]+/).filter(Boolean);
  let score = 0;
  for (const t of tokens) {
    if (words.includes(t)) score += 10;
    else if (words.some((w) => w.startsWith(t))) score += 6;
    else if (hay.includes(t)) score += 2;
    else return -1;
  }
  const first = tokens[0];
  if (first !== undefined && words[0]?.startsWith(first)) score += 5;
  score += SOURCE_WEIGHT[food.source];
  score -= Math.min(words.length, 20) * 0.2;
  return score;
}

export function rankFoods<T extends Rankable>(q: string, foods: readonly T[], limit = 25): T[] {
  const tokens = tokenize(q);
  if (tokens.length === 0) return [];
  const seen = new Set<string>();
  const scored: { food: T; score: number }[] = [];
  for (const food of foods) {
    if (seen.has(food.id)) continue;
    seen.add(food.id);
    const score = scoreFood(tokens, food);
    if (score >= 0) scored.push({ food, score });
  }
  scored.sort((a, b) => b.score - a.score || a.food.name.localeCompare(b.food.name));
  return scored.slice(0, limit).map((s) => s.food);
}
