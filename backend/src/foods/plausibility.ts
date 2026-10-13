import type { Food } from './types';

/** Per-100 g values as the upstream reported them; null when missing. */
export interface Nutrients {
  protein: number;
  carbs: number | null;
  fat: number | null;
  kcal: number | null;
  /** Any alcohol present: Atwater (4p + 4c + 9f) ignores its 7 kcal/g, so the energy check is skipped. */
  alcohol: boolean;
}

/**
 * Why a search hit's numbers cannot be per-100 g values of a real food, or null when they can. Catches typos and
 * per-serving values typed into the per-100 g fields: more than 100 g of macros, more energy than pure fat, or energy
 * that disagrees with the macros (tolerance covers fibre, polyols and label rounding).
 */
export function nutrientProblem(n: Nutrients): string | null {
  if (n.kcal !== null && n.kcal > 900) return `${n.kcal} kcal per 100 g is more than pure fat`;
  const mass = n.protein + (n.carbs ?? 0) + (n.fat ?? 0);
  if (mass > 105) return `${Math.round(mass)} g of macronutrients per 100 g`;
  if (n.kcal === null || n.alcohol) return null;
  if (n.protein * 4 > n.kcal * 1.2 + 10) return `${n.protein} g protein needs more than ${n.kcal} kcal`;
  if (n.carbs === null || n.fat === null) return null;
  const atwater = 4 * n.protein + 4 * n.carbs + 9 * n.fat;
  if (Math.abs(n.kcal - atwater) > Math.max(50, 0.35 * n.kcal)) return `${n.kcal} kcal disagrees with its macros (~${Math.round(atwater)} kcal)`;
  return null;
}

/** OFF stores both per-100 g and per-serving values; when they disagree with the serving size, one of them is wrong. */
export function servingProblem(per100g: number | null, perServing: number | null, servingGrams: number | null): string | null {
  if (per100g === null || perServing === null || servingGrams === null || servingGrams <= 0) return null;
  const expected = (per100g * servingGrams) / 100;
  return Math.abs(expected - perServing) > Math.max(1, 0.3 * perServing)
    ? `per-serving value ${perServing} does not match ${per100g} per 100 g x ${servingGrams} g`
    : null;
}

const has = (tokens: readonly string[], words: readonly string[]): boolean => tokens.some((t) => words.includes(t));
const STARCHES = ['rice', 'noodle', 'pasta', 'spaghetti', 'macaroni', 'penne', 'fettuccine', 'quinoa', 'couscous'];
const EGG_WORDS = ['egg', 'whole', 'chicken', 'cooked', 'boiled', 'hard', 'soft', 'poached', 'fried', 'scrambled', 'raw', 'large', 'free', 'range'];

/**
 * Per-100 g ranges for a few foods people log by generic name, keyed on the query's (stemmed) tokens. Upstream
 * products outside the range are flagged: OFF's "Jasmine cooked rice" at 225 kcal is dry-rice energy on a cooked label.
 */
const CATEGORIES: { label: string; when: (tokens: readonly string[]) => boolean; kcal: [number, number]; protein: [number, number] }[] = [
  {
    label: 'cooked rice, pasta or noodles',
    when: (t) => has(t, STARCHES) && has(t, ['cooked', 'boiled', 'steamed']),
    kcal: [40, 200],
    protein: [0, 10],
  },
  {
    label: 'whole egg',
    when: (t) => t.includes('egg') && t.every((x) => EGG_WORDS.includes(x)),
    kcal: [100, 260],
    protein: [9, 17],
  },
];

/** Why `food` is implausible as the food `tokens` asks for, or null. */
export function categoryProblem(tokens: readonly string[], food: Pick<Food, 'protein_per_100g' | 'kcal_per_100g'>): string | null {
  for (const c of CATEGORIES) {
    if (!c.when(tokens)) continue;
    const kcal = food.kcal_per_100g;
    if (kcal !== null && (kcal < c.kcal[0] || kcal > c.kcal[1])) {
      return `${kcal} kcal per 100 g is outside ${c.kcal[0]}–${c.kcal[1]} for ${c.label}`;
    }
    const p = food.protein_per_100g;
    if (p < c.protein[0] || p > c.protein[1]) return `${p} g protein per 100 g is outside ${c.protein[0]}–${c.protein[1]} for ${c.label}`;
  }
  return null;
}
