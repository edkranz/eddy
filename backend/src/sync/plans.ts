// Sync rules for rest days and planned runs (docs/superpowers/specs/2026-10-08-rest-and-run-plans-design.md §3.4, §3.5, §6).
import { localDate } from '../lib/time';
import { datesForActivities, datesForRunPlans, reconcileRunMatches } from '../plans/run-matching';
import { loadPlanSettings } from '../plans/settings';
import { isValidPlanDoc, type PlanKind } from '../shared/plan-docs';

/** The first sync contract whose clients decode run and rest plans. Older clients (absent = 3) never pull them. */
export const PLAN_KIND_CONTRACT = 4;

/** A pushed row as the sync service encoded it: column → D1 value (JSON columns as text). */
export interface PushedRow { table: string; id: string; values: Map<string, unknown> }

/** What else checkPlannedRows needs from the push. */
export interface PlanCheckContext {
  /** The client's sync contract version (absent = 3). */
  contract: number;
  /** activities rows of the same push that passed their own checks and will be written (§6: a plan may link to one). */
  activities: readonly PushedRow[];
}

interface StoredPlan {
  id: string; user_id: string; kind: string; doc: string; doc_rev: number | null; date: string; variant_group: string | null; activity_id: string | null;
  status: string; deleted_at: string | null; updated_at: string;
}
interface StoredActivity { id: string; user_id: string; type: string | undefined; started_at: string | undefined; deleted_at: string | null }

/** A plan that counts for rest exclusivity (§3.4): not deleted, not skipped. */
const isLive = (status: unknown, deletedAt: unknown) => status !== 'skipped' && (deletedAt === null || deletedAt === undefined);

function parseJson(v: unknown): unknown {
  if (typeof v !== 'string') return v;
  try {
    return JSON.parse(v);
  } catch {
    return undefined;
  }
}

/** Rows by id in one query: `sql` gets the IN list, which reads the ids from one JSON parameter. */
async function loadByIds<T>(db: D1Database, sql: (inList: string) => string, ids: string[]): Promise<T[]> {
  if (ids.length === 0) return [];
  return (await db.prepare(sql('SELECT value FROM json_each(?)')).bind(JSON.stringify(ids)).all<T>()).results;
}

/** The value a column will have after the write: the pushed one when present, else the stored one. */
function after(v: Map<string, unknown>, col: string, stored: unknown): unknown {
  return v.has(col) ? v.get(col) : stored;
}

const isTombstone = (r: PushedRow) => typeof r.values.get('deleted_at') === 'string';

/**
 * Backlog batch §13 (#33 - Edit a started plan): plan rows sync whole-row last-writer-wins, so a phone that started a
 * plan before it pulled the coach's new doc would push the old doc back with `status: started`. A row whose doc_rev
 * (absent = 0) is below the stored one keeps the stored doc and doc_rev, with the name and rationale that explain that
 * doc; every other field of the row still applies. The pull then hands the revised doc to the phone.
 * The guard applies only when the pushed kind equals the stored kind (or the row has no kind): a phone that pushes a
 * different kind is doing what it says, so its whole row wins.
 * Edits `values` of the rows in place, so the checks and the write below see the merged row.
 */
function keepNewerDocs(rows: PushedRow[], stored: Map<string, StoredPlan>): void {
  for (const r of rows) {
    const cur = stored.get(r.id);
    if (!cur) continue;
    const incoming = r.values.get('doc_rev');
    if ((typeof incoming === 'number' ? incoming : 0) >= (cur.doc_rev ?? 0)) continue;
    const kind = r.values.get('kind');
    if (kind !== undefined && kind !== null && kind !== cur.kind) continue;
    for (const col of ['doc', 'doc_rev', 'name', 'rationale']) r.values.delete(col);
  }
}

/**
 * Checks pushed planned_workouts rows against the stored row they update (§3.4, §6). Returns id → rejection reason:
 * - `invalid_kind`: a client below contract 4 (which never pulls run or rest plans) changes or deletes a stored run or
 *   rest plan, e.g. from a stale strength copy of a plan Claude turned into a run;
 * - `invalid_doc`: a doc pushed without kind (or by a client below contract 4) does not fit the stored kind, or a kind
 *   change without a doc leaves the stored doc of the wrong shape;
 * - `invalid_variant_group`: run and rest plans cannot be in a variant group (§3.4);
 * - `invalid_activity`: activity_id on a plan that is not a run, or a newly set activity_id that is not the user's
 *   live run on the plan's local date (stored, or an activities row of the same push);
 * - `rest_conflict`: the row becomes live (new, restored from skipped, undeleted, or moved to another date or kind) on a
 *   date with another live plan, and one of the two is a rest day. Edits to a plan that was already live on that date
 *   are accepted, so the phone's offline changes are never stranded.
 * Rows of other users (rejected as forbidden by the caller) and rows that lose last-writer-wins are not checked.
 * A row with a lower doc_rev than the stored one, of the same kind, first keeps the stored doc, name and rationale (see
 * keepNewerDocs).
 */
