import { MEDIAN_PACE_LOOKBACK_MS } from '../engine/cardio';
import type { ActivityIntensity, ActivityType, EngineActivity } from '../engine/types';

export interface ActivityRow {
  id: string;
  hk_uuid: string;
  type: string;
  started_at: string;
  ended_at: string;
  distance_m: number | null;
  hr_avg: number | null;
  hr_max: number | null;
  ascent_m: number | null;
  descent_m: number | null;
  intensity_override: string | null;
  /** JSON text from the iOS importer (HealthKit source and device), or null. */
  meta: string | null;
  /** v1.1 §2: id of the activity or workout that hides this row, or null when it is shown. */
  duplicate_of: string | null;
}

const TYPES: ReadonlySet<string> = new Set<ActivityType>(['run', 'walk', 'cycle', 'swim', 'yoga', 'flexibility', 'other']);
const INTENSITIES: ReadonlySet<string> = new Set<ActivityIntensity>(['light', 'moderate', 'hard']);

const positive = (v: number | null): number | null => (v != null && Number.isFinite(v) && v > 0 ? v : null);
const nonNegative = (v: number | null): number | null => (v != null && Number.isFinite(v) && v >= 0 ? v : null);

/** Rows come from clients via sync, so every field is re-validated here. Returns null for unusable rows. */
export function toEngineActivity(r: ActivityRow): EngineActivity | null {
  const startedAt = Date.parse(r.started_at);
  const endedAt = Date.parse(r.ended_at);
  if (!Number.isFinite(startedAt) || !Number.isFinite(endedAt) || endedAt < startedAt) return null;
  return {
    id: r.id,
    type: TYPES.has(r.type) ? (r.type as ActivityType) : 'other',
    startedAt,
    endedAt,
    distanceM: positive(r.distance_m),
    hrAvg: positive(r.hr_avg),
    hrMax: positive(r.hr_max),
    ascentM: nonNegative(r.ascent_m),
    descentM: nonNegative(r.descent_m),
    intensityOverride: r.intensity_override != null && INTENSITIES.has(r.intensity_override) ? (r.intensity_override as ActivityIntensity) : null,
  };
}

/** Live activities starting within [fromIso, toIso]. Duplicates (duplicate_of set) are left out unless asked for. */
export async function loadActivityRows(
  db: D1Database,
  userId: string,
  fromIso: string,
  toIso: string,
  opts: { includeDuplicates?: boolean } = {},
): Promise<ActivityRow[]> {
  const duplicates = opts.includeDuplicates ? '' : ' AND duplicate_of IS NULL';
  const { results } = await db
    .prepare(
      `SELECT id, hk_uuid, type, started_at, ended_at, distance_m, hr_avg, hr_max, ascent_m, descent_m, intensity_override,
              meta, duplicate_of
         FROM activities
        WHERE user_id = ? AND deleted_at IS NULL AND started_at >= ? AND started_at <= ?${duplicates}
        ORDER BY started_at`,
    )
    .bind(userId, fromIso, toIso)
    .all<ActivityRow>();
  return results;
}

/** The 90-day history the engine needs: 21 days of events plus the median-pace lookback. Never includes duplicates. */
export async function loadEngineActivities(db: D1Database, userId: string, now: number): Promise<EngineActivity[]> {
  const rows = await loadActivityRows(db, userId, new Date(now - MEDIAN_PACE_LOOKBACK_MS).toISOString(), new Date(now).toISOString());
  return rows.map(toEngineActivity).filter((a): a is EngineActivity => a !== null);
}
