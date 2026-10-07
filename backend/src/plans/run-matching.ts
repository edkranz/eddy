/**
 * Run matching (docs/superpowers/specs/2026-10-08-rest-and-run-plans-design.md §3.5). A planned run is done when the
 * phone's Health import brings in a run on the plan's local date:
 *
 * 1. Candidates are the user's run plans on that date with no activity_id, match_locked = 0 and status planned, started
 *    or done (a run the user marked done by hand still takes the Health run that comes in later), and the live,
 *    non-duplicate `run` activities that start on that local date (settings time zone) and that no plan holds yet.
 * 2. A timed plan can take a run that starts within MATCH_WINDOW_MS of its planned start (`planStartEpoch`); an untimed
 *    plan can take any run of its day and counts as noon local for distance. Of all eligible (plan, run) pairs, the
 *    nearest pair is matched first, then the nearest of the rest, and so on. A tie goes to the earlier-created plan,
 *    then the earlier run.
 * 3. The plan gets activity_id and status done.
 *
 * Before matching, a plan that is not match_locked loses an activity that is gone, now a duplicate, no longer a run
 * or no longer on its date: activity_id NULL, and status planned if it was done.
 *
 * Matching runs whenever either side changes (sync push of activities or plans, and plan writes from MCP), so the order
 * of arrival does not matter. Like activities.duplicate_of, a match changes only activity_id, status and server_seq:
 * updated_at stays the client's, so an edit the phone made around the same time still wins last-writer-wins, and the
 * next push re-matches. Each write is guarded by the state matching read (see applyRunMatches), so a plan the user
 * skipped, deleted, locked or linked in the meantime is left alone.
 */
import { reserveSeqStatement, SEQ_FROM_COUNTER } from '../db/seq';
import { localDate } from '../lib/time';
import { addDays, isHhMm, planStartEpoch } from '../lib/zoned';
import { loadPlanSettings } from './settings';

/** Untimed plans are placed at noon local for ordering (§3.5). */
export const UNTIMED_MATCH_TIME = '12:00';
/** A timed plan takes a run that starts at most this far from its planned start, either side (§3.5). */
export const MATCH_WINDOW_MS = 3 * 3600_000;
/** Plan statuses that can take a run: done covers a run marked done by hand with match_locked 0. */
const MATCHABLE_STATUSES = ['planned', 'started', 'done'] as const;
const CHUNK = 90;
/** Dates per plan lookup; every date given is reconciled. */
const DATE_CHUNK = 500;
/** Guarded UPDATEs per batch. */
const WRITE_CHUNK = 100;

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

export interface MatchCandidatePlan { id: string; at: number; createdAt: string; timed: boolean }
export interface MatchCandidateActivity { id: string; startedAt: number }

/**
 * One guarded write. `activityId` null is an unmatch of `from` (the activity matching read on the plan); otherwise a
 * match of a plan that had no activity. A plan whose run moves to another run gets an unmatch, then a match.
 */
export interface RunMatchChange { id: string; date: string; from: string | null; activityId: string | null }

const byCreated = (a: MatchCandidatePlan, b: MatchCandidatePlan) =>
  (a.createdAt < b.createdAt ? -1 : a.createdAt > b.createdAt ? 1 : a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
const byStart = (a: MatchCandidateActivity, b: MatchCandidateActivity) => a.startedAt - b.startedAt || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);

/**
 * Pure step 2: activity id → plan id. Builds every eligible pair (a timed plan only within MATCH_WINDOW_MS of the
 * activity's start; an untimed plan with any activity), then takes pairs nearest first: ties go to the earlier-created
 * plan (then the smaller id), then the earlier activity (then the smaller id).
 */
export function assignRuns(plans: MatchCandidatePlan[], activities: MatchCandidateActivity[]): Map<string, string> {
  const pairs: { plan: MatchCandidatePlan; activity: MatchCandidateActivity; gap: number }[] = [];
  for (const plan of plans) {
    for (const activity of activities) {
      const gap = Math.abs(plan.at - activity.startedAt);
      if (!plan.timed || gap <= MATCH_WINDOW_MS) pairs.push({ plan, activity, gap });
    }
  }
  pairs.sort((x, y) => x.gap - y.gap || byCreated(x.plan, y.plan) || byStart(x.activity, y.activity));
  const out = new Map<string, string>();
  const usedPlans = new Set<string>();
  for (const { plan, activity } of pairs) {
    if (usedPlans.has(plan.id) || out.has(activity.id)) continue;
    out.set(activity.id, plan.id);
    usedPlans.add(plan.id);
  }
  return out;
}

async function inChunks<T>(ids: readonly string[], load: (chunk: string[]) => Promise<T[]>): Promise<T[]> {
  const out: T[] = [];
  for (let i = 0; i < ids.length; i += CHUNK) out.push(...(await load(ids.slice(i, i + CHUNK))));
  return out;
}

