// Sync rules for rest days and planned runs (docs/superpowers/specs/2026-10-08-rest-and-run-plans-design.md §3.5, §6).
import { localDate } from '../lib/time';
import { datesForActivities, datesForRunPlans, reconcileRunMatches } from '../plans/run-matching';
import { loadPlanSettings } from '../plans/settings';
import { isValidPlanDoc, type PlanKind } from '../shared/plan-docs';

/** The first sync contract whose clients decode run and rest plans. Older clients (absent = 3) never pull them. */
export const PLAN_KIND_CONTRACT = 4;

/** A pushed row as the sync service encoded it: column → D1 value (JSON columns as text). */
export interface PushedRow { table: string; id: string; values: Map<string, unknown> }

interface StoredPlan { id: string; user_id: string; kind: string; doc: string; date: string; variant_group: string | null; activity_id: string | null }
interface StoredActivity { id: string; user_id: string; type: string; started_at: string; deleted_at: string | null }

const CHUNK = 90;
const placeholders = (n: number) => Array.from({ length: n }, () => '?').join(', ');

function parseJson(v: unknown): unknown {
  if (typeof v !== 'string') return v;
  try {
    return JSON.parse(v);
  } catch {
    return undefined;
  }
}

async function loadByIds<T>(db: D1Database, sql: (ph: string) => string, ids: string[]): Promise<T[]> {
  const out: T[] = [];
  for (let i = 0; i < ids.length; i += CHUNK) {
    const chunk = ids.slice(i, i + CHUNK);
    out.push(...(await db.prepare(sql(placeholders(chunk.length))).bind(...chunk).all<T>()).results);
  }
  return out;
}

/**
 * Checks pushed planned_workouts rows against the stored row they update (§6). Returns id → rejection reason:
 * - `invalid_doc`: a doc pushed without kind does not fit the stored kind, or a kind change without a doc leaves the
 *   stored doc of the wrong shape;
 * - `invalid_variant_group`: run and rest plans cannot be in a variant group (§3.4);
 * - `invalid_activity`: activity_id on a plan that is not a run, or a newly set activity_id that is not the user's
 *   live run on the plan's local date.
 * Tombstones and rows of other users (rejected as forbidden by the caller) are not checked.
 */
export async function checkPlannedRows(db: D1Database, userId: string, rows: PushedRow[]): Promise<Map<string, string>> {
  const out = new Map<string, string>();
  const live = rows.filter((r) => typeof r.values.get('deleted_at') !== 'string');
  if (live.length === 0) return out;
  const stored = new Map((await loadByIds<StoredPlan>(db,
    (ph) => `SELECT id, user_id, kind, doc, date, variant_group, activity_id FROM planned_workouts WHERE id IN (${ph})`,
    live.map((r) => r.id))).map((p) => [p.id, p]));

  const linked = live.filter((r) => {
    const v = r.values.get('activity_id');
    return typeof v === 'string' && v !== stored.get(r.id)?.activity_id;
  });
  const activities = new Map((await loadByIds<StoredActivity>(db,
    (ph) => `SELECT id, user_id, type, started_at, deleted_at FROM activities WHERE id IN (${ph})`,
    [...new Set(linked.map((r) => r.values.get('activity_id') as string))])).map((a) => [a.id, a]));
  const timezone = linked.length > 0 ? (await loadPlanSettings(db, userId)).timezone : '';

  for (const r of live) {
    const cur = stored.get(r.id);
    if (cur && cur.user_id !== userId) continue;
    const v = r.values;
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
      && Number.isFinite(Date.parse(a.started_at)) && localDate(a.started_at, timezone) === date;
    if (!ok) out.set(r.id, 'invalid_activity');
  }
  return out;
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
