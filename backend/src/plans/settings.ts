import { loadSlotTimes, NO_SLOT_TIMES, slotTimeFor, type TimedKind } from '../coach/schedule';
import { isHhMm } from '../lib/zoned';
import type { TimeSource } from '../shared/plans';

export interface PlanSettings {
  timezone: string;
  preferredTrainingTime: string;
  /**
   * #34 - Training time per weekday: where a plan of `kind` without a start_time is placed on `date`. The weekly
   * schedule's time for that weekday and kind when it has one (and the settings were loaded with `schedule: true`),
   * else preferred_training_time.
   */
  slotTime(date: string, kind: TimedKind): { time: string; source: 'weekly_schedule' | 'preferred_training_time' };
}

/** A plan's local time: its own start_time when it has one, else `settings.slotTime`. */
export function resolvePlanTime(
  settings: PlanSettings, plan: { date: string; kind: TimedKind; startTime: string | null | undefined },
): { time: string; source: TimeSource } {
  if (plan.startTime && isHhMm(plan.startTime)) return { time: plan.startTime, source: 'start_time' };
  return settings.slotTime(plan.date, plan.kind);
}

export const DEFAULT_TIMEZONE = 'Australia/Sydney';
export const DEFAULT_TRAINING_TIME = '07:00';

/**
 * `schedule: true` also reads the weekly schedule's times (one more query) for `slotTime`; the callers that place plans
 * in time (plan validation, other-planned) ask for it, the many that only need the timezone do not.
 */
export async function loadPlanSettings(db: D1Database, userId: string, opts: { schedule?: boolean } = {}): Promise<PlanSettings> {
  const [row, slots] = await Promise.all([
    db
      .prepare('SELECT timezone, preferred_training_time FROM user_settings WHERE id = ? AND user_id = ? AND deleted_at IS NULL')
      .bind(userId, userId)
      .first<{ timezone: string | null; preferred_training_time: string | null }>(),
    opts.schedule ? loadSlotTimes(db, userId) : Promise.resolve(NO_SLOT_TIMES),
  ]);
  const preferredTrainingTime = row?.preferred_training_time && isHhMm(row.preferred_training_time) ? row.preferred_training_time : DEFAULT_TRAINING_TIME;
  return {
    timezone: row?.timezone && isTimeZone(row.timezone) ? row.timezone : DEFAULT_TIMEZONE,
    preferredTrainingTime,
    slotTime(date, kind) {
      const time = slotTimeFor(slots, date, kind);
      return time === null ? { time: preferredTrainingTime, source: 'preferred_training_time' } : { time, source: 'weekly_schedule' };
    },
  };
}

/** True when Intl knows the IANA zone (a bad stored value must not turn every plan call into a 500). */
export function isTimeZone(tz: string): boolean {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: tz });
    return true;
  } catch {
    return false;
  }
}