const placeholders = (n: number) => Array.from({ length: n }, () => '?').join(', ');

/** Re-applies matching to the user's run plans on `dates`. Returns the number of plan writes that landed. */
export async function reconcileRunMatches(
  db: D1Database, userId: string, dates: Iterable<string>, opts: { timezone?: string } = {},
): Promise<number> {
  return applyRunMatches(db, userId, await planRunMatches(db, userId, dates, opts));
}

/** Reads the user's run plans and runs on `dates` and returns the writes that matching needs, without writing. */
export async function planRunMatches(
  db: D1Database, userId: string, dates: Iterable<string>, opts: { timezone?: string } = {},
): Promise<RunMatchChange[]> {
  const days = [...new Set(dates)].sort();
  if (days.length === 0) return [];
  // Only dates with run plans go further (a Health backfill touches many days without one).
  const all: PlanRow[] = [];
  for (let i = 0; i < days.length; i += DATE_CHUNK) {
    const { results } = await db
      .prepare(`SELECT id, date, start_time, status, activity_id, match_locked, created_at FROM planned_workouts
                 WHERE user_id = ? AND kind = 'run' AND deleted_at IS NULL AND date IN (SELECT value FROM json_each(?))
                 ORDER BY date, created_at, id`)
      .bind(userId, JSON.stringify(days.slice(i, i + DATE_CHUNK)))
      .all<PlanRow>();
    all.push(...results);
  }
  if (all.length === 0) return [];
  const byDay = new Map<string, PlanRow[]>();
  for (const p of all) byDay.set(p.date, [...(byDay.get(p.date) ?? []), p]);
  const timezone = opts.timezone ?? (await loadPlanSettings(db, userId)).timezone;
  const changes: RunMatchChange[] = [];
  for (const [day, plans] of byDay) changes.push(...(await reconcileDay(db, userId, day, plans, timezone)));
  return changes;
}

/**
 * Writes `changes`, each guarded by the state planRunMatches read, so a concurrent push or MCP write wins:
 * - a match lands only on a live run plan still on that date, unlocked, with no activity and a matchable status;
 * - an unmatch lands only while the plan still holds the same activity and is unlocked.
 * Returns the number of writes that landed.
 */
export async function applyRunMatches(db: D1Database, userId: string, changes: readonly RunMatchChange[]): Promise<number> {
  let landed = 0;
  for (let i = 0; i < changes.length; i += WRITE_CHUNK) {
    const chunk = changes.slice(i, i + WRITE_CHUNK);
    const n = chunk.length;
    const results = await db.batch([
      reserveSeqStatement(db, userId, n),
      ...chunk.map((c, j) => (c.activityId === null
        ? db.prepare(`UPDATE planned_workouts
                         SET activity_id = NULL, status = CASE WHEN status = 'done' THEN 'planned' ELSE status END,
                             server_seq = ${SEQ_FROM_COUNTER}
                       WHERE id = ? AND user_id = ? AND activity_id = ? AND match_locked = 0`)
          .bind(userId, n - 1 - j, c.id, userId, c.from)
        : db.prepare(`UPDATE planned_workouts SET activity_id = ?, status = 'done', server_seq = ${SEQ_FROM_COUNTER}
                       WHERE id = ? AND user_id = ? AND kind = 'run' AND deleted_at IS NULL AND match_locked = 0 AND date = ?
                         AND activity_id IS NULL AND status IN (${MATCHABLE_STATUSES.map((s) => `'${s}'`).join(', ')})`)
          .bind(c.activityId, userId, n - 1 - j, c.id, userId, c.date))),
    ]);
    for (const r of results.slice(1)) landed += r.meta.changes ?? 0;
  }
  return landed;
}

async function reconcileDay(db: D1Database, userId: string, day: string, plans: PlanRow[], tz: string): Promise<RunMatchChange[]> {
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

  const out: RunMatchChange[] = [];
  const state = plans.map((p) => ({ ...p }));
  for (const p of state) {
    if (p.activity_id === null || p.match_locked === 1 || usable(byId.get(p.activity_id))) continue;
    out.push({ id: p.id, date: day, from: p.activity_id, activityId: null });
    p.activity_id = null;
    if (p.status === 'done') p.status = 'planned';
  }

  const eligible = state.filter((p) => (MATCHABLE_STATUSES as readonly string[]).includes(p.status) && p.activity_id === null && p.match_locked === 0);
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
    eligible.map((p) => {
      const timed = p.start_time !== null && isHhMm(p.start_time);
      return { id: p.id, at: planStartEpoch(day, timed ? p.start_time! : UNTIMED_MATCH_TIME, tz), createdAt: p.created_at, timed };
    }),
    free.map((a) => ({ id: a.id, startedAt: Date.parse(a.started_at) })),
  );
  for (const [activityId, planId] of assigned) out.push({ id: planId, date: day, from: null, activityId });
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
