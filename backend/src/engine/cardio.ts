// Cardio → set-equivalents (SE). Constants are heuristic (docs/research/training-science.md, "Cardio").
import type { ActivityIntensity, EngineActivity } from './types';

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
