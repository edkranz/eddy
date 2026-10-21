// GTG days on Strava (#25 - GTG days on Strava, spec §5): which of a user's grease-the-groove days have ended and can be
// uploaded as one activity. Pure; the 15-minute cron reads the rows and queues what this returns.
import { gtgGrid } from '../engine/gtg-schedule';
import { uuidv7 } from '../lib/ids';
import { parseJsonColumn } from '../lib/json';
import { addDays, localDateOf, planStartEpoch } from '../lib/zoned';
import { DEFAULT_TIMEZONE, isTimeZone } from '../plans/settings';
import { stravaVisibility } from './connection';

/** Upload a day this long after its latest window end (or last set), so the phone's last sets have synced. */
export const GTG_UPLOAD_GRACE_MS = 60 * 60_000;
/** Days before today that are still looked at, so a missed cron run catches up. */
export const GTG_LOOKBACK_DAYS = 2;

export interface GtgDayProgram {
  id: string;
  windowStart: string;
  windowEnd: string;
  intervalMin: number;
  weekdays: number[];
  active: boolean;
}

export interface GtgDoneSetAt { programId: string; at: number }

/**
 * When the GTG day `date` ended: the latest window end among the programs that ran that day (active ones whose window
 * opens that weekday, and any program with a set that day), or the last set when that came later. Null without sets.
 */
export function gtgDayEnd(programs: GtgDayProgram[], doneSetsAt: GtgDoneSetAt[], date: string, tz: string): number | null {
  const sets = doneSetsAt.filter((s) => localDateOf(s.at, tz) === date);
  if (sets.length === 0) return null;
  const withSets = new Set(sets.map((s) => s.programId));
  const ran = programs.filter((p) => withSets.has(p.id) || (p.active && gtgGrid(p, date, tz).length > 0));
  return Math.max(...ran.map((p) => planStartEpoch(date, p.windowEnd, tz)), ...sets.map((s) => s.at));
}

/** The local days (ascending) whose GTG has ended at `now` and that are not queued yet, ending after the user connected. */
export function dueGtgDays(input: {
  now: number; timeZone: string; connectedAt: number; programs: GtgDayProgram[]; doneSetsAt: GtgDoneSetAt[];
  existingDays: ReadonlySet<string>;
}): string[] {
  const today = localDateOf(input.now, input.timeZone);
  const out: string[] = [];
  for (let date = addDays(today, -GTG_LOOKBACK_DAYS); date <= today; date = addDays(date, 1)) {
    if (input.existingDays.has(date)) continue;
    const end = gtgDayEnd(input.programs, input.doneSetsAt, date, input.timeZone);
    if (end !== null && input.now >= end + GTG_UPLOAD_GRACE_MS && end >= input.connectedAt) out.push(date);
  }
  return out;
}

/** D1 queries `enqueueEndedGtgDays` spends at most: one read batch, and one insert batch when something is due. */
export const GTG_ENQUEUE_QUERIES = 2;

const DAY_MS = 86_400_000;

type ConnectionRow = { user_id: string; connected_at: string; timezone: string | null; preferences: string | null };
type ProgramRow = { user_id: string; id: string; window_start: string; window_end: string; interval_min: number; weekdays: string; active: number };
type SetRow = { user_id: string; program_id: string; at: string };
type QueuedRow = { user_id: string; gtg_day: string };

/** The user's preferences from the settings row: {} when none are stored or they do not parse. */
function preferencesOf(raw: string | null): Record<string, unknown> {
  try {
    const v = raw === null ? null : parseJsonColumn<unknown>(raw);
    return v && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : {};
  } catch {
    return {};
  }
}

function weekdaysOf(raw: string): number[] {
  try {
    const v = parseJsonColumn<unknown>(raw);
    return Array.isArray(v) ? v.filter((d): d is number => Number.isInteger(d)) : [];
  } catch {
    return [];
  }
}

