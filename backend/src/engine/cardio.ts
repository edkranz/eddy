// Cardio → set-equivalents (SE). Constants are heuristic (docs/research/training-science.md, "Cardio").
import type { Activities7d } from '../shared/training-state';
import type { ActivityIntensity, ActivityType, EngineActivity, EngineInput, FatigueEvent } from './types';

export const MS_PER_MIN = 60_000;
export const MS_PER_HOUR = 3_600_000;
export const MS_PER_DAY = 86_400_000;

export type Sex = 'male' | 'female';

/** Banister TRIMP = minutes × HRr × a·e^(b·HRr). A null sex uses the male constants. */
export const TRIMP_CONSTANTS: Readonly<Record<Sex, { a: number; b: number }>> = {
  male: { a: 0.64, b: 1.92 },
  female: { a: 0.86, b: 1.67 },
};
/** SE = TRIMP / 30. */
export const TRIMP_PER_SE = 30;

export function durationMin(a: Pick<EngineActivity, 'startedAt' | 'endedAt'>): number {
  return Math.max(0, (a.endedAt - a.startedAt) / MS_PER_MIN);
}

/**
 * Heart-rate reserve fraction, clamped to [0, 1].
 * Null when an input is missing, when max <= rest, or when the average is at or below resting (a sensor glitch),
 * so callers fall back to pace or the default band instead of scoring the session as zero.
 */
export function heartRateReserve(hrAvg: number | null, hrRest: number | null, hrMax: number | null): number | null {
  if (hrAvg == null || hrRest == null || hrMax == null) return null;
  if (!Number.isFinite(hrAvg) || !Number.isFinite(hrRest) || !Number.isFinite(hrMax)) return null;
  if (hrMax <= hrRest || hrAvg <= hrRest) return null;
  return Math.min(1, (hrAvg - hrRest) / (hrMax - hrRest));
}

export function banisterTrimp(minutes: number, hrr: number, sex: Sex | null): number {
  const { a, b } = TRIMP_CONSTANTS[sex ?? 'male'];
  return minutes * hrr * a * Math.exp(b * hrr);
}

/** 208 − 0.7 × age (Tanaka). Age uses the UTC calendar year of `now`; null outside 10–100 years. */
export function defaultHrMax(birthYear: number | null, now: number): number | null {
  if (birthYear == null) return null;
  const age = new Date(now).getUTCFullYear() - birthYear;
  if (age < 10 || age > 100) return null;
  return 208 - 0.7 * age;
}

/** The user_settings columns the HR model reads. */
export interface HrSettingsRow {
  hr_rest: number | null;
  hr_max: number | null;
  birth_year: number | null;
  sex: string | null;
}

export interface HrParams {
  hrRest: number | null;
  hrMax: number | null;
  sex: Sex | null;
}

export function resolveHrParams(s: HrSettingsRow | null, now: number): HrParams {
  const sex: Sex | null = s?.sex === 'male' || s?.sex === 'female' ? s.sex : null;
  const hrRest = s?.hr_rest != null && s.hr_rest > 0 ? s.hr_rest : null;
  const hrMax = s?.hr_max != null && s.hr_max > 0 ? s.hr_max : defaultHrMax(s?.birth_year ?? null, now);
  return { hrRest, hrMax, sex };
}

/** No-HR intensity factors (IF): SE = (minutes/10) × IF. */
export const INTENSITY_FACTOR = { easy: 0.3, steady: 0.5, tempo: 0.75, intervals: 1.0 } as const;
export type IntensityBand = keyof typeof INTENSITY_FACTOR;

/** User override → band. The override replaces the computed intensity, including TRIMP. */
export const OVERRIDE_BAND: Readonly<Record<ActivityIntensity, IntensityBand>> = {
  light: 'easy',
  moderate: 'steady',
  hard: 'tempo',
};

/** ratio = this pace / the user's median pace for the type (s per m; lower is faster). Heuristic. */
export function bandForPaceRatio(ratio: number): IntensityBand {
  if (ratio >= 0.96) return 'easy';
  if (ratio >= 0.9) return 'steady';
  if (ratio >= 0.8) return 'tempo';
  return 'intervals';
}