export async function checkPlannedRows(
  db: D1Database, userId: string, rows: PushedRow[], ctx: PlanCheckContext = { contract: PLAN_KIND_CONTRACT, activities: [] },
): Promise<Map<string, string>> {
  const out = new Map<string, string>();
  if (rows.length === 0) return out;
  const stored = new Map((await loadByIds<StoredPlan>(db,
    (ph) => `SELECT id, user_id, kind, doc, doc_rev, date, variant_group, activity_id, status, deleted_at, updated_at FROM planned_workouts WHERE id IN (${ph})`,
    rows.map((r) => r.id))).map((p) => [p.id, p]));
  // The rows the write applies: the user's own, and not older than the stored copy (older ones are skipped silently).
  const applied = rows.filter((r) => {
    const cur = stored.get(r.id);
    return !cur || (cur.user_id === userId && String(r.values.get('updated_at')) >= cur.updated_at);
  });
  keepNewerDocs(applied, stored);

  const linked = applied.filter((r) => {
    const v = r.values.get('activity_id');
    return !isTombstone(r) && typeof v === 'string' && v !== stored.get(r.id)?.activity_id;
  });
  const activities = await linkableActivities(db, userId, [...new Set(linked.map((r) => r.values.get('activity_id') as string))], ctx.activities);
  const timezone = linked.length > 0 ? (await loadPlanSettings(db, userId)).timezone : '';

  for (const r of applied) {
    const cur = stored.get(r.id);
    const v = r.values;
    if (ctx.contract < PLAN_KIND_CONTRACT && cur && cur.kind !== 'strength') {
      out.set(r.id, v.has('doc') && !isValidPlanDoc(cur.kind as PlanKind, parseJson(v.get('doc'))) ? 'invalid_doc' : 'invalid_kind');
      continue;
    }
    if (isTombstone(r)) continue;
    const kind = ((v.get('kind') as string | undefined) ?? cur?.kind ?? 'strength') as PlanKind;
    if (v.has('doc') && !v.has('kind') && !isValidPlanDoc(kind, parseJson(v.get('doc')))) {
      out.set(r.id, 'invalid_doc');
      continue;
    }
    if (!v.has('doc') && v.has('kind') && cur && cur.kind !== kind && !isValidPlanDoc(kind, parseJson(cur.doc))) {
      out.set(r.id, 'invalid_doc');
      continue;
    }
    const group = v.has('variant_group') ? v.get('variant_group') : (cur?.variant_group ?? null);
    if (kind !== 'strength' && group !== null && group !== undefined) {
      out.set(r.id, 'invalid_variant_group');
      continue;
    }
    const activityId = v.has('activity_id') ? (v.get('activity_id') as string | null) : (cur?.activity_id ?? null);
    if (activityId === null) continue;
    if (kind !== 'run') {
      out.set(r.id, 'invalid_activity');
      continue;
    }
    if (activityId === cur?.activity_id) continue;
    const a = activities.get(activityId);
    const date = (v.get('date') as string | undefined) ?? cur?.date;
    const ok = a !== undefined && a.user_id === userId && a.deleted_at === null && a.type === 'run'
      && typeof a.started_at === 'string' && Number.isFinite(Date.parse(a.started_at)) && localDate(a.started_at, timezone) === date;
    if (!ok) out.set(r.id, 'invalid_activity');
  }

  for (const id of await restConflicts(db, userId, applied.filter((r) => !out.has(r.id)), stored)) out.set(id, 'rest_conflict');
  return out;
}

/**
 * The activities a plan may link to, by id: the stored rows, with this push's own accepted activities rows applied on
 * top, so a new run and the plan linked to it can arrive in one push. The caller never accepts a pushed row over
 * another user's activity, and such a stored row is kept as it is (and fails the user check).
 */
