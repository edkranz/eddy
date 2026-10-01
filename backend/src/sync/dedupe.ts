import type { SyncTableDef } from '../db/sync-tables';

/**
 * Returns the id of another row owned by `userId` that already uses this row's natural key, or null.
 * `table` and the key columns come from the SYNC_TABLES registry, never from the request, so interpolating them is safe.
 */
export async function findNaturalKeyConflict(
  db: D1Database,
  table: string,
  def: SyncTableDef,
  userId: string,
  row: Record<string, unknown>,
): Promise<string | null> {
  const key = def.naturalKey;
  if (!key || key.length === 0) return null;
  const values = key.map((c) => row[c]);
  if (values.some((v) => v === undefined || v === null)) return null;
  const where = key.map((c) => `${c} = ?`).join(' AND ');
  const found = await db
    .prepare(`SELECT id FROM ${table} WHERE user_id = ? AND ${where} AND id <> ? LIMIT 1`)
    .bind(userId, ...values, String(row.id))
    .first<{ id: string }>();
  return found?.id ?? null;
}

/** The natural-key value of a row as a map key, or null when the table has none or the row omits a key column. */
export function naturalKeyOf(def: SyncTableDef, row: Record<string, unknown>): string | null {
  const key = def.naturalKey;
  if (!key || key.length === 0) return null;
  const values = key.map((c) => row[c]);
  if (values.some((v) => v === undefined || v === null)) return null;
  return JSON.stringify(values);
}
