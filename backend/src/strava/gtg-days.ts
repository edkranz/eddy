// GTG days on Strava (#25 - GTG days on Strava, spec §5): which of a user's grease-the-groove days have ended and can be
// uploaded as one activity. Pure; the 15-minute cron reads the rows and queues what this returns.
import { gtgGrid } from '../engine/gtg-schedule';
import { addDays, localDateOf, planStartEpoch } from '../lib/zoned';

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
