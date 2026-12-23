import { z } from 'zod';
import { refreshDuplicatesFor } from '../activities/dedupe';
import { reserveSeqStatement, SEQ_FROM_COUNTER } from '../db/seq';
import { decodeRow, SYNC_TABLES, type SyncTableDef } from '../db/sync-tables';
import { GTG_MAX_TEST_INTERVAL } from '../engine/gtg';
import { GTG_MIN_SPACING, GTG_SCHEDULE_MODES } from '../engine/gtg-schedule';
import { isUuid } from '../lib/ids';
import { toJsonColumn } from '../lib/json';
import { toIso } from '../lib/time';
import { isHhMm } from '../lib/zoned';
import { validNotificationsColumn } from '../settings/notifications';
import { isValidPlanDoc, PLAN_KINDS, type PlanKind } from '../shared/plan-docs';
import { ExerciseSettingsRow } from '../shared/exercise-settings';
import { TemplateDoc } from '../shared/template-doc';
import { followupStatement } from '../account/followups';
import { unauthorized } from '../lib/errors';
import { findNaturalKeyConflict, findNaturalKeyConflicts, naturalKeyOf } from './dedupe';
import { dropRacedAnswers, findAnsweredPrompt } from './gtg-prompts';
import { checkPlannedRows, PLAN_KIND_CONTRACT, reconcileAfterPush } from './plans';
import { MAX_PULL, type Rejection, type SyncChange } from './protocol';

/** Extra per-table checks on the decoded wire row. Return a rejection reason, or null when valid. */
const validDoc = (row: Record<string, unknown>) =>
  !('doc' in row) || TemplateDoc.safeParse(row.doc).success ? null : 'invalid_doc';
/**
 * A full ISO-8601 instant: a real date, a time with seconds, and Z or a ±HH:MM offset (what the app sends, and what
 * update_gtg_program accepts). Date() alone would also read '1', a bare date or a local time with no offset.
 */
const IsoInstant = z.string().datetime({ offset: true });
/** A column the row leaves out is fine (the server keeps its value); one that is present must be null or an ISO instant. */
const validIso = (row: Record<string, unknown>, col: string) =>
  !(col in row) || row[col] === null || (IsoInstant.safeParse(row[col]).success && toIso(row[col]) !== null);
/**
 * Notifications §6.3: start_time is null or 'HH:MM'; remind_before_min is null or 0..1440 and needs start_time. An app
 * that sends remind_before_min always sends start_time with it, so a non-null reminder without a start time in the
 * same row is rejected (older builds send neither, which keeps both stored values).
 */
function validPlanTime(row: Record<string, unknown>): string | null {
  if ('start_time' in row && row.start_time !== null && !(typeof row.start_time === 'string' && isHhMm(row.start_time))) {
    return 'invalid_start_time';
  }
  if (!('remind_before_min' in row) || row.remind_before_min === null) return null;
  const m = row.remind_before_min;
  if (typeof m !== 'number' || !Number.isInteger(m) || m < 0 || m > 1440) return 'invalid_reminder';
  return typeof row.start_time === 'string' ? null : 'invalid_reminder';
}
/** Notifications §9.8: schedule_mode and min_spacing_min, when present, are a known mode and 10..240 minutes. */
function validGtgSchedule(row: Record<string, unknown>): string | null {
  if ('schedule_mode' in row && !(GTG_SCHEDULE_MODES as readonly unknown[]).includes(row.schedule_mode)) return 'invalid_schedule_mode';
  if (!('min_spacing_min' in row)) return null;
  const m = row.min_spacing_min;
  return typeof m === 'number' && Number.isInteger(m) && m >= GTG_MIN_SPACING.min && m <= GTG_MIN_SPACING.max
    ? null : 'invalid_min_spacing';
}
/** Max-test reminders: max_test_interval_days, when present, is a whole number of days in 7..60. */
function validGtgMaxTestInterval(row: Record<string, unknown>): string | null {
  if (!('max_test_interval_days' in row)) return null;
  const d = row.max_test_interval_days;
  return typeof d === 'number' && Number.isInteger(d) && d >= GTG_MAX_TEST_INTERVAL.min && d <= GTG_MAX_TEST_INTERVAL.max
    ? null : 'invalid_max_test_interval';
}
/** #31 - next_target rep range: the cable and machine stack steps are above 0 and at most 20 kg, or null (the default). */
function validLoadIncrements(row: Record<string, unknown>): string | null {
  for (const col of ['cable_increment_kg', 'machine_increment_kg']) {
    const v = row[col];
    if (v === undefined || v === null) continue;
    if (typeof v !== 'number' || !Number.isFinite(v) || v <= 0 || v > 20) return 'invalid_load_increment';
  }
  return null;
}
/**
 * Rest days and planned runs §3: kind is one of PLAN_KINDS, match_locked 0/1, activity_id a string, and a doc pushed
 * with its kind must fit that kind. A doc pushed without kind (older builds) is checked against the stored kind by
 * checkPlannedRows. A null kind or match_locked means "not sent" (encode drops them).
 */
