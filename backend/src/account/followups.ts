import { refreshDuplicatesInRange } from '../activities/dedupe';
import { countQueries } from '../lib/query-count';
import { nowIso } from '../lib/time';
import { reconcileRunMatches } from '../plans/run-matching';
import { loadPlanSettings } from '../plans/settings';

/**
 * Work an account import leaves for later. A sync push re-applies the activity duplicate rule (activities/dedupe.ts)
 * and run matching (plans/run-matching.ts) around the rows it wrote, before it answers. For an import part that is
 * the wrong cost: hundreds of rows spread over years make the duplicate rule load every activity and workout of that
 * range at once (CPU grows with activities × workouts), and run matching reads 1–3 queries per plan date, far past a
 * Worker invocation's 50 D1 queries. So an import only records the time range its rows cover (`import_followups`,
 * widened in the same transaction as the rows), and this module walks that range a window of WINDOW_DAYS at a time:
 *
 * - `POST /v1/account/import/finish` (the app calls it after the last part, until `done`) and the 15-minute cron
 *   each work through as many windows as their D1 query budget allows, then save how far they got;
 * - every window is idempotent (both rules re-evaluate what is stored), so two runs at once, a run cut off part-way
 *   or a later import that widens the range repeat work, and never leave it half-done;
 * - a window starts at the next stored activity, workout or run plan, so years without data cost nothing.
 *
 * Until its window is reached, an imported activity keeps duplicate_of NULL (shown) and a run plan keeps the match the
 * file gave it; the rows themselves are already imported and synced.
 */

const DAY_MS = 86_400_000;
/** Days per window: the duplicate rule then compares a week of activities and workouts (a few dozen rows). */
export const WINDOW_DAYS = 7;
/** Queries of a window before run matching: the next-data lookup, the duplicate rule's read and write, the run-plan dates. */
const WINDOW_BASE_QUERIES = 4;
/** Run matching on n dates with run plans: the plan lookup, up to 3 reads per date and one write batch. */
const matchingQueries = (dates: number) => (dates === 0 ? 0 : 2 + 3 * dates);
/** The most one window can cost (7 dates with run plans). Every budget below fits at least one window. */
export const WINDOW_MAX_QUERIES = WINDOW_BASE_QUERIES + matchingQueries(WINDOW_DAYS);
/**
 * Queries one finish request may spend on followups (Workers Free: 50 per invocation; the request's session check and
 * the progress save fit in what is left).
 */
export const FOLLOWUP_QUERY_BUDGET = 40;
/** The cron shares its invocation with the Strava uploads and the deletion purges, so it spends less. */
export const CRON_FOLLOWUP_QUERY_BUDGET = 30;

interface Timed { table: string; values: Map<string, unknown> }

const floorDay = (ms: number) => Math.floor(ms / DAY_MS) * DAY_MS;

/**
 * The statement that widens the user's followup range to cover `rows` (pushed activities, workouts and plans), padded
 * by a day each side for local dates; null when no row has a time that matters. Runs in the import's write batch.
 */
export function followupStatement(db: D1Database, userId: string, rows: readonly Timed[]): D1PreparedStatement | null {
  let lo = Infinity;
  let hi = -Infinity;
  const see = (v: unknown, dateOnly = false) => {
    if (typeof v !== 'string') return;
    const ms = Date.parse(dateOnly ? `${v}T00:00:00Z` : v);
    if (!Number.isFinite(ms)) return;
    lo = Math.min(lo, ms);
    hi = Math.max(hi, ms);
  };
  for (const r of rows) {
    if (r.table === 'activities' || r.table === 'workouts') {
      see(r.values.get('started_at'));
      see(r.values.get('ended_at'));
    } else if (r.table === 'planned_workouts') {
      see(r.values.get('date'), true);
    }
  }
  if (!Number.isFinite(lo)) return null;
  return db
    .prepare(
      `INSERT INTO import_followups (user_id, from_ms, to_ms, updated_at) VALUES (?, ?, ?, ?)
       ON CONFLICT(user_id) DO UPDATE SET from_ms = min(from_ms, excluded.from_ms), to_ms = max(to_ms, excluded.to_ms),
         updated_at = excluded.updated_at`,
    )
    .bind(userId, floorDay(lo) - DAY_MS, floorDay(hi) + 2 * DAY_MS - 1, nowIso());
}

