/**
 * Run matching (docs/superpowers/specs/2026-10-08-rest-and-run-plans-design.md §3.5). A planned run is done when the
 * phone's Health import brings in a run on the plan's local date:
 *
 * 1. Candidates are the user's run plans on that date with status planned or started, no activity_id and
 *    match_locked = 0, and the live, non-duplicate `run` activities that start on that local date (settings time zone)
 *    and that no plan holds yet.
 * 2. Activities are taken in start order; each goes to the candidate plan whose planned start (`planStartEpoch`;
 *    untimed plans count as noon local) is nearest its started_at. A tie goes to the earlier-created plan.
 * 3. The plan gets activity_id and status done.
 *
 * Before matching, a plan that is not match_locked loses an activity that is gone, now a duplicate, no longer a run
 * or no longer on its date: activity_id NULL and status planned.
 *
 * Matching runs whenever either side changes (sync push of activities or plans, and plan writes from MCP), so the order
 * of arrival does not matter. Like activities.duplicate_of, a match changes only activity_id, status and server_seq:
 * updated_at stays the client's, so an edit the phone made around the same time still wins last-writer-wins, and the
 * next push re-matches.
 */
import { reserveSeqStatement, SEQ_FROM_COUNTER } from '../db/seq';
import { localDate } from '../lib/time';
import { addDays, isHhMm, planStartEpoch } from '../lib/zoned';
import { loadPlanSettings } from './settings';

/** Untimed plans are placed at noon local for matching (§3.5). */
export const UNTIMED_MATCH_TIME = '12:00';
/** At most this many dates are reconciled per call (a push of a long Health backfill touches many days). */
const MAX_DATES = 400;
const CHUNK = 90;

interface PlanRow {
  id: string;
  date: string;
  start_time: string | null;
  status: string;
  activity_id: string | null;
  match_locked: number;
  created_at: string;
}

interface ActivityRow {
  id: string;
  type: string;
  started_at: string;
  deleted_at: string | null;
  duplicate_of: string | null;
}

export interface MatchCandidatePlan { id: string; at: number; createdAt: string }
export interface MatchCandidateActivity { id: string; startedAt: number }

/**
 * Pure step 2: activity id → plan id. Activities are taken in start order (then id); each picks the nearest remaining
 * plan, ties to the earlier-created plan (then the smaller id).
 */
export function assignRuns(plans: MatchCandidatePlan[], activities: MatchCandidateActivity[]): Map<string, string> {
  const free = [...plans].sort((a, b) => (a.createdAt < b.createdAt ? -1 : a.createdAt > b.createdAt ? 1 : a.id < b.id ? -1 : 1));
  const out = new Map<string, string>();
  const ordered = [...activities].sort((a, b) => a.startedAt - b.startedAt || (a.id < b.id ? -1 : 1));
  for (const a of ordered) {
    if (free.length === 0) break;
    let best = 0;
    for (let i = 1; i < free.length; i++) {
      if (Math.abs(free[i]!.at - a.startedAt) < Math.abs(free[best]!.at - a.startedAt)) best = i;
    }
    out.set(a.id, free[best]!.id);
    free.splice(best, 1);
  }
  return out;
}

async function inChunks<T>(ids: readonly string[], load: (chunk: string[]) => Promise<T[]>): Promise<T[]> {
  const out: T[] = [];
  for (let i = 0; i < ids.length; i += CHUNK) out.push(...(await load(ids.slice(i, i + CHUNK))));
  return out;
}

const placeholders = (n: number) => Array.from({ length: n }, () => '?').join(', ');

/** Re-applies matching to the user's run plans on `dates`. Returns the number of plans changed. */
export async function reconcileRunMatches(
  db: D1Database, userId: string, dates: Iterable<string>, opts: { timezone?: string } = {},
): Promise<number> {
  const days = [...new Set(dates)].sort().slice(0, MAX_DATES);
  if (days.length === 0) return 0;
  // One lookup for every date; only dates with run plans go further (a Health backfill touches many days without one).
  const { results: all } = await db
    .prepare(`SELECT id, date, start_time, status, activity_id, match_locked, created_at FROM planned_workouts
               WHERE user_id = ? AND kind = 'run' AND deleted_at IS NULL AND date IN (SELECT value FROM json_each(?))
               ORDER BY date, created_at, id`)
    .bind(userId, JSON.stringify(days))
    .all<PlanRow>();
  if (all.length === 0) return 0;
  const byDay = new Map<string, PlanRow[]>();
  for (const p of all) byDay.set(p.date, [...(byDay.get(p.date) ?? []), p]);
  const timezone = opts.timezone ?? (await loadPlanSettings(db, userId)).timezone;
  const changes: { id: string; activityId: string | null; status: string }[] = [];
  for (const [day, plans] of byDay) changes.push(...(await reconcileDay(db, userId, day, plans, timezone)));
  if (changes.length === 0) return 0;
  const n = changes.length;
  await db.batch([
    reserveSeqStatement(db, userId, n),
    ...changes.map((c, i) =>
      db.prepare(`UPDATE planned_workouts SET activity_id = ?, status = ?, server_seq = ${SEQ_FROM_COUNTER} WHERE id = ? AND user_id = ?`)
        .bind(c.activityId, c.status, userId, n - 1 - i, c.id, userId)),
  ]);
  return n;
}