function validPlanRow(row: Record<string, unknown>): string | null {
  const kind = row.kind ?? null;
  if (kind !== null && !(PLAN_KINDS as readonly unknown[]).includes(kind)) return 'invalid_kind';
  const locked = row.match_locked ?? null;
  if (locked !== null && ![0, 1, true, false].includes(locked as number | boolean)) return 'invalid_match_locked';
  if ('activity_id' in row && row.activity_id !== null && typeof row.activity_id !== 'string') return 'invalid_activity';
  if (!('doc' in row)) return null;
  // Without a kind, checkPlannedRows checks the doc against the stored kind (strength for a new row).
  const fits = kind === null ? PLAN_KINDS.some((k) => isValidPlanDoc(k, row.doc)) : isValidPlanDoc(kind as PlanKind, row.doc);
  return fits ? null : 'invalid_doc';
}
const ROW_VALIDATORS: Record<string, (row: Record<string, unknown>) => string | null> = {
  routines: validDoc,
  planned_workouts: (row) => validPlanRow(row) ?? validPlanTime(row),
  user_settings: (row) => (!('notifications' in row) || validNotificationsColumn(row.notifications) ? null : 'invalid_notifications')
    ?? validLoadIncrements(row),
  gtg_programs: (row) => validIso(row, 'paused_until') ? validGtgSchedule(row) ?? validGtgMaxTestInterval(row) : 'invalid_paused_until',
  gtg_sets: (row) => validIso(row, 'prompt_at') ? null : 'invalid_prompt_at',
  user_exercise_settings: (row) => ExerciseSettingsRow.safeParse(row).success ? null : 'invalid_exercise_settings',
};

/** ISO-instant columns stored in one canonical form, so natural keys (gtg_sets.prompt_at) compare equal across devices. */
const ISO_COLUMNS: Record<string, readonly string[]> = { gtg_programs: ['paused_until'], gtg_sets: ['prompt_at'] };

interface Candidate {
  table: string;
  def: SyncTableDef;
  id: string;
  updatedAt: string;
  /** Column → D1 value, only for columns present in the incoming row (plus SC columns). */
  values: Map<string, unknown>;
}

type Encoded = { ok: true; candidate: Candidate } | { ok: false; reason: string };

/** A tombstone on a live-only natural-key table (gtg_sets): it holds no key, and frees the one its row held. */
const releasesKey = (c: Candidate) => c.def.naturalKeyLiveOnly === true && typeof c.values.get('deleted_at') === 'string';

function encodeValue(def: SyncTableDef, col: string, v: unknown): { ok: true; value: unknown } | { ok: false } {
  if (def.json.includes(col)) return { ok: true, value: v === null ? null : toJsonColumn(v) };
  if (def.bool.includes(col)) {
    if (v === null) return { ok: true, value: null };
    if (v === true || v === 1) return { ok: true, value: 1 };
    if (v === false || v === 0) return { ok: true, value: 0 };
    return { ok: false };
  }
  if (v === null || typeof v === 'string' || (typeof v === 'number' && Number.isFinite(v))) return { ok: true, value: v };
  if (typeof v === 'boolean') return { ok: true, value: v ? 1 : 0 };
  return { ok: false };
}

