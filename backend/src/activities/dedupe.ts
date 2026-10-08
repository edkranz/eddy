/**
 * Cross-source de-duplication of activities (v1.1 spec §2). One rule, applied on the server whenever activities or
 * Eddy workouts change:
 *
 * 1. Eddy sessions win. An activity of type `other` (strength-like: iOS already skips HealthKit strength types, and
 *    unknown types read as `other`) is hidden when it overlaps a logged Eddy workout (app session, an older guided
 *    session or Hevy import; not the open live workout) by at least 50% of the shorter of the two durations.
 *    `duplicate_of` = that workout's id.
 * 2. Same session from two Health sources. Two shown activities are duplicates when they have the same type family,
 *    start within ±5 min and their durations differ by at most 20% of the longer one. The kept row is chosen by
 *    source: an Apple Watch source, then the Strava app (com.strava.stravaride), then any other source; ties go to
 *    the earlier-created row, then the smaller id. The loser gets `duplicate_of` = the kept row's id.
 *
 * Hidden rows are never deleted: they still sync, and the engine, training state and MCP skip them.
 */
import { reserveSeqStatement, SEQ_FROM_COUNTER } from '../db/seq';

export interface DedupeActivity {
  id: string;
  type: string;
  started_at: string;
  ended_at: string;
  /** The activities.meta column: an object, its JSON text, or null. */
  meta: unknown;
  created_at: string;
}

export interface DedupeWorkout {
  id: string;
  started_at: string;
  ended_at: string | null;
}

export const START_TOLERANCE_MS = 5 * 60_000;

/** 0 = Apple Watch, 1 = the Strava app, 2 = any other Health source (or unknown). Lower wins. */
export function sourceRank(meta: unknown): 0 | 1 | 2 {
  const m = parseActivityMeta(meta);
  const str = (k: string): string => (typeof m[k] === 'string' ? (m[k] as string) : '');
  if (str('source_bundle_id').startsWith('com.strava.')) return 1;
  if (/^Watch\d/.test(str('product_type')) || str('device_model') === 'Watch' || /apple watch/i.test(str('device_name'))) return 0;
  return 2;
}

/** Types that count as one session kind for rule 2. Unknown types read as `other`, like the engine does. */
export function typeFamily(type: string): string {
  switch (type) {
    case 'run':
    case 'walk':
    case 'cycle':
    case 'swim':
      return type;
    case 'yoga':
    case 'flexibility':
      return 'mobility';
    default:
      return 'other';
  }
}

/** The activities.meta column as an object ({} when missing or malformed). */
export function parseActivityMeta(meta: unknown): Record<string, unknown> {
  let v = meta;
  if (typeof v === 'string') {
    try {
      v = JSON.parse(v);
    } catch {
      return {};
    }
  }
  return v !== null && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : {};
}

interface Span {
  start: number;
  end: number;
}

function span(startedAt: string, endedAt: string | null): Span | null {
  if (endedAt === null) return null;
  const start = Date.parse(startedAt);
  const end = Date.parse(endedAt);
  return Number.isFinite(start) && Number.isFinite(end) && end >= start ? { start, end } : null;
}

const cmp = (a: string, b: string): number => (a < b ? -1 : a > b ? 1 : 0);

/**
 * Pure form of the rule: activity id → the id that hides it, or null when it is shown. Pass every live activity and
 * workout near the ones being evaluated; a deleted winner must be left out so its former losers come back.
 */
export function computeDuplicates(activities: DedupeActivity[], workouts: DedupeWorkout[]): Map<string, string | null> {
  const out = new Map<string, string | null>();
  const workoutSpans = workouts
    .map((w) => ({ id: w.id, s: span(w.started_at, w.ended_at) }))
    .filter((w): w is { id: string; s: Span } => w.s !== null);

  const candidates: { a: DedupeActivity; s: Span; family: string; rank: number }[] = [];
  for (const a of activities) {
    out.set(a.id, null);
    const s = span(a.started_at, a.ended_at);
    if (!s) continue;
    const family = typeFamily(a.type);
    if (family === 'other') {
      // Rule 1: the workout with the largest overlap (then the earliest start, then the smaller id).
      let best: { id: string; overlap: number; start: number } | null = null;
      for (const w of workoutSpans) {
        const overlap = Math.min(s.end, w.s.end) - Math.max(s.start, w.s.start);
        const shorter = Math.min(s.end - s.start, w.s.end - w.s.start);
        if (overlap <= 0 || 2 * overlap < shorter) continue;
        if (!best || overlap > best.overlap || (overlap === best.overlap && (w.s.start < best.start || (w.s.start === best.start && w.id < best.id)))) {
          best = { id: w.id, overlap, start: w.s.start };
        }
      }
      if (best) {
        out.set(a.id, best.id);
        continue;
      }
    }
    candidates.push({ a, s, family, rank: sourceRank(a.meta) });
  }

  // Rule 2: best source first; each row joins the closest-starting kept row it matches, or is kept itself.
  candidates.sort((x, y) => x.rank - y.rank || cmp(x.a.created_at, y.a.created_at) || cmp(x.a.id, y.a.id));
  const kept: typeof candidates = [];
  for (const c of candidates) {
    let winner: (typeof candidates)[number] | null = null;
    let winnerGap = Infinity;
    for (const k of kept) {
      if (k.family !== c.family) continue;
      const gap = Math.abs(k.s.start - c.s.start);
      if (gap > START_TOLERANCE_MS) continue;
      const dk = k.s.end - k.s.start;
      const dc = c.s.end - c.s.start;
      if (5 * Math.abs(dk - dc) > Math.max(dk, dc)) continue; // more than 20% of the longer duration apart
      if (gap < winnerGap) {
        winner = k;
        winnerGap = gap;
      }
    }
    if (winner) out.set(c.a.id, winner.a.id);
    else kept.push(c);
  }
  return out;
}

