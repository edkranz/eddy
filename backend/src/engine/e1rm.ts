/**
 * Pure e1RM helpers (spec §7.3, training-science.md "e1RM", calisthenics-progressions.md "Bodyweight load").
 * No I/O. Shared by GET /v1/exercises/:id/progress (M2) and the training engine (M3).
 * The Swift mirror is ios/Eddy/Features/History/Logic/E1RM.swift; both are tested against __fixtures__/e1rm.json.
 */

export type TrackingType =
  | 'weight_reps' | 'bodyweight_reps' | 'hold' | 'reps_per_side' | 'hold_per_side' | 'duration' | 'distance_duration';
export type SetType = 'warmup' | 'normal' | 'drop' | 'failure' | 'negative';

export const E1RM_MAX_REPS = 10;
export const DEFAULT_RIR = 2;
export const MAX_RIR = 5;

export interface LoadSet {
  type: SetType;
  weightKg: number | null;
  addedKg: number | null;
  assistKg: number | null;
  reps: number | null;
  rir: number | null;
}

export interface LoadContext {
  trackingType: TrackingType;
  bwFactor: number | null;
  /** Body weight at the time of the set; null when the user has never logged one. */
  bodyweightKg: number | null;
}

export interface EffectiveLoad { kg: number; approximate: boolean }
export interface E1rm { value: number; loadKg: number; approximate: boolean }
export interface BodyweightPoint { at: number; kg: number }

/** Sets that count for e1RM and PRs. Warm-ups and eccentric-only negatives do not. */
export function isE1rmEligible(type: SetType): boolean {
  return type === 'normal' || type === 'failure' || type === 'drop';
}

/** External load moved by one rep, or null when it cannot be known. Assisted sets are approximate. */
export function effectiveLoad(set: LoadSet, ctx: LoadContext): EffectiveLoad | null {
  switch (ctx.trackingType) {
    case 'weight_reps':
    case 'reps_per_side': {
      const w = set.weightKg;
      return w != null && w > 0 ? { kg: w, approximate: false } : null;
    }
    case 'bodyweight_reps': {
      const bw = ctx.bodyweightKg;
      const factor = ctx.bwFactor;
      if (bw == null || bw <= 0 || factor == null || factor <= 0) return null;
      const assist = set.assistKg ?? 0;
      const kg = bw * factor + (set.addedKg ?? 0) - assist;
      return kg > 0 ? { kg, approximate: assist > 0 } : null;
    }
    default:
      return null;
  }
}

/** RIR used by Epley: logged RIR clamped to 0..5; missing = 0 for failure sets, otherwise 2 (spec §7.1). */
export function effectiveRir(set: Pick<LoadSet, 'rir' | 'type'>): number {
  if (set.rir != null) return Math.min(MAX_RIR, Math.max(0, Math.round(set.rir)));
  return set.type === 'failure' ? 0 : DEFAULT_RIR;
}

/** Epley with RIR: load × (1 + (reps + RIR)/30), only for 1..10 reps. */
export function e1rm(set: LoadSet, ctx: LoadContext): E1rm | null {
  if (!isE1rmEligible(set.type)) return null;
  const reps = set.reps;
  if (reps == null || !Number.isInteger(reps) || reps < 1 || reps > E1RM_MAX_REPS) return null;
  const load = effectiveLoad(set, ctx);
  if (!load) return null;
  const value = load.kg * (1 + (reps + effectiveRir(set)) / 30);
  return { value, loadKg: load.kg, approximate: load.approximate };
}

/**
 * Body weight at `at`: the latest point at or before it, or the earliest point when `at` precedes all of them.
 * `points` must be sorted by `at` ascending.
 */
export function bodyweightAt(points: readonly BodyweightPoint[], at: number): number | null {
  const first = points[0];
  if (!first) return null;
  let result = first.kg;
  for (const p of points) {
    if (p.at <= at) result = p.kg;
    else break;
  }
  return result;
}

export function round1(x: number): number {
  return Math.round(x * 10) / 10;
}
