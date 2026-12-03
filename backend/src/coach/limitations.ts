import { loadCatalog } from '../exercises/catalog';
import { assertKnownExercises } from '../exercises/resolve';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { Limitation, type StoredLimitation } from '../shared/coach';
import { todayLocal } from './today';

/**
 * Limitations (#40 - Limitations and coach tasks): what the athlete is working around, as data. An `active` one makes
 * plan validation warn (`limitation`, engine/limitation-rule.ts) for its exercises and muscles; `watch` only shows in
 * training state. Table `limitations` (migration 0030; server-only).
 */

interface Row {
  id: string; area: string; muscle_ids: string; exercise_ids: string; status: StoredLimitation['status'];
  rule: string; started_on: string; resolved_on: string | null;
}

const COLUMNS = 'id, area, muscle_ids, exercise_ids, status, rule, started_on, resolved_on';

/** What upsert_limitation takes: an omitted field keeps the stored value (a create needs area, status and rule). */
export interface LimitationInput {
  id?: string;
  area?: string;
  muscle_ids?: string[];
  exercise_ids?: string[];
  status?: StoredLimitation['status'];
  rule?: string;
  started_on?: string;
  resolved_on?: string | null;
}

const badRequest = (message: string) => new ApiError(400, 'bad_request', message);
const notFound = (id: string) => new ApiError(404, 'not_found', `limitation '${id}' not found; get_training_state lists the limitations`);

const toStored = (r: Row): StoredLimitation => ({
  id: r.id, area: r.area, muscle_ids: JSON.parse(r.muscle_ids) as string[], exercise_ids: JSON.parse(r.exercise_ids) as string[],
  status: r.status, rule: r.rule, started_on: r.started_on, resolved_on: r.resolved_on,
});

async function findOwn(db: D1Database, userId: string, id: string): Promise<StoredLimitation | null> {
  const row = await db.prepare(`SELECT ${COLUMNS} FROM limitations WHERE id = ? AND user_id = ?`).bind(id, userId).first<Row>();
  return row ? toStored(row) : null;
}

/** The athlete's limitations: `watch` and `active` ones, plus `resolved` when asked. Active first, then by start. */
export async function listLimitations(db: D1Database, userId: string, opts: { includeResolved: boolean }): Promise<StoredLimitation[]> {
  const { results } = await db
    .prepare(`SELECT ${COLUMNS} FROM limitations WHERE user_id = ?${opts.includeResolved ? '' : " AND status <> 'resolved'"}
              ORDER BY CASE status WHEN 'active' THEN 0 WHEN 'watch' THEN 1 ELSE 2 END, started_on, created_at, id`)
    .bind(userId)
    .all<Row>();
  return results.map(toStored);
}

/**
 * Creates a limitation, or changes the one `input.id` names (only the fields passed change). The merged record must fit
 * the limits of `Limitation`; muscle and exercise ids must exist. `started_on` defaults to today, and `resolved_on` to
 * today when the status becomes `resolved` (it is cleared for any other status). A `resolved_on` before `started_on` is
 * refused (400).
 */
export async function upsertLimitation(db: D1Database, userId: string, input: LimitationInput, now: number): Promise<StoredLimitation> {
  const current = input.id !== undefined ? await findOwn(db, userId, input.id) : null;
  if (input.id !== undefined && !current) throw notFound(input.id);
  const today = await todayLocal(db, userId, now);
  const status = input.status ?? current?.status;
  const merged = {
    area: input.area ?? current?.area,
    muscle_ids: input.muscle_ids ?? current?.muscle_ids ?? [],
    exercise_ids: input.exercise_ids ?? current?.exercise_ids ?? [],
    status,
    rule: input.rule ?? current?.rule,
    started_on: input.started_on ?? current?.started_on ?? today,
    resolved_on: status === 'resolved' ? (input.resolved_on ?? current?.resolved_on ?? today) : null,
  };
  const parsed = Limitation.safeParse(merged);
  if (!parsed.success) {
    throw badRequest(`invalid limitation: ${parsed.error.issues.map((i) => `${i.path.join('.') || '(root)'}: ${i.message}`).join('; ')}`);
  }
  const l = parsed.data;
  if (l.resolved_on && l.resolved_on < l.started_on) {
    throw badRequest(`resolved_on (${l.resolved_on}) is before started_on (${l.started_on}); a limitation cannot end before it began`);
  }

  if (l.muscle_ids.length > 0) {
    const known = new Set((await db.prepare('SELECT id FROM muscles').all<{ id: string }>()).results.map((r) => r.id));
    const unknown = l.muscle_ids.filter((m) => !known.has(m));
    if (unknown.length > 0) throw badRequest(`unknown muscle_ids: ${unknown.join(', ')}; get_muscle_params lists the muscle ids`);
  }
  if (l.exercise_ids.length > 0) assertKnownExercises(l.exercise_ids, await loadCatalog(db, userId));

  const at = new Date(now).toISOString();
  const id = current?.id ?? uuidv7(now);
  if (current) {
    await db
      .prepare(`UPDATE limitations SET area = ?, muscle_ids = ?, exercise_ids = ?, status = ?, rule = ?, started_on = ?, resolved_on = ?, updated_at = ?
                WHERE id = ? AND user_id = ?`)
      .bind(l.area, JSON.stringify(l.muscle_ids), JSON.stringify(l.exercise_ids), l.status, l.rule, l.started_on, l.resolved_on ?? null, at, id, userId)
      .run();
  } else {
    await db
      .prepare(`INSERT INTO limitations (id, user_id, area, muscle_ids, exercise_ids, status, rule, started_on, resolved_on, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`)
      .bind(id, userId, l.area, JSON.stringify(l.muscle_ids), JSON.stringify(l.exercise_ids), l.status, l.rule, l.started_on, l.resolved_on ?? null, at, at)
      .run();
  }
  return { id, area: l.area, muscle_ids: l.muscle_ids, exercise_ids: l.exercise_ids, status: l.status, rule: l.rule, started_on: l.started_on, resolved_on: l.resolved_on ?? null };
}

/** Deletes a limitation of this account (404 when it is not found). */
export async function deleteLimitation(db: D1Database, userId: string, id: string): Promise<void> {
  const res = await db.prepare('DELETE FROM limitations WHERE id = ? AND user_id = ?').bind(id, userId).run();
  if ((res.meta.changes ?? 0) === 0) throw notFound(id);
}

/** A limitation not updated for this many days is due a check-in (the app asks how it is going). */
export const CHECK_IN_AFTER_DAYS = 7;

/** The limitations that are not resolved, each with `check_in_due`: last updated at least CHECK_IN_AFTER_DAYS ago. */
export async function listLimitationsWithCheckIn(
  db: D1Database, userId: string, now: number,
): Promise<(StoredLimitation & { check_in_due: boolean })[]> {
  const [limitations, { results }] = await Promise.all([
    listLimitations(db, userId, { includeResolved: false }),
    db.prepare("SELECT id, updated_at FROM limitations WHERE user_id = ? AND status <> 'resolved'").bind(userId).all<{ id: string; updated_at: string }>(),
  ]);
  const updated = new Map(results.map((r) => [r.id, Date.parse(r.updated_at)]));
  const cutoff = now - CHECK_IN_AFTER_DAYS * 86_400_000;
  return limitations.map((l) => ({ ...l, check_in_due: (updated.get(l.id) ?? now) <= cutoff }));
}