/** The start (ms) of the user's first activity, workout or run plan at or after `fromMs`, or null when there is none. */
async function nextDataAt(db: D1Database, userId: string, fromMs: number): Promise<number | null> {
  const from = new Date(fromMs).toISOString();
  const row = await db
    .prepare(
      `SELECT min(t) AS t FROM (
         SELECT min(started_at) AS t FROM activities WHERE user_id = ?1 AND started_at >= ?2
         UNION ALL SELECT min(started_at) FROM workouts WHERE user_id = ?1 AND started_at >= ?2
         UNION ALL SELECT min(date) FROM planned_workouts WHERE user_id = ?1 AND kind = 'run' AND date >= ?3)`,
    )
    .bind(userId, from, from.slice(0, 10))
    .first<{ t: string | null }>();
  if (!row?.t) return null;
  const ms = Date.parse(row.t.length === 10 ? `${row.t}T00:00:00Z` : row.t);
  return Number.isFinite(ms) ? ms : null;
}

/** The dates in [fromMs, toMs) (UTC days) that hold a live run plan of the user: the only dates run matching changes. */
async function runPlanDates(db: D1Database, userId: string, fromMs: number, toMs: number): Promise<string[]> {
  const { results } = await db
    .prepare(`SELECT DISTINCT date FROM planned_workouts
               WHERE user_id = ? AND kind = 'run' AND deleted_at IS NULL AND date >= ? AND date < ? ORDER BY date`)
    .bind(userId, new Date(floorDay(fromMs)).toISOString().slice(0, 10), new Date(floorDay(toMs - 1) + DAY_MS).toISOString().slice(0, 10))
    .all<{ date: string }>();
  return results.map((r) => r.date);
}

export interface FollowupProgress {
  /** True once nothing is left for the user. */
  done: boolean;
  /** Windows worked through by this call. */
  windows: number;
  /** D1 queries this call made. */
  queries: number;
}

/**
 * Works through the user's followup range with at most `budget` D1 queries and saves how far it got. A window whose
 * run matching no longer fits is left for the next call (its duplicate rule then runs again; it is idempotent).
 */
export async function runImportFollowups(db: D1Database, userId: string, budget = FOLLOWUP_QUERY_BUDGET): Promise<FollowupProgress> {
  const counted = countQueries(db);
  const q = counted.db;
  const row = await q.prepare('SELECT from_ms, to_ms FROM import_followups WHERE user_id = ?').bind(userId)
    .first<{ from_ms: number; to_ms: number }>();
  if (!row) return { done: true, windows: 0, queries: counted.queries };
  const { timezone } = await loadPlanSettings(q, userId);
  // The last query saves the progress.
  const left = () => budget - 1 - counted.queries;
  let cursor = row.from_ms;
  let windows = 0;
  while (cursor <= row.to_ms && left() >= WINDOW_BASE_QUERIES) {
    const next = await nextDataAt(q, userId, cursor);
    if (next === null || next > row.to_ms) {
      cursor = row.to_ms + 1;
      break;
    }
    // A day early: an activity's local date can be the UTC day before its start.
    const from = Math.max(cursor, floorDay(next) - DAY_MS);
    const to = Math.min(from + WINDOW_DAYS * DAY_MS, row.to_ms + 1);
    await refreshDuplicatesInRange(q, userId, from, to - 1);
    const dates = await runPlanDates(q, userId, from, to);
    // The first window of a call always finishes (every budget fits one), so the walk never stalls.
    if (windows > 0 && matchingQueries(dates.length) > left()) break;
    if (dates.length > 0) await reconcileRunMatches(q, userId, dates, { timezone });
    cursor = to;
    windows++;
  }
  // Saved only while the range still starts where this run read it: an import that widened it meanwhile keeps its
  // earlier start (those windows run again). The row goes once its start passes its end.
  const [, removed] = await q.batch([
    q.prepare('UPDATE import_followups SET from_ms = ?, updated_at = ? WHERE user_id = ? AND from_ms = ?')
      .bind(cursor, nowIso(), userId, row.from_ms),
    q.prepare('DELETE FROM import_followups WHERE user_id = ? AND from_ms > to_ms RETURNING user_id').bind(userId),
  ]);
  return { done: (removed?.results.length ?? 0) > 0, windows, queries: counted.queries };
}

/**
 * The 15-minute cron: the followups of the user waiting longest. A failure moves that user to the back of the queue
 * (so one bad range cannot hold up everyone else) and is logged without any of the user's data.
 */
export async function runFollowupsCron(db: D1Database): Promise<FollowupProgress | null> {
  const row = await db.prepare('SELECT user_id FROM import_followups ORDER BY updated_at LIMIT 1').first<{ user_id: string }>();
  if (!row) return null;
  try {
    return await runImportFollowups(db, row.user_id, CRON_FOLLOWUP_QUERY_BUDGET);
  } catch (err) {
    console.error(JSON.stringify({ msg: 'import followups failed', user_id: row.user_id, error: err instanceof Error ? err.name : 'error' }));
    await db.prepare('UPDATE import_followups SET updated_at = ? WHERE user_id = ?').bind(nowIso(), row.user_id).run();
    return null;
  }
}
