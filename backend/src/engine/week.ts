import { localDate } from '../lib/time';

/** Monday (ISO week start) of a local calendar date `YYYY-MM-DD`. */
export function weekStartOf(localYmd: string): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(localYmd);
  if (!m) throw new Error(`invalid local date: ${localYmd}`);
  const t = Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
  const daysSinceMonday = (new Date(t).getUTCDay() + 6) % 7;
  return new Date(t - daysSinceMonday * 86_400_000).toISOString().slice(0, 10);
}

/** Monday of the week containing `iso` in the user's timezone. */
export function localWeekStart(iso: string, timezone: string): string {
  return weekStartOf(localDate(iso, timezone));
}