function encode(userId: string, change: SyncChange): Encoded {
  const def = SYNC_TABLES[change.table];
  if (!def) return { ok: false, reason: 'unknown_table' };
  const row = change.row;
  const id = row.id;
  if (!isUuid(id)) return { ok: false, reason: 'invalid_id' };
  if (change.table === 'user_settings' && id !== userId) return { ok: false, reason: 'forbidden' };
  const updatedAt = toIso(row.updated_at);
  if (!updatedAt) return { ok: false, reason: 'invalid_updated_at' };
  const createdAt = row.created_at === undefined ? updatedAt : toIso(row.created_at);
  if (!createdAt) return { ok: false, reason: 'invalid_created_at' };

  const validator = ROW_VALIDATORS[change.table];
  const invalid = validator ? validator(row) : null;
  if (invalid) return { ok: false, reason: invalid };

  const values = new Map<string, unknown>();
  for (const col of def.columns) {
    if (!Object.hasOwn(row, col)) continue;
    const raw = ISO_COLUMNS[change.table]?.includes(col) && row[col] !== null ? toIso(row[col]) : row[col];
    const enc = encodeValue(def, col, raw);
    if (!enc.ok) return { ok: false, reason: `invalid_value:${col}` };
    values.set(col, enc.value);
  }
  // Notifications §6.3: a reminder needs a start time. A row that clears start_time without sending
  // remind_before_min would otherwise keep the stored reminder (omitted columns are preserved) on an untimed plan.
  if (change.table === 'planned_workouts' && values.get('start_time') === null && !values.has('remind_before_min')) {
    values.set('remind_before_min', null);
  }
  // A NOT NULL column with a default (def.defaults): a null from a build that does not model it yet keeps the stored value.
  for (const col of Object.keys(def.defaults ?? {})) if (values.get(col) === null) values.delete(col);
  values.set('user_id', userId);
  values.set('created_at', createdAt);
  values.set('updated_at', updatedAt);
  if (Object.hasOwn(row, 'deleted_at')) {
    if (row.deleted_at === null) values.set('deleted_at', null);
    else {
      const deletedAt = toIso(row.deleted_at);
      if (!deletedAt) return { ok: false, reason: 'invalid_deleted_at' };
      values.set('deleted_at', deletedAt);
    }
  }
  return { ok: true, candidate: { table: change.table, def, id, updatedAt, values } };
}

/** The stored owner and updated_at of each id, in one query (the ids travel as one JSON parameter). */
async function loadExisting(
  db: D1Database,
  table: string,
  ids: string[],
): Promise<Map<string, { user_id: string | null; updated_at: string }>> {
  const { results } = await db
    .prepare(`SELECT id, user_id, updated_at FROM ${table} WHERE id IN (SELECT value FROM json_each(?))`)
    .bind(JSON.stringify(ids))
    .all<{ id: string; user_id: string | null; updated_at: string }>();
  return new Map(results.map((r) => [r.id, { user_id: r.user_id, updated_at: r.updated_at }]));
}

/**
 * Per-user unique indexes on synced columns that are not natural keys (migrations: idx_workouts_external). The sync
 * push leaves them to the write (a clash fails the batch and the row-by-row retry reports it); an import checks them
 * up front in one query per column, so a file full of clashes never reaches the retry.
 */
const UNIQUE_COLUMNS: Record<string, readonly string[]> = { workouts: ['external_ref'] };

/** Import: row id → `duplicate:` reason for rows whose unique column value another row of the user already holds. */
async function findUniqueClashes(db: D1Database, userId: string, table: string, list: Candidate[]): Promise<Map<string, string>> {
  const out = new Map<string, string>();
  for (const col of UNIQUE_COLUMNS[table] ?? []) {
    const values = [...new Set(list.map((c) => c.values.get(col)).filter((v) => v !== undefined && v !== null))];
    if (values.length === 0) continue;
    const { results } = await db
      .prepare(`SELECT id, ${col} AS k FROM ${table} WHERE user_id = ? AND ${col} IN (SELECT value FROM json_each(?))`)
      .bind(userId, JSON.stringify(values))
      .all<{ id: string; k: unknown }>();
    const owner = new Map(results.map((r) => [r.k, r.id]));
    for (const c of list) {
      const v = c.values.get(col);
      if (v === undefined || v === null) continue;
      const other = owner.get(v);
      if (other !== undefined && other !== c.id) out.set(c.id, `duplicate: ${col} already used by ${other}`);
      // Two rows of the file with one value: the first keeps it.
      else if (other === undefined) owner.set(v, c.id);
    }
  }
  return out;
}

