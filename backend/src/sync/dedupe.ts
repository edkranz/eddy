import type { SyncTableDef } from '../db/sync-tables';

/**
 * Returns the id of another row owned by `userId` that already uses this row's natural key, or null.
 * `table` and the key columns come from the SYNC_TABLES registry, never from the request, so interpolating them is safe.
 * `ignore` holds ids that no longer own their key: tombstones in the same push, written before this row.
 */
export async function findNaturalKeyConflict(
  db: D1Database,
  table: string,
  def: SyncTableDef,
  userId: string,
  row: Record<string, unknown>,
  ignore: ReadonlySet<string> = new Set(),
): Promise<string | null> {
  const key = def.naturalKey;
  if (!key || key.length === 0) return null;
  const values = key.map((c) => row[c]);
  if (values.some((v) => v === undefined || v === null)) return null;
  const where = key.map((c) => `${c} = ?`).join(' AND ') + (def.naturalKeyLiveOnly ? ' AND deleted_at IS NULL' : '');
  // Few rows share a key (the unique index allows one live owner), so `ignore` is applied here, not as bound params.
  const { results } = await db
    .prepare(`SELECT id FROM ${table} WHERE user_id = ? AND ${where} AND id <> ?`)
    .bind(userId, ...values, String(row.id))
    .all<{ id: string }>();
  return results.find((r) => !ignore.has(r.id))?.id ?? null;
}

/** The natural-key value of a row as a map key, or null when the table has none or the row omits a key column. */
export function naturalKeyOf(def: SyncTableDef, row: Record<string, unknown>): string | null {
  const key = def.naturalKey;
  if (!key || key.length === 0) return null;
  const values = key.map((c) => row[c]);
  if (values.some((v) => v === undefined || v === null)) return null;
  return JSON.stringify(values);
}

/**
 * Bulk form of findNaturalKeyConflict for one push: returns row id → id of another row of the user that already uses
 * its natural key. Single-column keys are read with chunked IN queries (one per 90 rows, like loadExisting) so a large
 * HealthKit backlog does not cost one D1 query per row; multi-column keys fall back to per-row lookups. Owners in
 * `ignore` are skipped, as in findNaturalKeyConflict.
 */
export async function findNaturalKeyConflicts(
  db: D1Database,
  table: string,
  def: SyncTableDef,
  userId: string,
  rows: Record<string, unknown>[],
  ignore: ReadonlySet<string> = new Set(),
): Promise<Map<string, string>> {
  const out = new Map<string, string>();
  const key = def.naturalKey;
  if (!key || key.length === 0 || rows.length === 0) return out;
  if (key.length > 1) {
    for (const row of rows) {
      const other = await findNaturalKeyConflict(db, table, def, userId, row, ignore);
      if (other) out.set(String(row.id), other);
    }
    return out;
  }
  const col = key[0]!;
  const values = [...new Set(rows.map((r) => r[col]).filter((v) => v !== undefined && v !== null))];
  const owners = new Map<unknown, string[]>();
  for (let i = 0; i < values.length; i += 90) {
    const chunk = values.slice(i, i + 90);
    const { results } = await db
      .prepare(`SELECT id, ${col} AS k FROM ${table} WHERE user_id = ? AND ${col} IN (${chunk.map(() => '?').join(', ')})${def.naturalKeyLiveOnly ? ' AND deleted_at IS NULL' : ''}`)
      .bind(userId, ...chunk)
      .all<{ id: string; k: unknown }>();
    for (const r of results) owners.set(r.k, [...(owners.get(r.k) ?? []), r.id]);
  }
  for (const row of rows) {
    const other = (owners.get(row[col]) ?? []).find((id) => id !== String(row.id) && !ignore.has(id));
    if (other) out.set(String(row.id), other);
  }
  return out;
}
