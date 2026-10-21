import { localDateOf } from '../lib/zoned';
import { loadPlanSettings } from '../plans/settings';

/** Today's date (YYYY-MM-DD) in the athlete's timezone: what a task's due_on and a limitation's dates compare against. */
export async function todayLocal(db: D1Database, userId: string, now: number): Promise<string> {
  return localDateOf(now, (await loadPlanSettings(db, userId)).timezone);
}
