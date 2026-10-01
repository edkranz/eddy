import { HOUR_MS, POOL_B_TAU_H, READY_THRESHOLD_PCT, RECOVERY_WINDOW_MS, effectiveTauH } from './params';
import type { FatigueEvent, MuscleParams, TrainingStatus } from './types';

const READY_PRECISION_MS = 60_000;

/**
 * Spec §7.1: recovery_m(t) = 100 × max(0, 1 − (A_m(t) + B_m(t)) / C_m)
 *   A = Σ poolA·exp(−Δ/τ_eff),  τ_eff = τ × (0.85 trained | 1.3 untrained)
 *   B = Σ poolB·exp(−Δ/60h)
 * Only events with 0 ≤ Δ = t − at ≤ 21 days count.
 */
export function recoveryAt(events: FatigueEvent[], m: MuscleParams, t: number, status: TrainingStatus): number {
  const tauA = effectiveTauH(m.tauH, status) * HOUR_MS;
  const tauB = POOL_B_TAU_H * HOUR_MS;
  let load = 0;
  for (const e of events) {
    if (e.muscleId !== m.id) continue;
    const dt = t - e.at;
    if (dt < 0 || dt > RECOVERY_WINDOW_MS) continue;
    load += e.poolA * Math.exp(-dt / tauA) + e.poolB * Math.exp(-dt / tauB);
  }
  return 100 * Math.max(0, 1 - load / m.capacityC);
}

/**
 * Earliest t ≥ from at which recovery ≥ threshold, ignoring events after `from`.
 * Returns null when the muscle is already at or above the threshold at `from`.
 * Bisection to 1-minute precision; the answer is never earlier than the true time.
 */
export function readyAt(
  events: FatigueEvent[], m: MuscleParams, from: number, status: TrainingStatus,
  threshold: number = READY_THRESHOLD_PCT,
): number | null {
  const past = events.filter((e) => e.muscleId === m.id && e.at <= from);
  if (recoveryAt(past, m, from, status) >= threshold) return null;
  let lo = from;
  let hi = from + RECOVERY_WINDOW_MS + 1; // every past event has left the window → 100%
  while (hi - lo > READY_PRECISION_MS) {
    const mid = Math.floor((lo + hi) / 2);
    if (recoveryAt(past, m, mid, status) >= threshold) hi = mid;
    else lo = mid;
  }
  return hi;
}
