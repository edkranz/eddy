import type { NextTarget } from '../shared/training-state';
import { effectiveRir } from './params';
import { type ExerciseSession, isWorkingSet } from './sessions';
import type { EngineExercise, EngineSet, PlateInventory, TemplateTarget } from './types';

export const DEFAULT_RIR_TARGET = 2;
export const DEFAULT_REP_RANGE = { compound: { min: 6, max: 10 }, isolation: { min: 10, max: 15 } } as const;
export const UPPER_LOAD_PCT = 0.025;
export const LOWER_LOAD_PCT = 0.05;
export const BODYWEIGHT_ADD_KG = { upper: 2.5, lower: 5 } as const;
export const ASSIST_STEP_KG = 2.5;
export const HOLD_STEP_S = 2; // 1 rep ≈ 2 s isometric (Steven Low)
export const LOWER_BODY_MUSCLES: ReadonlySet<string> = new Set([
  'glutes', 'quads', 'hamstrings', 'adductors', 'abductors', 'calves',
]);

const round2 = (v: number) => Math.round(v * 100) / 100;

export function isLowerBody(ex: EngineExercise): boolean {
  return ex.muscles.some((m) => m.role === 'primary' && LOWER_BODY_MUSCLES.has(m.muscleId));
}

/** Load grid for rounding: barbell = bar + 2 × smallest plate steps; dumbbell 2.5; kettlebell 4; else 2.5. */
export function loadGrid(ex: EngineExercise, inv: PlateInventory): { base: number; step: number } {
  if (ex.equipment.includes('barbell')) {
    const sizes = inv.plates.filter((p) => p.count > 0 && p.kg > 0).map((p) => p.kg);
    const step = sizes.length > 0 ? 2 * Math.min(...sizes) : 2.5;
    return { base: inv.barKg, step };
  }
  if (ex.equipment.includes('kettlebell')) return { base: 0, step: 4 };
  return { base: 0, step: 2.5 };
}

/** max(nearest grid point to target, first grid point strictly above current). */
export function roundUpToGrid(current: number, target: number, grid: { base: number; step: number }): number {
  const { base, step } = grid;
  const nearest = base + Math.round((target - base) / step) * step;
  const nextAbove = base + (Math.floor((current - base) / step + 1e-9) + 1) * step;
  return round2(Math.max(nearest, nextAbove));
}

function argmin(values: number[]): number {
  let idx = 0;
  for (let i = 1; i < values.length; i++) if (values[i]! < values[idx]!) idx = i;
  return idx;
}

function repRange(ex: EngineExercise, t: TemplateTarget | undefined): { min: number; max: number } {
  if (t && t.repsMin !== null && t.repsMax !== null) return { min: t.repsMin, max: t.repsMax };
  return ex.mechanic === 'isolation' ? DEFAULT_REP_RANGE.isolation : DEFAULT_REP_RANGE.compound;
}

/**
 * Spec §7.3 double progression, from the LATEST session's working (normal/failure) sets.
 * Returns null for duration/distance exercises or when there are no working sets.
 */
export function nextTarget(
  ex: EngineExercise, sessions: ExerciseSession[], template: TemplateTarget | undefined, inv: PlateInventory,
): NextTarget | null {
  const latest = sessions.at(-1);
  if (!latest) return null;
  const work = latest.sets.filter(isWorkingSet);
  if (work.length === 0) return null;
  const rirTarget = template?.rirTarget ?? DEFAULT_RIR_TARGET;
  const meetsRir = (s: EngineSet) => effectiveRir(s.rir, s.type) >= rirTarget;
  const base: NextTarget = {
    action: 'repeat', weight_kg: null, added_kg: null, assist_kg: null, reps: null, hold_s: null,
    reps_min: null, reps_max: null, rir_target: rirTarget,
  };

  if (ex.trackingType === 'duration' || ex.trackingType === 'distance_duration') return null;

  if (ex.trackingType === 'hold' || ex.trackingType === 'hold_per_side') {
    const holds = work.map((s) => s.holdS ?? 0);
    const goal = template?.holdS ?? null;
    if (goal !== null && work.every((s) => (s.holdS ?? 0) >= goal && meetsRir(s))) {
      return { ...base, action: 'next_progression', hold_s: holds };
    }
    const next = [...holds];
    const i = argmin(next);
    next[i] = next[i]! + HOLD_STEP_S;
    return { ...base, action: 'add_hold', hold_s: next };
  }

  const range = repRange(ex, template);
  const lower = isLowerBody(ex);
  const external = ex.trackingType === 'weight_reps' || work.some((s) => s.weightKg !== null);
  let top: EngineSet[];
  if (external) {
    const topKg = Math.max(...work.map((s) => s.weightKg ?? 0));
    top = work.filter((s) => (s.weightKg ?? 0) === topKg);
  } else {
    const topAdded = Math.max(...work.map((s) => s.addedKg ?? 0));
    top = work.filter((s) => (s.addedKg ?? 0) === topAdded);
  }
  const reps = top.map((s) => s.reps ?? 0);
  const topKg = top[0]!.weightKg ?? 0;
  const added = top[0]!.addedKg ?? 0;
  const assist = Math.max(...top.map((s) => s.assistKg ?? 0));
  const loadFields = external
    ? { weight_kg: topKg }
    : { added_kg: added, assist_kg: assist > 0 ? assist : null };
  const withRange = { ...base, ...loadFields, reps_min: range.min, reps_max: range.max };
  const allAtMax = reps.every((r) => r >= range.max);

  if (allAtMax && top.every(meetsRir)) {
    const restart = top.map(() => range.min);
    if (external) {
      const pct = lower ? LOWER_LOAD_PCT : UPPER_LOAD_PCT;
      const weight = roundUpToGrid(topKg, topKg * (1 + pct), loadGrid(ex, inv));
      return { ...withRange, action: 'increase_load', weight_kg: weight, reps: restart };
    }
    if (assist > 0) {
      const next = round2(Math.max(0, assist - ASSIST_STEP_KG));
      return { ...withRange, action: 'reduce_assist', assist_kg: next > 0 ? next : null, reps: restart };
    }
    const step = lower ? BODYWEIGHT_ADD_KG.lower : BODYWEIGHT_ADD_KG.upper;
    return { ...withRange, action: 'increase_load', added_kg: round2(added + step), reps: restart };
  }
  if (allAtMax) return { ...withRange, action: 'repeat', reps };
  const next = [...reps];
  const i = argmin(next);
  next[i] = Math.min(range.max, next[i]! + 1);
  return { ...withRange, action: 'add_rep', reps: next };
}
