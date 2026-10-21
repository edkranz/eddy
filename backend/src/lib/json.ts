/** Reads a TEXT JSON column. null/undefined stay null; non-strings are returned unchanged. */
export function parseJsonColumn<T>(v: unknown): T {
  if (v === null || v === undefined) return null as T;
  if (typeof v !== 'string') return v as T;
  return JSON.parse(v) as T;
}

/**
 * Reads a JSON TEXT column holding string[][] (exercises.equipment_alternatives). Sync does not shape-validate it, so
 * anything that is not an array of string arrays (bad JSON, wrong shape, non-string items) reads as no alternatives.
 */
export function parseStringSets(v: unknown): string[][] {
  let parsed: unknown = v;
  if (typeof v === 'string') {
    try {
      parsed = JSON.parse(v);
    } catch {
      return [];
    }
  }
  if (!Array.isArray(parsed)) return [];
  const sets = parsed as unknown[];
  return sets.every((s) => Array.isArray(s) && s.every((q) => typeof q === 'string')) ? (sets as string[][]) : [];
}

/** Serialises a value for a TEXT JSON column. undefined is stored as JSON null. */
export function toJsonColumn(v: unknown): string {
  return JSON.stringify(v === undefined ? null : v);
}