/**
 * INSERT for new rows, UPDATE for existing ones. (An UPSERT would not do: SQLite checks NOT NULL on the
 * proposed insert row before conflict resolution, so a partial row could never update an existing one.)
 */
function writeStatement(db: D1Database, c: Candidate, exists: boolean, userId: string, fromEnd: number): D1PreparedStatement {
  if (exists) {
    const cols = [...c.values.keys()].filter((col) => col !== 'id' && col !== 'user_id' && col !== 'created_at');
    const params = cols.map((col) => c.values.get(col));
    const sets = [...cols.map((col) => `${col} = ?`), `server_seq = ${SEQ_FROM_COUNTER}`];
    const sql = `UPDATE ${c.table} SET ${sets.join(', ')} WHERE id = ? AND user_id = ?`;
    return db.prepare(sql).bind(...params, userId, fromEnd, c.id, c.values.get('user_id'));
  }
  const cols = [...c.values.keys()];
  const sql = `INSERT INTO ${c.table} (${[...cols, 'server_seq'].join(', ')}) VALUES (${[...cols.map(() => '?'), SEQ_FROM_COUNTER].join(', ')})`;
  return db.prepare(sql).bind(...c.values.values(), userId, fromEnd);
}

export interface ApplyOptions {
  /** The client's sync contract version (SyncRequest.contract, absent = 3). */
  contract?: number;
  /** Also skip a row whose updated_at equals the stored one, so importing the same file again writes nothing. */
  skipNotNewer?: boolean;
  /**
   * `import` (account import, account/import.ts) keeps every rule of the sync push but spends a bounded number of D1
   * queries however the rows look, so one part of a big file stays inside a Worker invocation's query and CPU limits:
   * - no GTG prompt race checks (findAnsweredPrompt before the write, dropRacedAnswers after it): an export is one
   *   account's consistent state, and the prompt natural key is still checked (in bulk, like every natural key);
   * - unique columns (UNIQUE_COLUMNS) are checked up front in bulk, and the row-by-row retry after a failed batch
   *   stops after IMPORT_RETRY_ROWS rows;
   * - the activity duplicate rule and run matching do not run per push: the time range the written rows cover is
   *   recorded in the same transaction (account/followups.ts) and worked through later in bounded steps;
   * - an id held by a global reference row (user_id NULL) is rejected as `forbidden_reference`, not `forbidden`.
   */
  mode?: 'sync' | 'import';
}

/** Import: rows retried one by one after a failed batch, at most (each retry is one D1 query). */
export const IMPORT_RETRY_ROWS = 10;

/**
 * Applies pushed rows with last-writer-wins on updated_at (contracts §5 rules 1–5).
 * Rows that lose LWW are skipped silently; rows that break a rule are returned in `rejected`.
 */
