import { z } from 'zod';
import { decodeRow, SYNC_TABLES } from '../db/sync-tables';
import { ApiError, unauthorized } from '../lib/errors';
import { nowIso } from '../lib/time';
import { readRowsPage } from '../sync/service';
import {
  DOCUMENT_SECTIONS, documentColumns, EXPORT_FORMAT, EXPORT_PAGE_ROWS, EXPORT_VERSION, type RowSection, sectionPageRows,
  toDocumentRow,
} from './format';

/**
 * The account export, one page per request (docs/export-format.md "Export"), so no request holds or encodes more than
 * a page of rows: a heavy account's whole history in one response would pass the Workers Free plan's 10 ms of CPU
 * (about 3 µs per row) and in time its 50 D1 queries.
 *
 *   GET /v1/account/export               → {"document": {format, version, exported_at, user, settings}, "next": cursor}
 *   GET /v1/account/export?cursor=<next> → {"section": name | null, "rows": [...], "next": cursor | null}
 *
 * The app writes the document's header, then each page's rows into its section, in DOCUMENT_SECTIONS order (a
 * section no page names is empty), until `next` is null. The cursor is opaque to the app: it holds the section, the
 * last row read and `through`, the account's server_seq counter when the export began. Pages read live rows only
 * (`deleted_at IS NULL`) with server_seq ≤ through, so a row rewritten while the export runs is never read twice (its
 * new seq is past the bound); that write is in the next export instead.
 */

const Cursor = z.object({
  /** Index into DOCUMENT_SECTIONS. */
  s: z.number().int().min(0).max(DOCUMENT_SECTIONS.length - 1),
  /** The last row read: its server_seq, or its hevy_name for hevy_exercise_map. */
  a: z.union([z.number().int().min(0), z.string().max(200)]),
  /** The snapshot bound. */
  t: z.number().int().min(0),
});
type Cursor = z.infer<typeof Cursor>;

const encodeCursor = (c: Cursor) => btoa(JSON.stringify(c)).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');

export function decodeCursor(text: string): Cursor {
  try {
    const parsed = Cursor.safeParse(JSON.parse(atob(text.replaceAll('-', '+').replaceAll('_', '/'))));
    if (parsed.success) return parsed.data;
  } catch {
    // falls through to the 400
  }
  throw new ApiError(400, 'bad_request', 'Invalid export cursor; start the export again');
}

/** Where a section's first page starts. */
const startOf = (s: number, through: number): Cursor => ({ s, a: DOCUMENT_SECTIONS[s] === 'hevy_exercise_map' ? '' : 0, t: through });

/** Each row section's SELECT list, built once: the document fields plus server_seq (the cursor). */
const PAGE_COLUMNS: Readonly<Record<string, string>> = Object.fromEntries(
  DOCUMENT_SECTIONS.filter((s): s is RowSection => s !== 'hevy_exercise_map')
    .map((s) => [s, [...documentColumns(s), 'server_seq'].join(', ')]),
);

export interface ExportHead {
  document: { format: string; version: number; exported_at: string; user: Record<string, unknown>; settings: Record<string, unknown> | null };
  next: string;
}

/** The document header and the first cursor. One D1 query; 401 when the account is gone. */
export async function exportHead(db: D1Database, userId: string, exportedAt = nowIso()): Promise<ExportHead> {
  const [users, settings, counter] = await db.batch<Record<string, unknown>>([
    db.prepare('SELECT id, email, created_at FROM users WHERE id = ?').bind(userId),
    db.prepare('SELECT * FROM user_settings WHERE id = ? AND user_id = ? AND deleted_at IS NULL').bind(userId, userId),
    db.prepare('SELECT value FROM sync_counters WHERE user_id = ?').bind(userId),
  ]);
  const user = users?.results[0];
  if (!user) throw unauthorized('Unknown user');
  const settingsRow = settings?.results[0];
  const through = Number(counter?.results[0]?.value ?? 0);
  return {
    document: {
      format: EXPORT_FORMAT,
      version: EXPORT_VERSION,
      exported_at: exportedAt,
      user: { id: user.id, email: user.email, created_at: user.created_at },
      settings: settingsRow ? toDocumentRow('user_settings', decodeRow(SYNC_TABLES.user_settings!, settingsRow)) : null,
    },
    next: encodeCursor(startOf(0, through)),
  };
}

export interface ExportPage {
  section: string | null;
  rows: Record<string, unknown>[];
  next: string | null;
}

/**
 * The next non-empty page from `cursor`: empty sections are passed over within the request (one query each, at most
 * one per section). `section` is null, with no rows, when nothing is left.
 */
export async function exportPage(db: D1Database, userId: string, cursor: Cursor): Promise<ExportPage> {
  const through = cursor.t;
  for (let s = cursor.s, from = cursor; s < DOCUMENT_SECTIONS.length; s++, from = startOf(s, through)) {
    const section = DOCUMENT_SECTIONS[s]!;
    const limit = sectionPageRows(section, EXPORT_PAGE_ROWS);
    let rows: Record<string, unknown>[];
    let last: number | string;
    if (section === 'hevy_exercise_map') {
      // Not a synced table (no server_seq): paged by name, the table's key.
      const { results } = await db
        .prepare('SELECT hevy_name, exercise_id FROM hevy_exercise_map WHERE user_id = ? AND hevy_name > ? ORDER BY hevy_name LIMIT ?')
        .bind(userId, String(from.a), limit)
        .all<{ hevy_name: string; exercise_id: string }>();
      rows = results;
      last = results.at(-1)?.hevy_name ?? '';
    } else {
      const def = SYNC_TABLES[section]!;
      const results = await readRowsPage(db, section, userId, {
        after: Number(from.a), through, limit, liveOnly: true, columns: PAGE_COLUMNS[section],
      });
      rows = results.map((r) => toDocumentRow(section, decodeRow(def, r)));
      last = Number(results.at(-1)?.server_seq ?? 0);
    }
    if (rows.length === 0) continue;
    const next = rows.length === limit ? { s, a: last, t: through }
      : s + 1 < DOCUMENT_SECTIONS.length ? startOf(s + 1, through) : null;
    return { section, rows, next: next ? encodeCursor(next) : null };
  }
  return { section: null, rows: [], next: null };
}
