import type { FoodSeed } from './types';

export const AFCD_SHEET = 'All solids & liquids per 100 g';
export const KJ_PER_KCAL = 4.184;

const COL_KEY = 'public food key';
const COL_NAME = 'food name';
const COL_PROTEIN = 'protein (g)';
const COL_ENERGY_KJ = 'energy with dietary fibre, equated (kj)';

function norm(h: unknown): string {
  return String(h ?? '').replace(/\s+/g, ' ').trim().toLowerCase();
}

function toNum(v: unknown): number | null {
  if (typeof v === 'number') return Number.isFinite(v) ? v : null;
  if (typeof v === 'string' && /^\s*-?\d+(\.\d+)?\s*$/.test(v)) return Number(v);
  return null;
}

const round = (n: number, dp: number): number => Math.round(n * 10 ** dp) / 10 ** dp;

/** Converts the rows of the AFCD "All solids & liquids per 100 g" sheet into food seeds. */
export function afcdRowsToFoods(rows: readonly (readonly unknown[])[]): FoodSeed[] {
  const headerIdx = rows.findIndex((r) => norm(r?.[0]) === COL_KEY);
  if (headerIdx < 0) throw new Error('AFCD: header row starting with "Public Food Key" not found');
  const header = rows[headerIdx]!.map(norm);
  const col = (name: string): number => {
    const i = header.indexOf(name);
    if (i < 0) throw new Error(`AFCD: column "${name}" not found (headers: ${header.join(' | ')})`);
    return i;
  };
  const cKey = col(COL_KEY);
  const cName = col(COL_NAME);
  const cProtein = col(COL_PROTEIN);
  const cKj = col(COL_ENERGY_KJ);

  const seen = new Set<string>();
  const out: FoodSeed[] = [];
  for (const r of rows.slice(headerIdx + 1)) {
    const key = typeof r?.[cKey] === 'string' ? (r[cKey] as string).trim() : '';
    const name = typeof r?.[cName] === 'string' ? (r[cName] as string).replace(/\s+/g, ' ').trim() : '';
    const protein = toNum(r?.[cProtein]);
    if (!/^F\d{6}$/i.test(key) || !name || protein === null || protein < 0 || protein > 100) continue;
    const id = `afcd-${key.toLowerCase()}`;
    if (seen.has(id)) continue;
    seen.add(id);
    const kj = toNum(r?.[cKj]);
    out.push({
      id,
      source: 'afcd',
      name,
      brand: null,
      barcode: null,
      protein_per_100g: round(protein, 2),
      kcal_per_100g: kj === null ? null : round(kj / KJ_PER_KCAL, 1),
      servings: [],
    });
  }
  return out.sort((a, b) => a.id.localeCompare(b.id));
}