export async function applyChanges(
  db: D1Database,
  userId: string,
  changes: SyncChange[],
  opts: ApplyOptions = {},
): Promise<{ applied: number; rejected: Rejection[] }> {
  const importing = opts.mode === 'import';
  const rejected: Rejection[] = [];
  // Last occurrence of the same (table, id) in one request wins, unless an earlier one is newer.
  const byKey = new Map<string, Candidate>();
  for (const change of changes) {
    const enc = encode(userId, change);
    if (!enc.ok) {
      rejected.push({ table: change.table, id: String(change.row.id ?? ''), reason: enc.reason });
      continue;
    }
    const key = `${enc.candidate.table}\u0000${enc.candidate.id}`;
    const prev = byKey.get(key);
    if (!prev || enc.candidate.updatedAt >= prev.updatedAt) byKey.set(key, enc.candidate);
  }

  const accepted: { c: Candidate; exists: boolean }[] = [];
  const byTable = new Map<string, Candidate[]>();
  for (const c of byKey.values()) byTable.set(c.table, [...(byTable.get(c.table) ?? []), c]);
  // Plans go last: a plan may link to an activity pushed with it (rest days and planned runs §6).
  const tables = [...byTable].sort(([a], [b]) => Number(a === 'planned_workouts') - Number(b === 'planned_workouts'));
  for (const [table, list] of tables) {
    const existing = await loadExisting(db, table, list.map((c) => c.id));
    // Tombstones in this push that win LWW release their row's key and prompt: a set the user deleted offline must not
    // block the set logged in its place. They are written before the other rows (below), so the unique index agrees.
    const released = new Set(list.filter((c) => {
      const cur = existing.get(c.id);
      return releasesKey(c) && (!cur || (cur.user_id === userId && c.updatedAt >= cur.updated_at));
    }).map((c) => c.id));
    // Natural keys (contracts §5 rule 3a): owners already in D1 (one bulk lookup) and keys claimed earlier in this push.
    const def = list[0]!.def;
    const keyed = def.naturalKey ? list.map((c) => ({ ...Object.fromEntries(c.values), id: c.id })) : [];
    const stored = await findNaturalKeyConflicts(db, table, def, userId, keyed, released);
    // Rest days and planned runs §3.4, §6: kind, doc, variant_group, activity_id and rest exclusivity, checked against
    // the stored rows and the activities this push writes.
    const planIssues = table === 'planned_workouts'
      ? await checkPlannedRows(db, userId, list, {
        contract: opts.contract ?? 3,
        activities: accepted.filter((a) => a.c.table === 'activities').map((a) => a.c),
      })
      : new Map<string, string>();
    const clashes = importing ? await findUniqueClashes(db, userId, table, list) : new Map<string, string>();
    const claimed = new Map<string, string>();
    for (const c of list) {
      const cur = existing.get(c.id);
      if (cur && cur.user_id !== userId) {
        rejected.push({ table, id: c.id, reason: importing && cur.user_id === null ? 'forbidden_reference' : 'forbidden' });
        continue;
      }
      // A tombstone holds no natural key on a live-only table, so it is neither checked nor claimed.
      if (c.def.naturalKey && !releasesKey(c)) {
        const key = naturalKeyOf(c.def, Object.fromEntries(c.values));
        const duplicateOf = (key !== null ? claimed.get(key) : undefined) ?? stored.get(c.id);
        if (duplicateOf) {
          rejected.push({ table, id: c.id, reason: `duplicate: ${c.def.naturalKey.join(',')} already used by ${duplicateOf}` });
          continue;
        }
        if (key !== null) claimed.set(key, c.id);
      }
      // Notifications §9.3: a new answer to a prompt that another set already answered (adaptive schedules can show
      // two devices different prompts for one slot until they sync). Not on import (see ApplyOptions).
      if (table === 'gtg_sets' && !cur && !importing) {
        const answeredBy = await findAnsweredPrompt(db, userId, c.id, c.values, { ignore: released });
        if (answeredBy) {
          rejected.push({ table, id: c.id, reason: `duplicate: prompt already answered by ${answeredBy}` });
          continue;
        }
      }
      // Older than the server copy: the pull returns the newer row.
      if (cur && (c.updatedAt < cur.updated_at || (opts.skipNotNewer === true && c.updatedAt === cur.updated_at))) continue;
      const issue = planIssues.get(c.id) ?? clashes.get(c.id);
      if (issue) {
        rejected.push({ table, id: c.id, reason: issue });
        continue;
      }
      accepted.push({ c, exists: cur !== undefined });
    }
  }
  if (accepted.length === 0) return { applied: 0, rejected };
  // Key-releasing tombstones first (a stable sort keeps the rest in push order), so a live row taking the freed key is
  // inserted after the old owner left the partial unique index.
  accepted.sort((a, b) => Number(releasesKey(b.c)) - Number(releasesKey(a.c)));

  // Seqs are reserved inside the same transaction as the writes (see db/seq.ts).
  const n = accepted.length;
  const statements = accepted.map((a, i) => writeStatement(db, a.c, a.exists, userId, n - 1 - i));
  const followup = importing ? followupStatement(db, userId, accepted.map((a) => a.c)) : null;
  let written: Candidate[];
  try {
    await db.batch([reserveSeqStatement(db, userId, n), ...statements, ...(followup ? [followup] : [])]);
    written = accepted.map((a) => a.c);
  } catch {
    // The account was deleted while this request ran: the seq reservation wrote nothing (db/seq.ts), so every
    // statement would fail the same way. Stop here instead of retrying each row.
    if (!(await db.prepare('SELECT 1 AS live FROM users WHERE id = ?').bind(userId).first())) throw unauthorized('Account deleted');
    // One bad row (e.g. a NOT NULL column missing on insert) aborts the whole batch. Retry row by row so the good
    // rows land and the bad ones are reported. An import retries at most IMPORT_RETRY_ROWS rows (one query each)
    // and reports the rest as not written; importing the file again retries them.
    written = [];
    const retries = importing ? Math.min(n, IMPORT_RETRY_ROWS) : n;
    for (let i = 0; i < n; i++) {
      const { c, exists } = accepted[i]!;
      if (i >= retries) {
        rejected.push({ table: c.table, id: c.id, reason: 'not_written' });
        continue;
      }
      try {
        await db.batch([reserveSeqStatement(db, userId, 1), writeStatement(db, c, exists, userId, 0)]);
        written.push(c);
      } catch (err) {
        const message = err instanceof Error ? err.message : String(err);
        const duplicate = /UNIQUE constraint failed/i.test(message) ? await uniqueDuplicateReason(db, c, userId) : null;
        rejected.push({ table: c.table, id: c.id, reason: duplicate ?? `constraint: ${message}` });
      }
    }
    if (followup && written.length > 0) await followup.run();
  }
  if (importing) return { applied: written.length, rejected };
  const inserted = new Set(accepted.filter((a) => !a.exists).map((a) => a.c.id));
  const raced = await dropRacedGtgAnswers(db, userId, written.filter((c) => c.table === 'gtg_sets' && inserted.has(c.id)));
  for (const r of raced) rejected.push({ table: 'gtg_sets', id: r.id, reason: `duplicate: prompt already answered by ${r.answeredBy}` });
  await refreshActivityDuplicates(db, userId, written);
  await reconcileAfterPush(db, userId, written);
  return { applied: written.length - raced.length, rejected };
}

