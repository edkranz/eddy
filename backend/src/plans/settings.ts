import { isHhMm } from '../lib/zoned';

export interface PlanSettings { timezone: string; preferredTrainingTime: string }

export const DEFAULT_TIMEZONE = 'Australia/Sydney';
export const DEFAULT_TRAINING_TIME = '07:00';

export async function loadPlanSettings(db: D1Database, userId: string): Promise<PlanSettings> {
  const row = await db
    .prepare('SELECT timezone, preferred_training_time FROM user_settings WHERE id = ? AND user_id = ? AND deleted_at IS NULL')
    .bind(userId, userId)
    .first<{ timezone: string | null; preferred_training_time: string | null }>();
  return {
    timezone: row?.timezone && isTimeZone(row.timezone) ? row.timezone : DEFAULT_TIMEZONE,
    preferredTrainingTime: row?.preferred_training_time && isHhMm(row.preferred_training_time) ? row.preferred_training_time : DEFAULT_TRAINING_TIME,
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
