import { z } from 'zod';
import { decodeRow, SYNC_TABLES } from '../db/sync-tables';
import { ApiError, unauthorized } from '../lib/errors';
import { nowIso } from '../lib/time';
import { readRowsPage } from '../sync/service';
import {
  COACH_SECTION_COLUMNS, COACH_SECTIONS, type CoachSection, DOCUMENT_SECTIONS, documentColumns, EXPORT_FORMAT, EXPORT_PAGE_ROWS, EXPORT_VERSION,
  exportSections, KEYED_SECTIONS, ROW_SECTIONS, sectionPageRows, toDocumentRow,
} from './format';

/**
 * The account export, one page per request (docs/export-format.md "Export"), so no request holds or encodes more than
 * a page of rows: a heavy account's whole history in one response would pass the Workers Free plan's 10 ms of CPU
 * (about 3 µs per row) and in time its 50 D1 queries.
 *
 *   GET /v1/account/export[?contract=N]  → {"document": {format, version, exported_at, user, settings}, "next": cursor}
 *   GET /v1/account/export?cursor=<next> → {"section": name | null, "rows": [...], "next": cursor | null}
 *
 * The app writes the document's header, then each page's rows into its section, in the order of the sections its
 * contract knows (exportSections; a section no page names is empty), until `next` is null. The cursor is opaque to
 * the app: it holds the contract, the section, the last row read and `through`, the account's server_seq counter
 * when the export began. Pages read live rows only
 * (`deleted_at IS NULL`) with server_seq ≤ through, so a row rewritten while the export runs is never read twice (its
 * new seq is past the bound); that write is in the next export instead.
 */

const Cursor = z.object({
  /** The client's export contract (absent: 1, an app from before contracts, or a cursor written before them). */
  c: z.number().int().min(1).optional(),
  /** Index into exportSections(c). */
  s: z.number().int().min(0).max(DOCUMENT_SECTIONS.length - 1),
  /** The last row read: its server_seq, or its key (hevy_name; id for the coach's records) for a keyed section. */
  a: z.union([z.number().int().min(0), z.string().max(200)]),
  /** The snapshot bound. */
  t: z.number().int().min(0),
});
type Cursor = z.infer<typeof Cursor>;

const encodeCursor = (c: Cursor) => btoa(JSON.stringify(c)).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');

export function decodeCursor(text: string): Cursor {
  try {
    const parsed = Cursor.safeParse(JSON.parse(atob(text.replaceAll('-', '+').replaceAll('_', '/'))));
    if (parsed.success && parsed.data.s < exportSections(parsed.data.c ?? 1).length) return parsed.data;
  } catch {
    // falls through to the 400
  }
  throw new ApiError(400, 'bad_request', 'Invalid export cursor; start the export again');
}

/** Where a section's first page starts (`c` is left out for contract 1, as cursors before contracts were). */
function startOf(contract: number, s: number, through: number): Cursor {
  const a = KEYED_SECTIONS.includes(exportSections(contract)[s]!) ? '' : 0;
  return contract > 1 ? { c: contract, s, a, t: through } : { s, a, t: through };
}

/** The `contract` query parameter: absent is 1; anything but a positive integer is a 400. */
export function parseContract(text: string | undefined): number {
  if (text === undefined) return 1;
  const n = Number(text);
  if (!/^[0-9]+$/.test(text) || !Number.isSafeInteger(n) || n < 1) {
    throw new ApiError(400, 'bad_request', 'contract must be a positive integer (the export contract the app writes)');
  }
  return n;
}

/** Each row section's SELECT list, built once: the document fields plus server_seq (the cursor). */
const PAGE_COLUMNS: Readonly<Record<string, string>> = Object.fromEntries(
  ROW_SECTIONS.map((s) => [s, [...documentColumns(s), 'server_seq'].join(', ')]),
);

const isCoachSection = (s: string): s is CoachSection => (COACH_SECTIONS as readonly string[]).includes(s);

/** A coach record as the document has it: JSON columns parsed. */
function coachDocumentRow(section: CoachSection, row: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = { ...row };
  for (const col of COACH_SECTION_COLUMNS[section].json) {
    if (typeof out[col] === 'string') out[col] = JSON.parse(out[col] as string);
  }
  return out;
}

export interface ExportHead {
  document: { format: string; version: number; exported_at: string; user: Record<string, unknown>; settings: Record<string, unknown> | null };
  next: string;
}

/** The document header and the first cursor for `contract`. One D1 query; 401 when the account is gone. */
export async function exportHead(db: D1Database, userId: string, contract = 1, exportedAt = nowIso()): Promise<ExportHead> {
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
    next: encodeCursor(startOf(contract, 0, through)),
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
  const contract = cursor.c ?? 1;
  const sections = exportSections(contract);
  for (let s = cursor.s, from = cursor; s < sections.length; s++, from = startOf(contract, s, through)) {
    const section = sections[s]!;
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
    } else if (isCoachSection(section)) {
      // Server-only tables: no server_seq, no tombstones (they are deleted for good); paged by id.
      const coach = section;
      const { results } = await db
        .prepare(`SELECT ${COACH_SECTION_COLUMNS[coach].columns.join(', ')} FROM ${coach} WHERE user_id = ? AND id > ? ORDER BY id LIMIT ?`)
        .bind(userId, String(from.a), limit)
        .all<Record<string, unknown>>();
      rows = results.map((r) => coachDocumentRow(coach, r));
      last = String(results.at(-1)?.id ?? '');
    } else {
      // Left: a synced table's section (ROW_SECTIONS).
      const def = SYNC_TABLES[section]!;
      const results = await readRowsPage(db, section, userId, {
        after: Number(from.a), through, limit, liveOnly: true, columns: PAGE_COLUMNS[section],
      });
      rows = results.map((r) => toDocumentRow(section, decodeRow(def, r)));
      last = Number(results.at(-1)?.server_seq ?? 0);
    }
    if (rows.length === 0) continue;
    const next = rows.length === limit ? { ...from, a: last }
      : s + 1 < sections.length ? startOf(contract, s + 1, through) : null;
    return { section, rows, next: next ? encodeCursor(next) : null };
  }
  return { section: null, rows: [], next: null };
}