/**
 * Notifications §9.3: re-checks new GTG answers after the write (see dropRacedAnswers). The rows are already
 * committed, so a failure is logged and does not fail the push; at worst a raced double answer stays, as before.
 */
async function dropRacedGtgAnswers(db: D1Database, userId: string, inserted: Candidate[]): Promise<{ id: string; answeredBy: string }[]> {
  if (inserted.length === 0) return [];
  try {
    return await dropRacedAnswers(db, userId, inserted);
  } catch (err) {
    console.error('gtg prompt re-check failed', err);
    return [];
  }
}

/**
 * Contracts §5 rule 3a under a race: a unique natural-key index (gtg_sets.prompt_at, activities.hk_uuid) can still
 * fail the write when another push claimed the key after this push's lookup, or when a partial row left a key column
 * out. Report that as the same `duplicate:` rejection the lookup gives, so clients drop their copy as usual.
 */
async function uniqueDuplicateReason(db: D1Database, c: Candidate, userId: string): Promise<string | null> {
  const key = c.def.naturalKey;
  if (!key || key.length === 0) return null;
  const row: Record<string, unknown> = { ...Object.fromEntries(c.values), id: c.id };
  if (key.some((col) => row[col] === undefined)) {
    const stored = await db.prepare(`SELECT ${key.join(', ')} FROM ${c.table} WHERE id = ? AND user_id = ?`)
      .bind(c.id, userId).first<Record<string, unknown>>();
    for (const col of key) if (row[col] === undefined) row[col] = stored?.[col];
  }
  const other = await findNaturalKeyConflict(db, c.table, c.def, userId, row);
  return other ? `duplicate: ${key.join(',')} already used by ${other}` : null;
}

