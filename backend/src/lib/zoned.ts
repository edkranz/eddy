import { localToUtcIso } from './time';

const LOCAL_DATE = /^\d{4}-\d{2}-\d{2}$/;
const HH_MM = /^([01]\d|2[0-3]):[0-5]\d$/;
const DAY_MS = 86_400_000;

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
