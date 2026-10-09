import { z } from 'zod';
import { decodeRow, SYNC_TABLES } from '../db/sync-tables';
import { ApiError, badRequest, unauthorized } from '../lib/errors';
import { nowIso } from '../lib/time';
import { PLAN_KIND_CONTRACT } from '../sync/plans';
import { MAX_PUSH, type SyncChange } from '../sync/protocol';
import { applyChanges } from '../sync/service';
import { documentColumns, EXPORT_FORMAT, EXPORT_ONLY_SECTIONS, EXPORT_VERSION, ROW_SECTIONS, type RowSection } from './format';

/**
 * Rows one import request may carry (settings and Hevy matches included). It keeps a request to a few dozen D1 queries
 * and well inside the Worker's CPU and subrequest limits; a bigger file is sent in parts, each a valid document with
 * a subset of the sections (the app splits files itself, docs/export-format.md).
 */
export const MAX_IMPORT_ROWS = 1000;
/** Request body limit for POST /v1/account/import. */
export const MAX_IMPORT_BYTES = 8 * 1024 * 1024;
/** At most this many per-row errors are listed in the summary (the counts are always complete). */
export const MAX_REPORTED_ERRORS = 100;

/** Every row needs a string id and updated_at; the per-table rules (UUID ids, docs, enums…) are the sync push's. */
const Row = z.looseObject({ id: z.string().min(1).max(100), updated_at: z.string().min(1).max(64) });
const Settings = z.looseObject({ updated_at: z.string().min(1).max(64).optional() });
const HevyMatch = z.object({ hevy_name: z.string().min(1).max(200), exercise_id: z.string().min(1).max(200) });

export const ImportDocument = z.object({
  format: z.literal(EXPORT_FORMAT),
  version: z.literal(EXPORT_VERSION),
  exported_at: z.string().optional(),
  user: z.unknown().optional(),
  settings: Settings.nullable().optional(),
  ...(Object.fromEntries(ROW_SECTIONS.map((s) => [s, z.array(Row).optional()])) as Record<RowSection, z.ZodOptional<z.ZodArray<typeof Row>>>),
  hevy_exercise_map: z.array(HevyMatch).optional(),
});
export type ImportDocument = z.infer<typeof ImportDocument>;

export interface SectionCounts {
  /** Rows of this section in the request. */
  received: number;
  /** Written: new rows, and rows newer than the account's copy. */
  applied: number;
  /** Left alone: the account already has this row at the same or a newer updated_at (or the section is export-only). */
  skipped: number;
  /** Refused: listed in `errors` with the reason (up to MAX_REPORTED_ERRORS). */
  rejected: number;
}

export interface ImportError { section: string; id: string; reason: string }

export interface ImportSummary {
  sections: Record<string, SectionCounts>;
  totals: SectionCounts;
  errors: ImportError[];
  errors_truncated: boolean;
}

/** 400 for anything that is not an Eddy export this server reads; the version gets its own code. */
export function parseImportDocument(raw: unknown): ImportDocument {
  if (raw && typeof raw === 'object' && (raw as { format?: unknown }).format === EXPORT_FORMAT) {
    const version = (raw as { version?: unknown }).version;
    if (version !== EXPORT_VERSION) {
      throw new ApiError(400, 'unsupported_version', `This server reads ${EXPORT_FORMAT} version ${EXPORT_VERSION}, not ${JSON.stringify(version ?? null)}`);
    }
  }
  const parsed = ImportDocument.safeParse(raw);
  if (!parsed.success) throw badRequest('Not an Eddy export file', parsed.error.issues.slice(0, 20));
  const rows = ROW_SECTIONS.reduce((n, s) => n + (parsed.data[s]?.length ?? 0), 0)
    + (parsed.data.hevy_exercise_map?.length ?? 0) + (parsed.data.settings ? 1 : 0);
  if (rows > MAX_IMPORT_ROWS) {
    throw new ApiError(413, 'too_large', `At most ${MAX_IMPORT_ROWS} rows per import request (this one has ${rows}); send the file in parts`);
  }
  return parsed.data;
}

/** The document fields of a row, as a sync push row: no user_id or server_seq, and always live (deleted_at null). */
function pushRow(table: RowSection | 'user_settings', row: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const col of documentColumns(table)) if (Object.hasOwn(row, col)) out[col] = row[col];
  out.id = row.id;
  out.deleted_at = null;
  return out;
}

/** The sync push's reasons, in the words of an import. */
function importReason(reason: string): string {
  return reason === 'forbidden' ? 'id_used_by_another_account' : reason;
}

/** JSON with object keys sorted, so two decoded values compare equal whatever order their keys were written in. */
function stableJson(v: unknown): string {
  if (Array.isArray(v)) return `[${v.map(stableJson).join(',')}]`;
  if (v && typeof v === 'object') {
    return `{${Object.keys(v).sort().map((k) => `${JSON.stringify(k)}:${stableJson((v as Record<string, unknown>)[k])}`).join(',')}}`;
  }
  return JSON.stringify(v ?? null);
}

class Tally {
  sections: Record<string, SectionCounts> = {};
  errors: ImportError[] = [];
  rejectedTotal = 0;

  counts(section: string): SectionCounts {
    return (this.sections[section] ??= { received: 0, applied: 0, skipped: 0, rejected: 0 });
  }

