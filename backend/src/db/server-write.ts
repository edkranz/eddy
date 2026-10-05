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
  if (value === undefined || value === null) return null;
  if (def.json.includes(column)) return JSON.stringify(value);
  if (def.bool.includes(column)) return value ? 1 : 0;
  return value;
}

export async function readSyncedRow(db: D1Database, userId: string, table: string, id: string): Promise<WireRow | null> {
  const def = tableDef(table);
  const row = await db.prepare(`SELECT * FROM ${table} WHERE id = ? AND user_id = ?`).bind(id, userId).first<Record<string, unknown>>();
  return row ? decodeRow(def, row) : null;
}

/**
 * Full-row upsert of a server-originated change. Pass every column; missing columns are stored as NULL.
 * `updated_at` is now, `created_at` is kept, `deleted_at` comes from `row.deleted_at`. The `server_seq` is reserved
 * in the same batch as the write (see db/seq.ts), and the ON CONFLICT guard never touches another user's row.
 */
export async function writeSyncedRow(db: D1Database, userId: string, table: string, row: WireRow): Promise<WireRow> {
  const def = tableDef(table);
  const id = row.id;
  if (typeof id !== 'string' || id.length === 0) throw new Error(`${table} row needs a string id`);

  const now = nowIso();
  const deletedAt = typeof row.deleted_at === 'string' ? row.deleted_at : null;
  const cols = def.columns.filter((c) => c !== 'id');
  const allCols = ['id', ...cols, 'user_id', 'created_at', 'updated_at', 'deleted_at'];
  const updates = [...cols, 'updated_at', 'deleted_at', 'server_seq'].map((c) => `${c} = excluded.${c}`).join(', ');
  const sql =
    `INSERT INTO ${table} (${allCols.join(', ')}, server_seq) VALUES (${allCols.map(() => '?').join(', ')}, ${SEQ_FROM_COUNTER}) ` +
    `ON CONFLICT(id) DO UPDATE SET ${updates} WHERE ${table}.user_id = excluded.user_id ` +
    `RETURNING created_at, server_seq`;
  const write = db
    .prepare(sql)
    .bind(id, ...cols.map((c) => encodeValue(def, c, row[c])), userId, now, now, deletedAt, userId, 0);

  const [, result] = await db.batch<{ created_at: string; server_seq: number }>([reserveSeqStatement(db, userId, 1), write]);
  const written = result?.results[0];
  if (!written) throw new ApiError(403, 'forbidden', `${table} row ${id} belongs to another user`);

  // v1.1 §2: a server-side workout or activity write (MCP tools) re-applies the cross-source duplicate rule.
  if (table === 'activities') await refreshDuplicatesFor(db, userId, { activityIds: [id] });
  if (table === 'workouts') await refreshDuplicatesFor(db, userId, { workoutIds: [id] });

  const out: WireRow = { id };
  for (const c of cols) out[c] = row[c] ?? null;
  return { ...out, user_id: userId, created_at: written.created_at, updated_at: now, deleted_at: deletedAt, server_seq: written.server_seq };
}
