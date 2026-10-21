import { z } from 'zod';
import { decodeRow, SYNC_TABLES } from '../db/sync-tables';
import { ApiError, badRequest } from '../lib/errors';
import { nowIso, toIso } from '../lib/time';
import { PLAN_KIND_CONTRACT } from '../sync/plans';
import { MAX_PUSH, type SyncChange } from '../sync/protocol';
import { applyChanges } from '../sync/service';
import { CoachTask, Limitation, WeeklySlot } from '../shared/coach';
import {
  COACH_SECTION_COLUMNS, COACH_SECTIONS, type CoachSection, documentColumns, EXPORT_FORMAT, EXPORT_ONLY_SECTIONS,
  EXPORT_VERSION, HEADER_KEYS, MAX_IMPORT_ROWS, ROW_SECTIONS, type RowSection, SECTION_PART_ROWS,
} from './format';

/** At most this many per-row errors are listed in the summary (the counts are always complete). */
export const MAX_REPORTED_ERRORS = 100;

/** Every row needs a string id and updated_at; the per-table rules (UUID ids, docs, enums…) are the sync push's. */
const Row = z.looseObject({ id: z.string().min(1).max(100), updated_at: z.string().min(1).max(64) });
const Settings = z.looseObject({ updated_at: z.string().min(1).max(64).optional() });
const HevyMatch = z.object({ hevy_name: z.string().min(1).max(200), exercise_id: z.string().min(1).max(200) });

/**
 * A strict object: a top-level key this version does not define is refused (400) rather than skipped, so a typo or a
 * hand-edited file never loses a section silently. The app refuses such a file before sending it.
 */
export const ImportDocument = z.strictObject({
  format: z.literal(EXPORT_FORMAT),
  version: z.literal(EXPORT_VERSION),
  exported_at: z.string().optional(),
  user: z.unknown().optional(),
  settings: Settings.nullable().optional(),
  ...(Object.fromEntries(ROW_SECTIONS.map((s) => [s, z.array(Row).optional()])) as Record<RowSection, z.ZodOptional<z.ZodArray<typeof Row>>>),
  hevy_exercise_map: z.array(HevyMatch).optional(),
  ...(Object.fromEntries(COACH_SECTIONS.map((s) => [s, z.array(Row).optional()])) as Record<CoachSection, z.ZodOptional<z.ZodArray<typeof Row>>>),
});
export type ImportDocument = z.infer<typeof ImportDocument>;

const KNOWN_KEYS: ReadonlySet<string> = new Set([...HEADER_KEYS, ...ROW_SECTIONS, 'hevy_exercise_map', ...COACH_SECTIONS]);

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
  /**
   * True when this part left work for later (duplicate rule, run matching): the app then calls
   * POST /v1/account/import/finish after the last part (account/followups.ts). The cron finishes it otherwise.
   */
  followups: boolean;
}

/** 400 for anything that is not an Eddy export this server reads; the version gets its own code; 413 over the limits. */
export function parseImportDocument(raw: unknown): ImportDocument {
  if (raw && typeof raw === 'object' && (raw as { format?: unknown }).format === EXPORT_FORMAT) {
    const version = (raw as { version?: unknown }).version;
    if (version !== EXPORT_VERSION) {
      throw new ApiError(400, 'unsupported_version', `This server reads ${EXPORT_FORMAT} version ${EXPORT_VERSION}, not ${JSON.stringify(version ?? null)}`);
    }
    const unknown = Object.keys(raw).filter((k) => !KNOWN_KEYS.has(k));
    if (unknown.length > 0) throw badRequest(`Unknown sections in an ${EXPORT_FORMAT} v${EXPORT_VERSION} file: ${unknown.slice(0, 10).join(', ')}`);
  }
  const parsed = ImportDocument.safeParse(raw);
  if (!parsed.success) throw badRequest('Not an Eddy export file', parsed.error.issues.slice(0, 20));
  const doc = parsed.data;
  const rows = ROW_SECTIONS.reduce((n, s) => n + (doc[s]?.length ?? 0), 0)
    + COACH_SECTIONS.reduce((n, s) => n + (doc[s]?.length ?? 0), 0)
    + (doc.hevy_exercise_map?.length ?? 0) + (doc.settings ? 1 : 0);
  if (rows > MAX_IMPORT_ROWS) {
    throw new ApiError(413, 'too_large', `At most ${MAX_IMPORT_ROWS} rows per import request (this one has ${rows}); send the file in parts`);
  }
  for (const [section, limit] of Object.entries(SECTION_PART_ROWS)) {
    const n = (doc as unknown as Record<string, unknown[] | undefined>)[section]?.length ?? 0;
    if (n > limit) throw new ApiError(413, 'too_large', `At most ${limit} ${section} rows per import request (this one has ${n}); send the file in parts`);
  }
  return doc;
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
  if (reason === 'forbidden') return 'id_used_by_another_account';
  if (reason === 'forbidden_reference') return 'id_used_by_reference_data';
  return reason;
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
  followups = false;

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
    return {
      sections: this.sections, totals, errors: this.errors, errors_truncated: this.rejectedTotal > this.errors.length,
      followups: this.followups,
    };
  }
}