async function reconcileDay(
  db: D1Database, userId: string, day: string, plans: PlanRow[], tz: string,
): Promise<{ id: string; activityId: string | null; status: string }[]> {
  // Local dates span UTC-12..UTC+14: read a day either side of the UTC date, then keep the local date.
  const { results: nearby } = await db
    .prepare(`SELECT id, type, started_at, deleted_at, duplicate_of FROM activities
               WHERE user_id = ? AND started_at >= ? AND started_at < ? ORDER BY started_at, id`)
    .bind(userId, `${addDays(day, -1)}T00:00:00`, `${addDays(day, 2)}T00:00:00`)
    .all<ActivityRow>();
  const byId = new Map(nearby.map((a) => [a.id, a]));
  const held = plans.map((p) => p.activity_id).filter((id): id is string => id !== null && !byId.has(id));
  for (const a of await inChunks(held, async (chunk) => (await db
    .prepare(`SELECT id, type, started_at, deleted_at, duplicate_of FROM activities WHERE user_id = ? AND id IN (${placeholders(chunk.length)})`)
    .bind(userId, ...chunk).all<ActivityRow>()).results)) byId.set(a.id, a);

  const usable = (a: ActivityRow | undefined): a is ActivityRow =>
    a !== undefined && a.deleted_at === null && a.duplicate_of === null && a.type === 'run'
    && Number.isFinite(Date.parse(a.started_at)) && localDate(a.started_at, tz) === day;

  const out: { id: string; activityId: string | null; status: string }[] = [];
  const state = plans.map((p) => ({ ...p }));
  for (const p of state) {
    if (p.activity_id === null || p.match_locked === 1 || usable(byId.get(p.activity_id))) continue;
    p.activity_id = null;
    if (p.status === 'done') p.status = 'planned';
    out.push({ id: p.id, activityId: null, status: p.status });
  }

  const eligible = state.filter((p) => (p.status === 'planned' || p.status === 'started') && p.activity_id === null && p.match_locked === 0);
  if (eligible.length === 0) return out;
  const runs = nearby.filter((a) => usable(a));
  // An activity that any live plan of the user already holds (linked by hand or matched) is not offered again.
  const takenRows = await inChunks(runs.map((a) => a.id), async (chunk) => (await db
    .prepare(`SELECT activity_id FROM planned_workouts WHERE user_id = ? AND deleted_at IS NULL AND activity_id IN (${placeholders(chunk.length)})`)
    .bind(userId, ...chunk).all<{ activity_id: string }>()).results);
  const taken = new Set([...takenRows.map((r) => r.activity_id), ...state.map((p) => p.activity_id).filter((id) => id !== null)]);
  const free = runs.filter((a) => !taken.has(a.id));
  if (free.length === 0) return out;

  const assigned = assignRuns(
    eligible.map((p) => ({
      id: p.id,
      at: planStartEpoch(day, p.start_time !== null && isHhMm(p.start_time) ? p.start_time : UNTIMED_MATCH_TIME, tz),
      createdAt: p.created_at,
    })),
    free.map((a) => ({ id: a.id, startedAt: Date.parse(a.started_at) })),
  );
  for (const [activityId, planId] of assigned) {
    const i = out.findIndex((c) => c.id === planId);
    const change = { id: planId, activityId, status: 'done' };
    if (i >= 0) out[i] = change;
    else out.push(change);
  }
  return out;
}

/**
 * The local dates whose run plans may need re-matching after these activities changed: each activity's own start date
 * and the date of any plan that holds it (in case its start moved to another day).
 */
export async function datesForActivities(db: D1Database, userId: string, activityIds: readonly string[], timezone: string): Promise<string[]> {
  if (activityIds.length === 0) return [];
  const ids = JSON.stringify(activityIds);
  const [acts, held] = await db.batch<{ started_at?: string; date?: string }>([
    db.prepare('SELECT started_at FROM activities WHERE user_id = ? AND id IN (SELECT value FROM json_each(?))').bind(userId, ids),
    db.prepare('SELECT DISTINCT date FROM planned_workouts WHERE user_id = ? AND activity_id IN (SELECT value FROM json_each(?))').bind(userId, ids),
  ]);
  const out = new Set<string>();
  for (const r of acts?.results ?? []) {
    if (typeof r.started_at === 'string' && Number.isFinite(Date.parse(r.started_at))) out.add(localDate(r.started_at, timezone));
  }
  for (const r of held?.results ?? []) if (typeof r.date === 'string') out.add(r.date);
  return [...out];
}

/** The dates of these plans that are runs. */
export async function datesForRunPlans(db: D1Database, userId: string, planIds: readonly string[]): Promise<string[]> {
  if (planIds.length === 0) return [];
  const { results } = await db
    .prepare(`SELECT DISTINCT date FROM planned_workouts WHERE user_id = ? AND kind = 'run' AND id IN (SELECT value FROM json_each(?))`)
    .bind(userId, JSON.stringify(planIds))
    .all<{ date: string }>();
  return results.map((r) => r.date);
}
