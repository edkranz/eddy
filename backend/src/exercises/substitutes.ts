import { availableSet, isDoable } from './doable';
import { primaryMuscles, secondaryMuscles, type ExerciseRow } from './repo';

export interface Substitute {
  exercise_id: string;
  name: string;
  score: number;
}

const RESISTANCE = new Set(['strength', 'calisthenics']);

function family(category: string): string {
  return RESISTANCE.has(category) ? 'resistance' : category;
}

function jaccard(a: string[], b: string[]): number {
  if (a.length === 0 && b.length === 0) return 1;
  const sb = new Set(b);
  const inter = a.filter((x) => sb.has(x)).length;
  return inter / (new Set([...a, ...b]).size);
}

/**
 * Substitutes for `target`: every target primary muscle must be a candidate primary muscle, the category family must
 * match (strength and calisthenics are interchangeable) and, when `available` is given, the candidate must be doable with it (its
 * equipment, or one of its alternative sets, fully in it; the same rule as the plan validator). Avoided exercises are left out. Score = 0.6·J(primary) + 0.25·J(secondary) + 0.1·same mechanic + 0.05·same tracking type.
 */
export function findSubstitutes(
  target: ExerciseRow,
  all: readonly ExerciseRow[],
  available: readonly string[] | null,
  limit = 10,
  /** Exercise ids the athlete avoids (#39 - Exercise preferences): never offered. */
  avoided: ReadonlySet<string> = new Set(),
): Substitute[] {
  const tp = primaryMuscles(target);
  if (tp.length === 0) return [];
  const ts = secondaryMuscles(target);
  const have = available ? availableSet(available) : null;
  const out: Substitute[] = [];
  for (const c of all) {
    if (c.id === target.id || avoided.has(c.id) || family(c.category) !== family(target.category)) continue;
    const cp = primaryMuscles(c);
    if (!tp.every((m) => cp.includes(m))) continue;
    if (have && !isDoable({ equipment: c.equipment, equipmentAlternatives: c.equipment_alternatives }, have)) continue;
    const score =
      0.6 * jaccard(tp, cp) +
      0.25 * jaccard(ts, secondaryMuscles(c)) +
      (c.mechanic !== null && c.mechanic === target.mechanic ? 0.1 : 0) +
      (c.tracking_type === target.tracking_type ? 0.05 : 0);
    out.push({ exercise_id: c.id, name: c.name, score: Math.round(score * 1000) / 1000 });
  }
  out.sort((a, b) => b.score - a.score || a.name.localeCompare(b.name));
  return out.slice(0, limit);
}