export const MEDIAN_PACE_MIN_SAMPLES = 3;
export const MEDIAN_PACE_LOOKBACK_MS = 90 * MS_PER_DAY;
export const LONG_ACTIVITY_MIN = 90;
export const LONG_ACTIVITY_MULTIPLIER = 1.25;
/** "Hard" for activities_7d and interference: SE >= 3 (or longer than 90 min). */
export const HARD_SE = 3;

export function paceSPerM(a: Pick<EngineActivity, 'startedAt' | 'endedAt' | 'distanceM'>): number | null {
  if (a.distanceM == null || !(a.distanceM > 0)) return null;
  const seconds = (a.endedAt - a.startedAt) / 1000;
  return seconds > 0 ? seconds / a.distanceM : null;
}

/** Median pace of earlier same-type activities in the 90 days before `a`; null with fewer than 3 samples. */
export function medianPace(history: readonly EngineActivity[], a: EngineActivity): number | null {
  const paces = history
    .filter((h) => h.id !== a.id && h.type === a.type && h.startedAt < a.startedAt && h.startedAt >= a.startedAt - MEDIAN_PACE_LOOKBACK_MS)
    .map(paceSPerM)
    .filter((p): p is number => p != null)
    .sort((x, y) => x - y);
  if (paces.length < MEDIAN_PACE_MIN_SAMPLES) return null;
  const mid = Math.floor(paces.length / 2);
  return paces.length % 2 === 1 ? paces[mid]! : (paces[mid - 1]! + paces[mid]!) / 2;
}

export type LoadMethod = 'override' | 'trimp' | 'pace' | 'default';

export interface ActivityLoad {
  se: number;
  method: LoadMethod;
  band: IntensityBand | null;
  trimp: number | null;
  minutes: number;
  long: boolean;
}

export function activityLoad(a: EngineActivity, hr: HrParams, history: readonly EngineActivity[]): ActivityLoad {
  const minutes = durationMin(a);
  const long = minutes > LONG_ACTIVITY_MIN;
  const mult = long ? LONG_ACTIVITY_MULTIPLIER : 1;
  const byBand = (band: IntensityBand, method: LoadMethod): ActivityLoad => ({
    se: (minutes / 10) * INTENSITY_FACTOR[band] * mult, method, band, trimp: null, minutes, long,
  });

  if (a.intensityOverride) return byBand(OVERRIDE_BAND[a.intensityOverride], 'override');

  const hrr = heartRateReserve(a.hrAvg, hr.hrRest, hr.hrMax);
  if (hrr != null) {
    const trimp = banisterTrimp(minutes, hrr, hr.sex);
    return { se: (trimp / TRIMP_PER_SE) * mult, method: 'trimp', band: null, trimp, minutes, long };
  }

  const pace = paceSPerM(a);
  const median = pace == null ? null : medianPace(history, a);
  if (pace != null && median != null) return byBand(bandForPaceRatio(pace / median), 'pace');

  return byBand('steady', 'default');
}

export function isHardOrLong(load: ActivityLoad): boolean {
  return load.se >= HARD_SE || load.long;
}

type Weights = Readonly<Record<string, number>>;

function scaled(w: Weights, k: number): Weights {
  return Object.fromEntries(Object.entries(w).map(([m, v]) => [m, v * k]));
}

export const RUN_WEIGHTS: Weights = { calves: 1.0, quads: 0.8, glutes: 0.6, hamstrings: 0.5, hip_flexors: 0.5 };
export const CYCLE_BASE_WEIGHTS: Weights = { quads: 1.0, glutes: 0.6, hamstrings: 0.3, calves: 0.3, hip_flexors: 0.3 };
export const CYCLE_SCALE = 0.7;
export const WALK_SCALE = 0.3;
export const CYCLE_WEIGHTS: Weights = scaled(CYCLE_BASE_WEIGHTS, CYCLE_SCALE);
export const WALK_WEIGHTS: Weights = scaled(RUN_WEIGHTS, WALK_SCALE);
const NO_WEIGHTS: Weights = {};

export function muscleWeights(type: ActivityType): Weights {
  switch (type) {
    case 'run': return RUN_WEIGHTS;
    case 'cycle': return CYCLE_WEIGHTS;
    case 'walk': return WALK_WEIGHTS;
    default: return NO_WEIGHTS;
  }
}

