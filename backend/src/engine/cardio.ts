// Cardio → set-equivalents (SE). Constants are heuristic (docs/research/training-science.md, "Cardio").
import type { EngineActivity } from './types';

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
