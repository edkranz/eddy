/** Reads a TEXT JSON column. null/undefined stay null; non-strings are returned unchanged. */
export function parseJsonColumn<T>(v: unknown): T {
  if (v === null || v === undefined) return null as T;
  if (typeof v !== 'string') return v as T;
  return JSON.parse(v) as T;
}

/** Serialises a value for a TEXT JSON column. undefined is stored as JSON null. */
export function toJsonColumn(v: unknown): string {
  return JSON.stringify(v === undefined ? null : v);
}