async function linkableActivities(
  db: D1Database, userId: string, ids: string[], pushed: readonly PushedRow[],
): Promise<Map<string, StoredActivity>> {
  const out = new Map((await loadByIds<StoredActivity>(db,
    (ph) => `SELECT id, user_id, type, started_at, deleted_at FROM activities WHERE id IN (${ph})`, ids)).map((a) => [a.id, a]));
  const wanted = new Set(ids);
  for (const p of pushed) {
    if (!wanted.has(p.id)) continue;
    const cur = out.get(p.id);
    if (cur && cur.user_id !== userId) continue;
    const v = p.values;
    out.set(p.id, {
      id: p.id,
      user_id: userId,
      type: after(v, 'type', cur?.type) as string | undefined,
      started_at: after(v, 'started_at', cur?.started_at) as string | undefined,
      deleted_at: (after(v, 'deleted_at', cur?.deleted_at ?? null) as string | null) ?? null,
    });
  }
  return out;
}

/**
 * §3.4 exclusive rest on sync: the ids of rows that become live where they were not (new, restored, undeleted, or
 * moved to another date or kind) on a date with another live plan, when either is a rest day. The other plans are the
 * stored ones as this push leaves them (its rows applied, including deletes and skips in the same push).
 */
async function restConflicts(db: D1Database, userId: string, rows: PushedRow[], stored: Map<string, StoredPlan>): Promise<string[]> {
  const next = rows.map((r) => {
    const cur = stored.get(r.id);
    const v = r.values;
    const date = after(v, 'date', cur?.date) as string;
    const kind = String(after(v, 'kind', cur?.kind) ?? 'strength');
    const live = isLive(after(v, 'status', cur?.status ?? 'planned'), after(v, 'deleted_at', cur?.deleted_at ?? null));
    const wasLive = cur !== undefined && isLive(cur.status, cur.deleted_at) && cur.date === date && cur.kind === kind;
    return { id: r.id, date, kind, live, joins: live && !wasLive };
  });
  const joining = next.filter((n) => n.joins);
  if (joining.length === 0) return [];

  // Live plans on those dates as the push leaves them: id → date and kind.
  const { results } = await db
    .prepare(`SELECT id, date, kind FROM planned_workouts
               WHERE user_id = ? AND deleted_at IS NULL AND status <> 'skipped' AND date IN (SELECT value FROM json_each(?))`)
    .bind(userId, JSON.stringify([...new Set(joining.map((n) => n.date))]))
    .all<{ id: string; date: string; kind: string }>();
  const live = new Map(results.map((p) => [p.id, { date: p.date, kind: p.kind }]));
  for (const n of next) {
    if (n.live) live.set(n.id, { date: n.date, kind: n.kind });
    else live.delete(n.id);
  }
  // Per date: how many live plans, and how many of them are rest days (one pass, so a push of many plans stays linear).
  const perDate = new Map<string, { plans: number; rests: number }>();
  for (const p of live.values()) {
    const d = perDate.get(p.date) ?? { plans: 0, rests: 0 };
    d.plans++;
    if (p.kind === 'rest') d.rests++;
    perDate.set(p.date, d);
  }
  return joining
    .filter((n) => {
      // The joining row itself is live on its date: the others are everything else there.
      const d = perDate.get(n.date)!;
      const otherRests = d.rests - (n.kind === 'rest' ? 1 : 0);
      return d.plans > 1 && (n.kind === 'rest' || otherRests > 0);
    })
    .map((n) => n.id);
}

/**
 * §3.5: re-matches run plans on the dates touched by pushed activities and plans, after the duplicate refresh so a
 * run hidden as a duplicate is never matched. Rows are already committed, so a failure is logged and does not fail the
 * push; the next change on that date matches again.
 */
export async function reconcileAfterPush(db: D1Database, userId: string, written: { table: string; id: string }[]): Promise<void> {
  const activityIds = written.filter((c) => c.table === 'activities').map((c) => c.id);
  const planIds = written.filter((c) => c.table === 'planned_workouts').map((c) => c.id);
  if (activityIds.length === 0 && planIds.length === 0) return;
  try {
    const { timezone } = await loadPlanSettings(db, userId);
    const dates = [...await datesForActivities(db, userId, activityIds, timezone), ...await datesForRunPlans(db, userId, planIds)];
    await reconcileRunMatches(db, userId, dates, { timezone });
  } catch (err) {
    console.error('run matching failed', err);
  }
}