/** Eccentric descent damage applies to running and walking/hiking only. */
export const DESCENT_TYPES: ReadonlySet<ActivityType> = new Set<ActivityType>(['run', 'walk']);
export const DESCENT_SE_PER_100M = 0.5;
export const DESCENT_SPLIT: Weights = { quads: 0.7, calves: 0.3 };
export const HILLY_DESCENT_M = 100;
export const REPEATED_BOUT_WINDOW_MS = 14 * MS_PER_DAY;
export const REPEATED_BOUT_FULL_COUNT = 3;
export const REPEATED_BOUT_MAX_REDUCTION = 0.5;
/** Events older than this have decayed to negligible (spec §7.1). */
export const EVENT_WINDOW_MS = 21 * MS_PER_DAY;

/** Descent in metres; when Health gives only ascent, assume descent = ascent. */
export function effectiveDescentM(a: Pick<EngineActivity, 'ascentM' | 'descentM'>): number {
  const d = a.descentM ?? a.ascentM ?? 0;
  return Number.isFinite(d) && d > 0 ? d : 0;
}

/** 1 − 0.5 × min(n, 3)/3, where n = hilly run/walk sessions in the 14 days before `a`. */
export function repeatedBoutFactor(a: EngineActivity, all: readonly EngineActivity[]): number {
  const n = all.filter(
    (o) =>
      o.id !== a.id &&
      DESCENT_TYPES.has(o.type) &&
      o.startedAt < a.startedAt &&
      o.startedAt >= a.startedAt - REPEATED_BOUT_WINDOW_MS &&
      effectiveDescentM(o) >= HILLY_DESCENT_M,
  ).length;
  return 1 - (REPEATED_BOUT_MAX_REDUCTION * Math.min(n, REPEATED_BOUT_FULL_COUNT)) / REPEATED_BOUT_FULL_COUNT;
}

export function descentDamageSE(a: EngineActivity, all: readonly EngineActivity[]): number {
  if (!DESCENT_TYPES.has(a.type)) return 0;
  const d = effectiveDescentM(a);
  if (d === 0) return 0;
  return DESCENT_SE_PER_100M * (d / 100) * repeatedBoutFactor(a, all);
}

export function activityEvents(input: EngineInput): FatigueEvent[] {
  const hr: HrParams = { hrRest: input.hrRest, hrMax: input.hrMax, sex: input.sex };
  const events: FatigueEvent[] = [];
  for (const a of input.activities) {
    if (a.startedAt > input.now || a.endedAt < input.now - EVENT_WINDOW_MS) continue;
    const weights = muscleWeights(a.type);
    const hasWeights = Object.keys(weights).length > 0;
    const damage = descentDamageSE(a, input.activities);
    if (!hasWeights && damage === 0) continue;
    const se = hasWeights ? activityLoad(a, hr, input.activities).se : 0;
    const at = Math.min(a.endedAt, input.now);
    const muscles = new Set([...Object.keys(weights), ...(damage > 0 ? Object.keys(DESCENT_SPLIT) : [])]);
    for (const muscleId of muscles) {
      const poolA = se * (weights[muscleId] ?? 0);
      const poolB = damage * (DESCENT_SPLIT[muscleId] ?? 0);
      if (poolA === 0 && poolB === 0) continue;
      events.push({ at, muscleId, poolA, poolB, hardSets: 0 });
    }
  }
  return events.sort((x, y) => x.at - y.at);
}

export type { Activities7d };

/**
 * run_km and run_min: runs started in the last 7 × 24h.
 * last_hard_run_at: start of the latest hard or long run in all loaded history (load.ts loads 90 days).
 */
export function activitiesSummary7d(input: EngineInput): Activities7d {
  const hr: HrParams = { hrRest: input.hrRest, hrMax: input.hrMax, sex: input.sex };
  const from = input.now - 7 * MS_PER_DAY;
  let meters = 0;
  let minutes = 0;
  let lastHard: number | null = null;
  for (const a of input.activities) {
    if (a.type !== 'run' || a.startedAt > input.now) continue;
    if (a.startedAt >= from) {
      meters += a.distanceM ?? 0;
      minutes += durationMin(a);
    }
    if ((lastHard == null || a.startedAt > lastHard) && isHardOrLong(activityLoad(a, hr, input.activities))) lastHard = a.startedAt;
  }
  return {
    run_km: Math.round(meters / 100) / 10,
    run_min: Math.round(minutes),
    last_hard_run_at: lastHard == null ? null : new Date(lastHard).toISOString(),
  };
}
