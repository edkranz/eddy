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
 * its natural key. One D1 query per call whatever the key and the number of rows: the keys travel as one JSON
 * parameter (a row value per key for multi-column keys, gtg_sets' program and prompt), so a large HealthKit backlog
 * or an account import never costs one query per row. Owners in `ignore` are skipped, as in findNaturalKeyConflict.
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
  const keys = new Map<string, unknown[]>();
  for (const row of rows) {
    const k = naturalKeyOf(def, row);
    if (k !== null) keys.set(k, key.map((c) => row[c]));
  }
  if (keys.size === 0) return out;
  const cols = key.join(', ');
  const picks = key.map((_, i) => `json_extract(value, '$[${i}]')`).join(', ');
  // `IS NOT NULL` on every key column lets SQLite use the partial unique indexes (idx_gtg_sets_prompt).
  const where = `user_id = ? AND ${key.map((c) => `${c} IS NOT NULL`).join(' AND ')}${def.naturalKeyLiveOnly ? ' AND deleted_at IS NULL' : ''}`;
  const { results } = await db
    .prepare(`SELECT id, ${cols} FROM ${table} WHERE ${where} AND (${cols}) IN (SELECT ${picks} FROM json_each(?))`)
    .bind(userId, JSON.stringify([...keys.values()]))
    .all<Record<string, unknown> & { id: string }>();
  const owners = new Map<string, string[]>();
  for (const r of results) {
    const k = naturalKeyOf(def, r);
    if (k !== null) owners.set(k, [...(owners.get(k) ?? []), r.id]);
  }
  for (const row of rows) {
    const k = naturalKeyOf(def, row);
    const other = k === null ? undefined : (owners.get(k) ?? []).find((id) => id !== String(row.id) && !ignore.has(id));
    if (other) out.set(String(row.id), other);
  }
  return out;
}
