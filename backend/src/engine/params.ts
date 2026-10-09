import type { MuscleOverride, MuscleParams, SetType, TrainingStatus } from './types';

/** Bump whenever a constant or formula in engine/ changes. Stored with every snapshot. */
export const ENGINE_PARAMS_VERSION = 2; // 2: GTG sets use E(estimated RIR) and can count as hard sets (engine/gtg.ts)

export const HOUR_MS = 3_600_000;
export const DAY_MS = 24 * HOUR_MS;
export const RECOVERY_WINDOW_MS = 21 * DAY_MS;  // spec §7.1: only the last 21 days are summed
export const VOLUME_WINDOW_MS = 7 * DAY_MS;     // spec §7.2: rolling 7 days
export const NOVELTY_WINDOW_MS = 28 * DAY_MS;   // spec §7.1: "new" = no sets in the last 28 days
export const LOAD_WINDOW_MS = 56 * DAY_MS;      // 8 weeks: deload fallback rule needs 8 weekly blocks
export const POOL_B_TAU_H = 60;
export const READY_THRESHOLD_PCT = 90;
export const REBOUND_THRESHOLD_PCT = 70;
export const MISSING_RIR = 2;
export const HARD_SET_MAX_RIR = 4;
export const FAILURE_MULTIPLIER = 1.2;
export const DAMAGE_FRACTION = 0.3;
export const SIDE_FACTOR = 0.5;                  // one left or right row = half a set
export const ROLE_WEIGHT = { primary: 1, secondary: 0.5 } as const;
export const TAU_STATUS_MULTIPLIER: Record<TrainingStatus, number> = { trained: 0.85, untrained: 1.3 };

/** Valid ranges for user overrides. The iOS editor uses the same numbers. */
export const OVERRIDE_BOUNDS = {
  tauH: { min: 6, max: 168 },
  capacityC: { min: 1, max: 50 },
  weekly: { min: 0, max: 60 },
} as const;

// E(RIR): RIR0 1.0, 1 0.9, 2 0.8, 3 0.65, 4 0.5, 5+ 0.15
const EFFORT: readonly number[] = [1.0, 0.9, 0.8, 0.65, 0.5, 0.15];

/** RIR used by the engine: clamped to 0..5, rounded. Missing → 2, except a failure set, which is
 *  RIR 0 by definition (the same rule as M2's e1rm.effectiveRir). */
export function effectiveRir(rir: number | null, type?: SetType): number {
  if (rir === null || !Number.isFinite(rir)) return type === 'failure' ? 0 : MISSING_RIR;
  return Math.min(5, Math.max(0, Math.round(rir)));
}

export function effortFactor(rir: number | null, type?: SetType): number {
  return EFFORT[effectiveRir(rir, type)]!;
}

export function effectiveTauH(tauH: number, status: TrainingStatus): number {
  return tauH * TAU_STATUS_MULTIPLIER[status];
}

function within(v: number | null, b: { min: number; max: number }): v is number {
  return v !== null && Number.isFinite(v) && v >= b.min && v <= b.max;
}

/**
 * Apply overrides to the reference muscles. Invalid override values (out of bounds, NaN)
 * fall back to the reference value field by field. If the resulting max < min, both weekly
 * targets fall back. When several overrides exist for one muscle, the LAST one wins
 * (load.ts orders them by updated_at ascending).
 */
export function resolveMuscleParams(reference: MuscleParams[], overrides: MuscleOverride[]): MuscleParams[] {
  const byMuscle = new Map<string, MuscleOverride>();
  for (const o of overrides) byMuscle.set(o.muscleId, o);
  return reference.map((ref) => {
    const o = byMuscle.get(ref.id);
    if (!o) return { ...ref };
    let weeklyMin = within(o.weeklyMin, OVERRIDE_BOUNDS.weekly) ? o.weeklyMin : ref.weeklyMin;
    let weeklyMax = within(o.weeklyMax, OVERRIDE_BOUNDS.weekly) ? o.weeklyMax : ref.weeklyMax;
    if (weeklyMax < weeklyMin) {
      weeklyMin = ref.weeklyMin;
      weeklyMax = ref.weeklyMax;
    }
    return {
      id: ref.id,
      tauH: within(o.tauH, OVERRIDE_BOUNDS.tauH) ? o.tauH : ref.tauH,
      capacityC: within(o.capacityC, OVERRIDE_BOUNDS.capacityC) ? o.capacityC : ref.capacityC,
      weeklyMin,
      weeklyMax,
    };
  });
}