/**
 * v1.1 §2: re-applies the cross-source duplicate rule around pushed activities and workouts, before the pull, so the
 * same response carries any duplicate_of change. A failure is logged and does not fail the push: the next change in
 * that time range evaluates the rule again.
 */
async function refreshActivityDuplicates(db: D1Database, userId: string, written: Candidate[]): Promise<void> {
  const activityIds = written.filter((c) => c.table === 'activities').map((c) => c.id);
  const workoutIds = written.filter((c) => c.table === 'workouts').map((c) => c.id);
  if (activityIds.length === 0 && workoutIds.length === 0) return;
  try {
    await refreshDuplicatesFor(db, userId, { activityIds, workoutIds });
  } catch (err) {
    console.error('activity duplicate refresh failed', err);
  }
}

/** Which rows of a synced table `readRowsPage` returns. */
export interface RowsPage {
  /** Rows with server_seq above this. */
  after: number;
  limit: number;
  /** And at most this (a snapshot bound: a row rewritten after it moves past it and is left out). */
  through?: number;
  /** Live rows only (no tombstones). */
  liveOnly?: boolean;
  /** The column list to read; default `*`. Names from the SYNC_TABLES registry only, never from a request. */
  columns?: string;
}

/**
 * One page of the user's rows of a synced table, oldest write first, read on its (user_id, server_seq) index: the
 * sync pull and the account export (account/export.ts) page through a table with it.
 */
export async function readRowsPage(db: D1Database, table: string, userId: string, page: RowsPage): Promise<Record<string, unknown>[]> {
  const through = page.through === undefined ? '' : ' AND server_seq <= ?';
  const live = page.liveOnly ? ' AND deleted_at IS NULL' : '';
  const { results } = await db
    .prepare(`SELECT ${page.columns ?? '*'} FROM ${table} WHERE user_id = ? AND server_seq > ?${through}${live} ORDER BY server_seq LIMIT ?`)
    .bind(userId, page.after, ...(page.through === undefined ? [] : [page.through]), page.limit)
    .all<Record<string, unknown>>();
  return results;
}

/**
 * Returns the user's rows with server_seq > cursor across all synced tables, oldest first. `contract` is the client's
 * sync contract version (SyncRequest.contract, absent = 3): below PLAN_KIND_CONTRACT, run and rest plans are left out,
 * since those builds decode every plan doc as a TemplateDoc. The cursor still moves past them.
 */
export async function pullChanges(
  db: D1Database,
  userId: string,
  cursor: number,
  limit: number = MAX_PULL,
  contract: number = 3,
): Promise<{ cursor: number; has_more: boolean; changes: SyncChange[] }> {
  // The first limit + 1 rows found so far, in seq order. Once there are that many, the last one's seq bounds the reads of
  // the remaining tables, and only the page's own rows are decoded: every row read or decoded costs Worker CPU.
  let first: { seq: number; table: string; def: SyncTableDef; raw: Record<string, unknown> }[] = [];
  for (const [table, def] of Object.entries(SYNC_TABLES)) {
    const through = first.length > limit ? first[limit]!.seq : undefined;
    const results = await readRowsPage(db, table, userId, { after: cursor, limit: limit + 1, through });
    if (results.length === 0) continue;
    for (const raw of results) first.push({ seq: raw.server_seq as number, table, def, raw });
    first = first.sort((a, b) => a.seq - b.seq).slice(0, limit + 1);
  }
  const page = first.slice(0, limit).map((r) => ({ seq: r.seq, change: { table: r.table, row: decodeRow(r.def, r.raw) } }));
  return {
    cursor: page.length > 0 ? page[page.length - 1]!.seq : cursor,
    has_more: first.length > limit,
    changes: page
      .map((p) => p.change)
      .filter((c) => contract >= PLAN_KIND_CONTRACT || c.table !== 'planned_workouts' || (c.row.kind ?? 'strength') === 'strength'),
  };
}