/** Sections whose writes leave followups (account/followups.ts followupStatement). */
const FOLLOWUP_SECTIONS: ReadonlySet<string> = new Set(['activities', 'workouts', 'planned_workouts']);

/** Pushes one section through the sync service in import mode (MAX_PUSH rows per call) and counts the outcome. */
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
    const { applied, rejected } = await applyChanges(db, userId, changes, { contract: PLAN_KIND_CONTRACT, skipNotNewer: true, mode: 'import' });
    counts.applied += applied;
    if (applied > 0 && FOLLOWUP_SECTIONS.has(section)) tally.followups = true;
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
  const { applied, rejected } = await applyChanges(db, userId, [{ table: 'user_settings', row }], { contract: PLAN_KIND_CONTRACT, mode: 'import' });
  counts.applied += applied;
  for (const r of rejected) tally.reject('settings', 'settings', importReason(r.reason));
  counts.skipped += 1 - applied - rejected.length;
}

/**
 * Hevy name matches the account does not have yet; a name already matched keeps the account's match. A match must
 * name an exercise the account can see: a reference exercise or one of its own custom exercises (imported earlier in
 * this file: the section comes last). Two D1 queries whatever the number of rows: the exercise lookup and one INSERT
 * that reads the matches from a JSON parameter.
 */
async function importHevyMatches(db: D1Database, userId: string, rows: { hevy_name: string; exercise_id: string }[], tally: Tally): Promise<void> {
  const counts = tally.counts('hevy_exercise_map');
  counts.received += rows.length;
  const { results } = await db
    .prepare(`SELECT id FROM exercises WHERE id IN (SELECT value FROM json_each(?))
               AND (user_id IS NULL OR user_id = ?) AND deleted_at IS NULL`)
    .bind(JSON.stringify([...new Set(rows.map((r) => r.exercise_id))]), userId)
    .all<{ id: string }>();
  const visible = new Set(results.map((r) => r.id));
  const valid = rows.filter((r) => {
    if (visible.has(r.exercise_id)) return true;
    tally.reject('hevy_exercise_map', r.hevy_name, 'unknown_exercise');
    return false;
  });
  if (valid.length === 0) return;
  // `WHERE true` lets SQLite parse the upsert after INSERT … SELECT.
  const written = await db
    .prepare(`INSERT INTO hevy_exercise_map (user_id, hevy_name, exercise_id)
              SELECT ?, json_extract(value, '$.hevy_name'), json_extract(value, '$.exercise_id') FROM json_each(?) WHERE true
              ON CONFLICT(user_id, hevy_name) DO NOTHING`)
    .bind(userId, JSON.stringify(valid))
    .run();
  const n = written.meta.changes ?? 0;
  counts.applied += n;
  counts.skipped += valid.length - n;
}

const text = (v: unknown) => (typeof v === 'string' ? v : null);

