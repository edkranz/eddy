import {
  activityLoad, descentDamageSE, isHardOrLong, MEDIAN_PACE_LOOKBACK_MS, MS_PER_DAY, muscleWeights, paceSPerM, resolveHrParams,
  type HrSettingsRow, type LoadMethod,
} from '../engine/cardio';
import type { ActivityIntensity, ActivityType, EngineActivity } from '../engine/types';
import { ApiError } from '../lib/errors';
import { localDate } from '../lib/time';
import { daysBetween } from '../lib/zoned';
import { DEFAULT_TIMEZONE, isTimeZone } from '../plans/settings';
import { parseActivityMeta } from './dedupe';
import { loadActivityRows, toEngineActivity } from './repo';

export const MAX_ACTIVITY_RANGE_DAYS = 366;

export interface ActivitySummary {
  id: string;
  hk_uuid: string;
  type: ActivityType;
  local_date: string;
  started_at: string;
  ended_at: string;
  duration_min: number;
  distance_km: number | null;
  pace_min_per_km: number | null;
  hr_avg: number | null;
  hr_max: number | null;
  ascent_m: number | null;
  descent_m: number | null;
  intensity_override: ActivityIntensity | null;
  set_equivalents: number;
  descent_damage_se: number;
  load_method: LoadMethod;
  hard_or_long: boolean;
  affects_muscles: boolean;
  /** The Health app or device that recorded it (from the importer's meta), or null for older rows. */
  source_name: string | null;
  /** v1.1 §2: null when shown; otherwise the id of the activity or Eddy workout that this row duplicates. */
  duplicate_of: string | null;
}

const round = (v: number, dp: number): number => Math.round(v * 10 ** dp) / 10 ** dp;

function sourceName(meta: string | null): string | null {
  const m = parseActivityMeta(meta);
  const name = typeof m.source_name === 'string' && m.source_name ? m.source_name : m.device_name;
  return typeof name === 'string' && name ? name : null;
}

/**
 * Activities whose local start date (user time zone) is within [from, to], with engine-computed load. Duplicates
 * (v1.1 §2) are left out unless `includeDuplicates`; they never count toward another activity's median pace.
 */
export async function listActivities(
  db: D1Database,
  userId: string,
  from: string,
  to: string,
  now = Date.now(),
  opts: { includeDuplicates?: boolean } = {},
): Promise<ActivitySummary[]> {
  const span = daysBetween(from, to);
  if (span < 0) throw new ApiError(400, 'bad_request', `'from' (${from}) must be on or before 'to' (${to}).`);
  if (span > MAX_ACTIVITY_RANGE_DAYS) {
    throw new ApiError(400, 'bad_request', `the range ${from}..${to} is ${span} days; ask for at most ${MAX_ACTIVITY_RANGE_DAYS} days at a time`);
  }
  const settings = await db
    .prepare('SELECT timezone, sex, birth_year, hr_rest, hr_max FROM user_settings WHERE id = ? AND user_id = ? AND deleted_at IS NULL')
    .bind(userId, userId)
    .first<HrSettingsRow & { timezone: string | null }>();
  const tz = settings?.timezone && isTimeZone(settings.timezone) ? settings.timezone : DEFAULT_TIMEZONE;
  const hr = resolveHrParams(settings ?? null, now);
  // Local dates span UTC−12..UTC+14, so read a day either side; the median pace needs 90 days before `from`.
  const fromIso = new Date(Date.parse(`${from}T00:00:00Z`) - MEDIAN_PACE_LOOKBACK_MS - MS_PER_DAY).toISOString();
  const toIso = new Date(Date.parse(`${to}T00:00:00Z`) + 2 * MS_PER_DAY).toISOString();
  const rows = await loadActivityRows(db, userId, fromIso, toIso, { includeDuplicates: opts.includeDuplicates === true });
  const history = rows
    .filter((r) => r.duplicate_of === null)
    .map(toEngineActivity)
    .filter((a): a is EngineActivity => a !== null);

  const out: ActivitySummary[] = [];
  for (const row of rows) {
    const a = toEngineActivity(row);
    if (!a) continue;
    const day = localDate(row.started_at, tz);
    if (day < from || day > to) continue;
    const load = activityLoad(a, hr, history);
    const damage = descentDamageSE(a, history);
    const pace = paceSPerM(a);
    out.push({
      id: row.id,
      hk_uuid: row.hk_uuid,
      type: a.type,
      local_date: day,
      started_at: row.started_at,
      ended_at: row.ended_at,
      duration_min: round(load.minutes, 1),
      distance_km: a.distanceM == null ? null : round(a.distanceM / 1000, 2),
      pace_min_per_km: pace == null ? null : round((pace * 1000) / 60, 2),
      hr_avg: a.hrAvg,
      hr_max: a.hrMax,
      ascent_m: a.ascentM,
      descent_m: a.descentM,
      intensity_override: a.intensityOverride,
      set_equivalents: round(load.se, 2),
      descent_damage_se: round(damage, 6),
      load_method: load.method,
      hard_or_long: isHardOrLong(load),
      affects_muscles: Object.keys(muscleWeights(a.type)).length > 0 || damage > 0,
      source_name: sourceName(row.meta),
      duplicate_of: row.duplicate_of,
    });
  }
  return out;
}
