/**
 * One definition of "can this exercise be done with this kit", shared by the plan validator, substitutes and
 * search (spec §7). An exercise is doable when its `equipment` set, or any `equipmentAlternatives` set, is fully owned.
 * `[]` is body weight, so an empty set is always doable.
 */

/** Spellings that mean "no equipment" (contracts §12.3). Nothing else is free, including the old catch-all `other`. */
export const BODYWEIGHT_EQUIPMENT: ReadonlySet<string> = new Set(['', 'body only', 'bodyweight', 'body weight', 'none']);

export interface EquipmentNeeds {
  equipment: readonly string[];
  equipmentAlternatives: readonly (readonly string[])[];
}

const norm = (e: string) => e.trim().toLowerCase();

/** `available` holds lower-case equipment names; build it with `availableSet`. */
export function availableSet(items: readonly string[]): Set<string> {
  return new Set(items.map(norm));
}

function missingIn(set: readonly string[], available: ReadonlySet<string>): string[] {
  const out: string[] = [];
  for (const raw of set) {
    const e = norm(raw);
    if (!BODYWEIGHT_EQUIPMENT.has(e) && !available.has(e) && !out.includes(e)) out.push(e);
  }
  return out;
}

export function isDoable(ex: EquipmentNeeds, available: ReadonlySet<string>): boolean {
  return [ex.equipment, ...ex.equipmentAlternatives].some((set) => missingIn(set, available).length === 0);
}

/** The primary set's missing items (what to add to make the usual setup work). */
export function missingFor(ex: EquipmentNeeds, available: ReadonlySet<string>): string[] {
  return missingIn(ex.equipment, available);
}

/** Each alternative's missing items, joined with ' + ' within a set and ' / ' between sets. Empty when there are none. */
export function alternativesMissingText(ex: EquipmentNeeds, available: ReadonlySet<string>): string {
  return ex.equipmentAlternatives.map((set) => missingIn(set, available).join(' + ')).filter((s) => s.length > 0).join(' / ');
}
