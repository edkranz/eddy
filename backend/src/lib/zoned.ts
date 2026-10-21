import { localDate, localToUtcIso, tzOffsetMs } from './time';

const LOCAL_DATE = /^\d{4}-\d{2}-\d{2}$/;
const HH_MM = /^([01]\d|2[0-3]):[0-5]\d$/;
const DAY_MS = 86_400_000;
const HOUR_MS = 3_600_000;

export function isLocalDate(s: string): boolean {
  if (!LOCAL_DATE.test(s)) return false;
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
}

export function isHhMm(s: string): boolean {
  return HH_MM.test(s);
}

export function addDays(date: string, days: number): string {
  const d = new Date(`${date}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

export function daysBetween(from: string, to: string): number {
  return Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / DAY_MS);
}

/**
 * Epoch ms of the wall-clock time `hhmm` on local `date` in `timeZone` (M1's `localToUtcIso` does the DST maths).
 * A time inside a DST gap moves forward by the gap (02:30 on a spring-forward day is 03:30).
 */
export function zonedDateTimeToEpoch(date: string, hhmm: string, timeZone: string): number {
  const iso = localToUtcIso(`${date}T${hhmm}`, timeZone);
  if (iso === null) throw new Error(`zonedDateTimeToEpoch: malformed ${date} ${hhmm}`);
  return Date.parse(iso);
}

/** "Thu, 1 Oct, 07:00" in the user's timezone, for warning messages. */
export function formatLocal(epoch: number, timeZone: string): string {
  return new Intl.DateTimeFormat('en-AU', {
    timeZone, weekday: 'short', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
  }).format(new Date(epoch));
}

/** "07:00": the wall-clock time of `epoch` in the user's timezone, 24 h. */
export function localHhMm(epoch: number, timeZone: string): string {
  return new Intl.DateTimeFormat('en-GB', { timeZone, hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(new Date(epoch));
}

/** 'HH:MM' (24h, two digits each) → minutes after midnight, else null. */
export function parseHhmm(s: string): number | null {
  const match = HH_MM.exec(s);
  return match ? Number(s.slice(0, 2)) * 60 + Number(s.slice(3, 5)) : null;
}

/** The local calendar date of epoch ms `epochMs` in `timeZone`. */
export function localDateOf(epochMs: number, timeZone: string): string {
  return localDate(new Date(epochMs).toISOString(), timeZone);
}

/** ISO weekday of a local date: 1 = Monday … 7 = Sunday. */
export function isoWeekday(date: string): number {
  const w = new Date(`${date}T00:00:00Z`).getUTCDay();
  return w === 0 ? 7 : w;
}

/**
 * M8: epoch ms of wall time `minutes` after midnight on `date` in `timeZone`, or null when that wall time does not
 * exist (spring-forward gap). A repeated wall time (fall-back) gives its first occurrence, like iOS `.first`.
 * Unlike `zonedDateTimeToEpoch`, a gap time is not moved forward: GTG prompts skip it.
 */
export function wallTimeToEpoch(date: string, minutes: number, timeZone: string): number | null {
  const [y, m, d] = date.split('-').map(Number) as [number, number, number];
  const naive = Date.UTC(y, m - 1, d, Math.floor(minutes / 60), minutes % 60, 0);
  const candidates = new Set<number>();
  for (const probe of [naive - 12 * HOUR_MS, naive, naive + 12 * HOUR_MS]) {
    candidates.add(naive - tzOffsetMs(probe, timeZone));
  }
  const valid = [...candidates].filter((c) => c + tzOffsetMs(c, timeZone) === naive).sort((a, b) => a - b);
  return valid[0] ?? null;
}

/**
 * Notifications §6.1: epoch ms of a planned session at local `hhmm` on `date`. A repeated wall time (fall-back) takes
 * its first occurrence; a time inside a DST gap moves forward by the gap (02:30 on Sydney's or New York's
 * spring-forward day is 03:30). The iOS `PlanTime.instant` follows the same rule (shared fixtures in tests).
 */
export function planStartEpoch(date: string, hhmm: string, timeZone: string): number {
  const minutes = parseHhmm(hhmm);
  if (minutes === null) throw new Error(`planStartEpoch: malformed ${hhmm}`);
  const exact = wallTimeToEpoch(date, minutes, timeZone);
  if (exact !== null) return exact;
  // In a gap: read the wall time with the offset in force before the transition, which lands `gap` later.
  const [y, m, d] = date.split('-').map(Number) as [number, number, number];
  const naive = Date.UTC(y, m - 1, d, Math.floor(minutes / 60), minutes % 60, 0);
  return naive - tzOffsetMs(naive - DAY_MS, timeZone);
}