/** One coach record's check and its D1 values (JSON columns as text), or the reason it is refused. */
function coachValues(section: CoachSection, row: Record<string, unknown>): { values: unknown[] } | { reason: string } {
  const json = (v: unknown) => (v === null || v === undefined ? null : JSON.stringify(v));
  if (section === 'weekly_schedule_slots') {
    const slot = WeeklySlot.safeParse(row);
    const weekday = row.weekday;
    const sort = row.sort ?? 0;
    if (!slot.success || typeof weekday !== 'number' || !Number.isInteger(weekday) || weekday < 1 || weekday > 7
      || typeof sort !== 'number' || !Number.isInteger(sort)) return { reason: 'invalid_slot' };
    const s = slot.data;
    return { values: [weekday, s.kind, s.routine_id ?? null, json(s.run), s.start_time ?? null, s.note ?? null, sort] };
  }
  if (section === 'limitations') {
    const lim = Limitation.safeParse(row);
    if (!lim.success) return { reason: 'invalid_limitation' };
    const l = lim.data;
    return { values: [l.area, JSON.stringify(l.muscle_ids), JSON.stringify(l.exercise_ids), l.status, l.rule, l.started_on, l.resolved_on ?? null] };
  }
  const task = CoachTask.safeParse(row);
  if (!task.success) return { reason: 'invalid_coach_task' };
  const t = task.data;
  return { values: [t.title, t.due_on ?? null, t.condition ?? null, t.status, t.outcome ?? null, text(row.done_at)] };
}

/**
 * The coach's records: a row is new, newer than the account's copy (replaced), or no newer (skipped). An id that
 * belongs to another account is refused and never touched. These tables are not synced, so there are no server_seqs.
 */
async function importCoachSection(db: D1Database, userId: string, section: CoachSection, rows: Record<string, unknown>[], tally: Tally): Promise<void> {
  const counts = tally.counts(section);
  counts.received += rows.length;
  const { results } = await db
    .prepare(`SELECT id, user_id, updated_at FROM ${section} WHERE id IN (SELECT value FROM json_each(?))`)
    .bind(JSON.stringify(rows.map((r) => String(r.id))))
    .all<{ id: string; user_id: string; updated_at: string }>();
  const existing = new Map(results.map((r) => [r.id, r]));
  const cols = COACH_SECTION_COLUMNS[section].columns.filter((c) => c !== 'id' && c !== 'created_at' && c !== 'updated_at' && c !== 'user_id');
  const sql = `INSERT INTO ${section} (id, user_id, ${cols.join(', ')}, created_at, updated_at) VALUES (${Array.from({ length: cols.length + 4 }, () => '?').join(', ')}) ` +
    `ON CONFLICT(id) DO UPDATE SET ${[...cols, 'updated_at'].map((c) => `${c} = excluded.${c}`).join(', ')} WHERE ${section}.user_id = excluded.user_id AND ${section}.updated_at < excluded.updated_at`;
  const statements: D1PreparedStatement[] = [];
  const seen = new Set<string>();
  for (const row of rows) {
    const id = String(row.id);
    const owner = existing.get(id);
    if (owner && owner.user_id !== userId) { tally.reject(section, id, 'id_used_by_another_account'); continue; }
    const checked = coachValues(section, row);
    if ('reason' in checked) { tally.reject(section, id, checked.reason); continue; }
    const updatedAt = toIso(row.updated_at);
    if (updatedAt === null) { tally.reject(section, id, 'invalid_updated_at'); continue; }
    if ((owner && owner.updated_at >= updatedAt) || seen.has(id)) { counts.skipped++; continue; }
    seen.add(id);
    const createdAt = toIso(row.created_at) ?? updatedAt;
    statements.push(db.prepare(sql).bind(id, userId, ...checked.values, createdAt, updatedAt));
  }
  if (statements.length > 0) await db.batch(statements);
  counts.applied += statements.length;
}

/**
 * Merges an export document into the signed-in account (docs/export-format.md "Import"). Rows go through the sync
 * push (contracts §5) in its import mode: its validation, last-writer-wins on updated_at (ties skipped, so a second
 * import of the same file writes nothing), ownership (a row whose id belongs to another account or to the reference
 * library is rejected, never touched or renamed), and fresh server_seqs, so every device pulls the imported rows on
 * its next sync. requireUser has already checked the account; a deletion racing the import fails its writes (db/seq.ts).
 */
export async function importDocument(db: D1Database, userId: string, doc: ImportDocument): Promise<ImportSummary> {
  const tally = new Tally();
  if (doc.settings) await importSettings(db, userId, doc.settings, tally);
  for (const section of ROW_SECTIONS) {
    const rows = doc[section];
    if (rows && rows.length > 0) await importSection(db, userId, section, rows, tally);
  }
  if (doc.hevy_exercise_map && doc.hevy_exercise_map.length > 0) await importHevyMatches(db, userId, doc.hevy_exercise_map, tally);
  for (const section of COACH_SECTIONS) {
    const rows = doc[section];
    if (rows && rows.length > 0) await importCoachSection(db, userId, section, rows, tally);
  }
  return tally.summary();
}