  reject(section: string, id: string, reason: string): void {
    this.counts(section).rejected++;
    if (this.errors.length < MAX_REPORTED_ERRORS) this.errors.push({ section, id, reason });
    this.rejectedTotal++;
  }

  summary(): ImportSummary {
    const totals: SectionCounts = { received: 0, applied: 0, skipped: 0, rejected: 0 };
    for (const c of Object.values(this.sections)) {
      totals.received += c.received;
      totals.applied += c.applied;
      totals.skipped += c.skipped;
      totals.rejected += c.rejected;
    }
    return { sections: this.sections, totals, errors: this.errors, errors_truncated: this.rejectedTotal > this.errors.length };
  }
}

/** Pushes one section through the sync service (MAX_PUSH rows per call) and counts the outcome. */
async function importSection(db: D1Database, userId: string, section: RowSection, rows: Record<string, unknown>[], tally: Tally): Promise<void> {
  const counts = tally.counts(section);
  counts.received += rows.length;
  if (EXPORT_ONLY_SECTIONS.includes(section)) {
    counts.skipped += rows.length;
    return;
  }
  for (let i = 0; i < rows.length; i += MAX_PUSH) {
    const chunk = rows.slice(i, i + MAX_PUSH);
    const changes: SyncChange[] = chunk.map((row) => ({ table: section, row: pushRow(section, row) }));
    const { applied, rejected } = await applyChanges(db, userId, changes, { contract: PLAN_KIND_CONTRACT, skipNotNewer: true });
    counts.applied += applied;
    for (const r of rejected) tally.reject(section, r.id, importReason(r.reason));
    counts.skipped += chunk.length - applied - rejected.length;
  }
}

/**
 * The file's settings replace the account's when any value differs (an import is an explicit restore, and a new
 * account's settings row is always newer than the file). Equal values write nothing. The row keeps this account's id.
 */
async function importSettings(db: D1Database, userId: string, settings: Record<string, unknown>, tally: Tally): Promise<void> {
  const counts = tally.counts('settings');
  counts.received++;
  const def = SYNC_TABLES.user_settings!;
  const storedRaw = await db.prepare('SELECT * FROM user_settings WHERE id = ? AND user_id = ?').bind(userId, userId)
    .first<Record<string, unknown>>();
  const stored = storedRaw ? decodeRow(def, storedRaw) : null;
  const incoming = pushRow('user_settings', settings);
  delete incoming.created_at;
  const changed = def.columns.some((col) => col !== 'id' && Object.hasOwn(incoming, col)
    && (!stored || stableJson(incoming[col]) !== stableJson(stored[col])));
  if (stored && !changed && stored.deleted_at === null) {
    counts.skipped++;
    return;
  }
  // Newer than the stored row even when a device clock wrote it slightly in the future.
  const now = nowIso();
  const storedAt = typeof stored?.updated_at === 'string' ? stored.updated_at : '';
  const updatedAt = storedAt >= now ? new Date(Date.parse(storedAt) + 1).toISOString() : now;
  const row = { ...incoming, id: userId, updated_at: updatedAt, ...(stored ? { created_at: stored.created_at } : {}) };
  const { applied, rejected } = await applyChanges(db, userId, [{ table: 'user_settings', row }], { contract: PLAN_KIND_CONTRACT });
  counts.applied += applied;
  for (const r of rejected) tally.reject('settings', 'settings', importReason(r.reason));
  counts.skipped += 1 - applied - rejected.length;
}

/** Hevy name matches the account does not have yet. A name already matched keeps the account's match. */
async function importHevyMatches(db: D1Database, userId: string, rows: { hevy_name: string; exercise_id: string }[], tally: Tally): Promise<void> {
  const counts = tally.counts('hevy_exercise_map');
  counts.received += rows.length;
  for (let i = 0; i < rows.length; i += 100) {
    const chunk = rows.slice(i, i + 100);
    const results = await db.batch(chunk.map((r) => db
      .prepare('INSERT INTO hevy_exercise_map (user_id, hevy_name, exercise_id) VALUES (?, ?, ?) ON CONFLICT(user_id, hevy_name) DO NOTHING')
      .bind(userId, r.hevy_name, r.exercise_id)));
    const written = results.reduce((n, r) => n + (r.meta.changes ?? 0), 0);
    counts.applied += written;
    counts.skipped += chunk.length - written;
  }
}

/**
 * Merges an export document into the signed-in account (docs/export-format.md "Import"). Rows go through the sync
 * push (contracts §5): its validation, last-writer-wins on updated_at (ties skipped, so a second import of the same
 * file writes nothing), ownership (a row whose id belongs to another account is rejected, never touched or renamed),
 * and fresh server_seqs, so every device pulls the imported rows on its next sync.
 */
export async function importDocument(db: D1Database, userId: string, doc: ImportDocument): Promise<ImportSummary> {
  const user = await db.prepare('SELECT id FROM users WHERE id = ?').bind(userId).first();
  if (!user) throw unauthorized('Unknown user');
  const tally = new Tally();
  if (doc.settings) await importSettings(db, userId, doc.settings, tally);
  for (const section of ROW_SECTIONS) {
    const rows = doc[section];
    if (rows && rows.length > 0) await importSection(db, userId, section, rows, tally);
  }
  if (doc.hevy_exercise_map && doc.hevy_exercise_map.length > 0) await importHevyMatches(db, userId, doc.hevy_exercise_map, tally);
  return tally.summary();
}
