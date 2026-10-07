import { refreshDuplicatesFor } from '../activities/dedupe';
import { ApiError } from '../lib/errors';
import { nowIso } from '../lib/time';
import { reserveSeqStatement, SEQ_FROM_COUNTER } from './seq';
import { decodeRow, SYNC_TABLES, type SyncTableDef } from './sync-tables';

export type WireRow = Record<string, unknown>;

export { decodeRow };

function tableDef(table: string): SyncTableDef {
  const def = Object.hasOwn(SYNC_TABLES, table) ? SYNC_TABLES[table] : undefined;
  if (!def) throw new Error(`${table} is not a registered sync table`);
  return def;
}

function encodeValue(def: SyncTableDef, column: string, value: unknown): unknown {
  if (value === undefined || value === null) return def.defaults?.[column] ?? null;
  if (def.json.includes(column)) return JSON.stringify(value);
  if (def.bool.includes(column)) return value ? 1 : 0;
  return value;
}

export async function readSyncedRow(db: D1Database, userId: string, table: string, id: string): Promise<WireRow | null> {
  const def = tableDef(table);
  const row = await db.prepare(`SELECT * FROM ${table} WHERE id = ? AND user_id = ?`).bind(id, userId).first<Record<string, unknown>>();
  return row ? decodeRow(def, row) : null;
}

/** One full-row write for `writeSyncedRows`. */
export interface SyncedWrite { table: string; row: WireRow }

/** Max rows per `writeSyncedRows` call: one D1 batch (the Hevy import uses the same bound). */
export const MAX_SYNCED_WRITES = 200;

/**
 * Full-row upserts of server-originated changes, all in ONE D1 batch (one transaction): either every row lands or none.
 * Pass every column; missing columns are stored as NULL (or the table's `defaults`). `updated_at` is now, `created_at` is kept, `deleted_at` comes
 * from `row.deleted_at`. The `server_seq`s are reserved in the same batch as the writes (see db/seq.ts), and the
 * ON CONFLICT guard never touches another user's row.
 */
export async function writeSyncedRows(db: D1Database, userId: string, writes: SyncedWrite[]): Promise<WireRow[]> {
  if (writes.length === 0) return [];
  if (writes.length > MAX_SYNCED_WRITES) throw new Error(`writeSyncedRows: at most ${MAX_SYNCED_WRITES} rows, got ${writes.length}`);
  const now = nowIso();
  const n = writes.length;
  const prepared = writes.map(({ table, row }, i) => {
    const def = tableDef(table);
    const id = row.id;
    if (typeof id !== 'string' || id.length === 0) throw new Error(`${table} row needs a string id`);
    const deletedAt = typeof row.deleted_at === 'string' ? row.deleted_at : null;
    const cols = def.columns.filter((c) => c !== 'id');
    const allCols = ['id', ...cols, 'user_id', 'created_at', 'updated_at', 'deleted_at'];
    const updates = [...cols, 'updated_at', 'deleted_at', 'server_seq'].map((c) => `${c} = excluded.${c}`).join(', ');
    const sql =
      `INSERT INTO ${table} (${allCols.join(', ')}, server_seq) VALUES (${allCols.map(() => '?').join(', ')}, ${SEQ_FROM_COUNTER}) ` +
      `ON CONFLICT(id) DO UPDATE SET ${updates} WHERE ${table}.user_id = excluded.user_id ` +
      `RETURNING created_at, server_seq`;
    const stmt = db
      .prepare(sql)
      .bind(id, ...cols.map((c) => encodeValue(def, c, row[c])), userId, now, now, deletedAt, userId, n - 1 - i);
    return { table, row, id, cols, deletedAt, stmt };
  });

  const results = await db.batch<{ created_at: string; server_seq: number }>([
    reserveSeqStatement(db, userId, n),
    ...prepared.map((p) => p.stmt),
  ]);
  const out = prepared.map((p, i) => {
    const written = results[i + 1]?.results[0];
    if (!written) throw new ApiError(403, 'forbidden', `${p.table} row ${p.id} belongs to another user`);
    const row: WireRow = { id: p.id };
    for (const c of p.cols) row[c] = p.row[c] ?? null;
    return { ...row, user_id: userId, created_at: written.created_at, updated_at: now, deleted_at: p.deletedAt, server_seq: written.server_seq };
  });

  // v1.1 §2: a server-side workout or activity write (MCP tools) re-applies the cross-source duplicate rule.
  const activityIds = prepared.filter((p) => p.table === 'activities').map((p) => p.id);
  const workoutIds = prepared.filter((p) => p.table === 'workouts').map((p) => p.id);
  if (activityIds.length > 0) await refreshDuplicatesFor(db, userId, { activityIds });
  if (workoutIds.length > 0) await refreshDuplicatesFor(db, userId, { workoutIds });
  return out;
}

/** One-row `writeSyncedRows`. */
export async function writeSyncedRow(db: D1Database, userId: string, table: string, row: WireRow): Promise<WireRow> {
  const [written] = await writeSyncedRows(db, userId, [{ table, row }]);
  return written!;
}

/** The user's live (not deleted) rows of `table` whose `column` is one of `values`, decoded to wire form. */
export async function liveRowsWhere(
  db: D1Database, userId: string, table: string, column: string, values: readonly string[],
): Promise<WireRow[]> {
  const def = tableDef(table);
  if (!def.columns.includes(column)) throw new Error(`${table}.${column} is not a synced column`);
  const out: WireRow[] = [];
  for (let i = 0; i < values.length; i += 90) {
    const chunk = values.slice(i, i + 90);
    if (chunk.length === 0) continue;
    const { results } = await db
      .prepare(`SELECT * FROM ${table} WHERE user_id = ? AND deleted_at IS NULL AND ${column} IN (${chunk.map(() => '?').join(', ')})`)
      .bind(userId, ...chunk)
      .all<Record<string, unknown>>();
    out.push(...results.map((r) => decodeRow(def, r)));
  }
  return out;
}

/** The user's live row, or a 404 whose message tells Claude how to find a valid id. */
export async function requireLiveRow(db: D1Database, userId: string, table: string, id: string, notFound: string): Promise<WireRow> {
  const row = await readSyncedRow(db, userId, table, id);
  if (!row || row.deleted_at) throw new ApiError(404, 'not_found', notFound);
  return row;
}
