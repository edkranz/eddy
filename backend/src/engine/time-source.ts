import { localHhMm } from '../lib/zoned';
import type { TimeSource } from '../shared/plans';

/** How a warning message names the time a plan was projected at (#34 - Training time per weekday). */
export const TIME_SOURCE_LABEL: Readonly<Record<TimeSource, string>> = {
  start_time: 'plan start_time',
  weekly_schedule: 'weekly schedule',
  preferred_training_time: 'preferred_training_time',
};

/** " (weekly schedule)": appended after the time in a message; nothing when the caller did not say where the time came from. */
export const timeNote = (source: TimeSource | undefined): string => (source === undefined ? '' : ` (${TIME_SOURCE_LABEL[source]})`);

/** The `projected_at` (local HH:MM) and `time_source` a time-based warning carries; none without a source. */
export function timeFields(at: number, timezone: string, source: TimeSource | undefined): { projected_at?: string; time_source?: TimeSource } {
  return source === undefined ? {} : { projected_at: localHhMm(at, timezone), time_source: source };
}