const HOUR_MS = 3_600_000;
/** Activities this far either side of a changed row are re-evaluated (an overlap partner starts within a day). */
const TARGET_PAD_MS = 24 * HOUR_MS;
/** Rows this far either side are loaded, so every re-evaluated activity sees all of its possible partners. */
const LOAD_PAD_MS = 48 * HOUR_MS;
/** Rows per UPDATE. Ids travel as one JSON parameter (json_each), so a large first import costs a few statements. */
const WRITE_CHUNK = 500;

interface StoredActivity extends DedupeActivity {
  duplicate_of: string | null;
}

type StoredSpan = { started_at: string; ended_at: string | null };

/**
 * Re-applies the rule around activities and workouts that just changed (inserted, edited, moved or deleted), plus
 * the activities they currently hide. Returns the number of activities whose duplicate_of changed.
 */
export async function refreshDuplicatesFor(
  db: D1Database,
  userId: string,
  changed: { activityIds?: readonly string[]; workoutIds?: readonly string[] },
): Promise<number> {
  const activityIds = [...new Set(changed.activityIds ?? [])];
  const workoutIds = [...new Set(changed.workoutIds ?? [])];
  if (activityIds.length === 0 && workoutIds.length === 0) return 0;
  const all = JSON.stringify([...activityIds, ...workoutIds]);
  const [acts, wos] = await db.batch<StoredSpan>([
    db
      .prepare(
        `SELECT started_at, ended_at FROM activities
          WHERE user_id = ?1 AND (id IN (SELECT value FROM json_each(?2)) OR duplicate_of IN (SELECT value FROM json_each(?3)))`,
      )
      .bind(userId, JSON.stringify(activityIds), all),
    db
      .prepare('SELECT started_at, ended_at FROM workouts WHERE user_id = ?1 AND id IN (SELECT value FROM json_each(?2))')
      .bind(userId, JSON.stringify(workoutIds)),
  ]);
  let lo = Infinity;
  let hi = -Infinity;
  for (const s of [...(acts?.results ?? []), ...(wos?.results ?? [])]) {
    const start = Date.parse(s.started_at);
    if (!Number.isFinite(start)) continue;
    const end = s.ended_at === null ? NaN : Date.parse(s.ended_at);
    lo = Math.min(lo, start);
    hi = Math.max(hi, Number.isFinite(end) && end > start ? end : start);
  }
  if (!Number.isFinite(lo)) return 0;
  return refreshDuplicatesInRange(db, userId, lo, hi);
}

/** Re-applies the rule to every live activity of the user that starts within a day of [fromMs, toMs]. */
export async function refreshDuplicatesInRange(db: D1Database, userId: string, fromMs: number, toMs: number): Promise<number> {
  const iso = (ms: number) => new Date(ms).toISOString();
  const loadFrom = iso(fromMs - LOAD_PAD_MS);
  const loadTo = iso(toMs + LOAD_PAD_MS);
  const [acts, workouts] = await db.batch<Record<string, unknown>>([
    db
      .prepare(
        `SELECT id, type, started_at, ended_at, meta, created_at, duplicate_of FROM activities
          WHERE user_id = ? AND deleted_at IS NULL AND started_at >= ? AND started_at <= ?`,
      )
      .bind(userId, loadFrom, loadTo),
    db
      .prepare(
        `SELECT id, started_at, ended_at FROM workouts
          WHERE user_id = ? AND deleted_at IS NULL AND ended_at IS NOT NULL AND started_at >= ? AND started_at <= ?`,
      )
      .bind(userId, loadFrom, loadTo),
  ]);
  const activities = (acts?.results ?? []) as unknown as StoredActivity[];
  const desired = computeDuplicates(activities, (workouts?.results ?? []) as unknown as DedupeWorkout[]);
  const targetFrom = fromMs - TARGET_PAD_MS;
  const targetTo = toMs + TARGET_PAD_MS;
  const updates: { id: string; d: string | null }[] = [];
  for (const a of activities) {
    const start = Date.parse(a.started_at);
    if (!(start >= targetFrom && start <= targetTo)) continue;
    const next = desired.get(a.id) ?? null;
    if (next !== a.duplicate_of) updates.push({ id: a.id, d: next });
  }
  // duplicate_of is server-owned: only it and server_seq change. updated_at stays the client's, so a client edit made
  // around the same time is not lost to last-writer-wins. The seqs are reserved in the same batch (see db/seq.ts); the
  // row at index k of a chunk of n gets counter - (n - 1 - k), so every row has its own seq.
  for (let i = 0; i < updates.length; i += WRITE_CHUNK) {
    const chunk = updates.slice(i, i + WRITE_CHUNK);
    await db.batch([
      reserveSeqStatement(db, userId, chunk.length),
      db
        .prepare(
          `UPDATE activities SET
             duplicate_of = (SELECT json_extract(j.value, '$.d') FROM json_each(?1) j WHERE json_extract(j.value, '$.id') = activities.id),
             server_seq = (SELECT value FROM sync_counters WHERE user_id = ?2)
               - (?3 - (SELECT j.key FROM json_each(?1) j WHERE json_extract(j.value, '$.id') = activities.id))
           WHERE user_id = ?2 AND id IN (SELECT json_extract(value, '$.id') FROM json_each(?1))`,
        )
        .bind(JSON.stringify(chunk), userId, chunk.length - 1),
    ]);
  }
  return updates.length;
}