/**
 * The 15-minute cron's first GTG step: queues every connected user's GTG days that have ended (`dueGtgDays`) as pending
 * rows of strava_gtg_uploads, except for users who chose not to upload GTG days (strava_visibility.gtg 'off'). Whether a day
 * is uploaded or skipped (auto-upload off) is decided when it is sent, as for workouts. At most GTG_ENQUEUE_QUERIES
 * queries, however many users. Returns how many rows it queued.
 */
export async function enqueueEndedGtgDays(db: D1Database, now: number): Promise<number> {
  const sinceIso = new Date(now - (GTG_LOOKBACK_DAYS + 2) * DAY_MS).toISOString();
  const sinceDay = sinceIso.slice(0, 10);
  const connected = 'JOIN strava_connections c ON c.user_id = x.user_id AND c.needs_reconnect IS NULL';
  const [conns, programs, sets, queued] = await db.batch([
    db.prepare(`SELECT c.user_id, c.connected_at, s.timezone, s.preferences FROM strava_connections c
                LEFT JOIN user_settings s ON s.id = c.user_id AND s.user_id = c.user_id AND s.deleted_at IS NULL
                WHERE c.needs_reconnect IS NULL`),
    db.prepare(`SELECT x.user_id, x.id, x.window_start, x.window_end, x.interval_min, x.weekdays, x.active
                FROM gtg_programs x ${connected} WHERE x.deleted_at IS NULL`),
    db.prepare(`SELECT x.user_id, x.program_id, x.at FROM gtg_sets x ${connected}
                WHERE x.deleted_at IS NULL AND x.status = 'done' AND x.reps > 0 AND x.at >= ?`).bind(sinceIso),
    db.prepare(`SELECT x.user_id, x.gtg_day FROM strava_gtg_uploads x ${connected} WHERE x.gtg_day >= ?`).bind(sinceDay),
  ]);
  const group = <T extends { user_id: string }>(rows: T[]) => {
    const m = new Map<string, T[]>();
    for (const r of rows) m.set(r.user_id, [...(m.get(r.user_id) ?? []), r]);
    return m;
  };
  const programsBy = group(programs!.results as ProgramRow[]);
  const setsBy = group(sets!.results as SetRow[]);
  const queuedBy = group(queued!.results as QueuedRow[]);
  const createdAt = new Date(now).toISOString();
  const inserts: D1PreparedStatement[] = [];
  for (const c of conns!.results as ConnectionRow[]) {
    const userSets = setsBy.get(c.user_id);
    if (!userSets) continue;
    if (stravaVisibility(preferencesOf(c.preferences)).gtg === 'off') continue;   // not uploaded: no row either
    const days = dueGtgDays({
      now,
      timeZone: c.timezone && isTimeZone(c.timezone) ? c.timezone : DEFAULT_TIMEZONE,
      connectedAt: Date.parse(c.connected_at),
      programs: (programsBy.get(c.user_id) ?? []).map((p) => ({
        id: p.id, windowStart: p.window_start, windowEnd: p.window_end, intervalMin: p.interval_min,
        weekdays: weekdaysOf(p.weekdays), active: p.active === 1,
      })),
      doneSetsAt: userSets.map((s) => ({ programId: s.program_id, at: Date.parse(s.at) })).filter((s) => Number.isFinite(s.at)),
      existingDays: new Set((queuedBy.get(c.user_id) ?? []).map((q) => q.gtg_day)),
    });
    for (const day of days) {
      inserts.push(db.prepare(
        `INSERT INTO strava_gtg_uploads (id, user_id, gtg_day, status, attempts, next_attempt_at, created_at, updated_at)
         VALUES (?, ?, ?, 'pending', 0, ?, ?, ?) ON CONFLICT(user_id, gtg_day) DO NOTHING`,
      ).bind(uuidv7(now), c.user_id, day, now, createdAt, createdAt));
    }
  }
  if (inserts.length > 0) await db.batch(inserts);
  return inserts.length;
}
