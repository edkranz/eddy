import { roundUpToLoads } from '../shared/available-loads';
import type { ExerciseSettings } from '../shared/exercise-settings';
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
/** A loaded hold adds time up to this cap (a template's hold_s_max overrides it), then adds load and starts again. */
export const LOADED_HOLD_CAP_S = 45;
/** Equipment that puts external weight in the hand or on the body; a pull-up bar, rings or a box does not. */
const LOAD_EQUIPMENT: ReadonlySet<string> = new Set([
  'barbell', 'ez_bar', 'dumbbell', 'kettlebell', 'cable', 'machine', 'trap_bar', 'landmine', 'sled',
]);
export const LOWER_BODY_MUSCLES: ReadonlySet<string> = new Set([
  'glutes', 'quads', 'hamstrings', 'adductors', 'abductors', 'calves',
]);

const round2 = (v: number) => Math.round(v * 100) / 100;

export function isLowerBody(ex: EngineExercise): boolean {
  return ex.muscles.some((m) => m.role === 'primary' && LOWER_BODY_MUSCLES.has(m.muscleId));
}

/** user_settings.dumbbell_increment_kg default: dumbbells usually step 2 kg apart. */
export const DEFAULT_DUMBBELL_INCREMENT_KG = 2;

/** The step of a loaded bar: 2 × the smallest plate the user owns (a plate goes on each side), 2.5 with no plates. */
function plateStep(inv: PlateInventory): number {
  const sizes = inv.plates.filter((p) => p.count > 0 && p.kg > 0).map((p) => p.kg);
  return sizes.length > 0 ? 2 * Math.min(...sizes) : 2.5;
}

/** user_settings.cable_increment_kg / machine_increment_kg default: a stack steps 2.5 kg. */
export const DEFAULT_STACK_INCREMENT_KG = 2.5;

/**
 * Load grid for rounding, first match wins:
 * 1. the exercise's own `load_increment_kg` (a step on the logged total; a barbell still starts from the bar);
 * 2. cable → the user's cable step (2.5); machine → the user's machine step (2.5);
 * 3. ez_bar → the barbell's plate step, from 0 because an EZ bar's own weight is not the Olympic bar's;
 * 4. barbell = bar + 2 × smallest plate steps; dumbbell = 2 × the per-dumbbell increment, because dumbbell weights are
 *    logged as the total of both dumbbells (16 + 16 = 32 → 36 with 2 kg steps); kettlebell 4; else 2.5.
 */
export function loadGrid(ex: EngineExercise, inv: PlateInventory, settings?: ExerciseSettings): { base: number; step: number } {
  if (settings?.loadIncrementKg != null && settings.loadIncrementKg > 0) {
    return { base: ex.equipment.includes('barbell') ? inv.barKg : 0, step: settings.loadIncrementKg };
  }
  // A step must be above 0: 0 would make the grid NaN (sync refuses one, but a stored row may predate that check).
  const stack = (kg: number | undefined) => (kg !== undefined && kg > 0 ? kg : DEFAULT_STACK_INCREMENT_KG);
  if (ex.equipment.includes('cable')) return { base: 0, step: stack(inv.cableIncrementKg) };
  if (ex.equipment.includes('machine')) return { base: 0, step: stack(inv.machineIncrementKg) };
  if (ex.equipment.includes('ez_bar') && !ex.equipment.includes('barbell')) return { base: 0, step: plateStep(inv) };
  if (ex.equipment.includes('barbell')) return { base: inv.barKg, step: plateStep(inv) };
  if (ex.equipment.includes('dumbbell')) {
    const inc = inv.dumbbellIncrementKg;
    return { base: 0, step: 2 * (inc !== undefined && inc > 0 ? inc : DEFAULT_DUMBBELL_INCREMENT_KG) };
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

/**
 * The load an increase_load step lands on. With `available` (the sorted loads the athlete's profile has for this
 * exercise, #42) it is one of them; without, the exercise's load grid. null = the loads are topped out.
 */
function increasedLoad(
  ex: EngineExercise, inv: PlateInventory, settings: ExerciseSettings | undefined, topKg: number, available: readonly number[] | null | undefined,
): number | null {
  const target = topKg * (1 + (isLowerBody(ex) ? LOWER_LOAD_PCT : UPPER_LOAD_PCT));
  if (available && available.length > 0) return roundUpToLoads(available, topKg, target);
  return roundUpToGrid(topKg, target, loadGrid(ex, inv, settings));
}

function argmin(values: number[]): number {
  let idx = 0;
  for (let i = 1; i < values.length; i++) if (values[i]! < values[idx]!) idx = i;
  return idx;
}

const minOrNull = (a: number | null, b: number | null) => (a === null ? b : b === null ? a : Math.min(a, b));
const maxOrNull = (a: number | null, b: number | null) => (a === null ? b : b === null ? a : Math.max(a, b));

/** One logical set from a left row and a right row: the weaker side counts (fewer reps, shorter hold,
 *  lower RIR, lighter load, more assistance). */
function mergeSides(a: EngineSet, b: EngineSet): EngineSet {
  return {
    ...a,
    side: null,
    type: a.type === 'failure' || b.type === 'failure' ? 'failure' : a.type,
    weightKg: minOrNull(a.weightKg, b.weightKg),
    addedKg: minOrNull(a.addedKg, b.addedKg),
    assistKg: maxOrNull(a.assistKg, b.assistKg),
    reps: minOrNull(a.reps, b.reps),
    holdS: minOrNull(a.holdS, b.holdS),
    rir: Math.min(effectiveRir(a.rir, a.type), effectiveRir(b.rir, b.type)),
    rirEstimated: a.rirEstimated || b.rirEstimated,
  };
}

/**
 * Per-side rows (side = left|right) are halves of one set: the k-th left row pairs with the k-th right
 * row, in workout order, so a 3-set unilateral exercise yields 3 targets, not 6. A row without a
 * partner stays a set of its own. Rows with side = null pass through unchanged.
 */
export function pairSides(sets: EngineSet[]): EngineSet[] {
  const out: EngineSet[] = [];
  const open: Record<'left' | 'right', number[]> = { left: [], right: [] }; // indexes into out
  for (const s of sets) {
    if (s.side === null) {
      out.push(s);
      continue;
    }
    const other = s.side === 'left' ? 'right' : 'left';
    const i = open[other].shift();
    if (i === undefined) {
      open[s.side].push(out.length);
      out.push(s);
    } else {
      out[i] = mergeSides(out[i]!, s);
    }
  }
  return out;
}

type RepRangeSource = NextTarget['rep_range_source'];

/**
 * Rep range precedence (spec §9): the exercise's own setting, then the newest plan or routine doc, then the default.
 * A setting that sets one bound only takes the other bound from the lower sources; when that crosses, the bound the
 * athlete set wins and the other follows it.
 */
function repRange(
  ex: EngineExercise, t: TemplateTarget | undefined, settings: ExerciseSettings | undefined,
): { min: number; max: number; source: RepRangeSource } {
  let range: { min: number; max: number };
  let source: RepRangeSource;
  if (t && t.repsMin !== null && t.repsMax !== null) {
    range = { min: t.repsMin, max: t.repsMax };
    source = 'template';
  } else {
    range = ex.mechanic === 'isolation' ? DEFAULT_REP_RANGE.isolation : DEFAULT_REP_RANGE.compound;
    source = 'default';
  }
  const setMin = settings?.repsMin ?? null;
  const setMax = settings?.repsMax ?? null;
  if (setMin === null && setMax === null) return { ...range, source };
  let min = setMin ?? range.min;
  let max = setMax ?? range.max;
  if (min > max) {
    if (setMin !== null) max = min;
    else min = max;
  }
  return { min, max, source: 'exercise_setting' };
}

const isHoldTracking = (ex: EngineExercise) => ex.trackingType === 'hold' || ex.trackingType === 'hold_per_side';

/**
 * Working (normal/failure) sets of the latest session that has any with a rep count (or a hold time, for holds).
 * Sets with no reps, such as negatives Hevy logged as timed sets, cannot seed a rep target, so they are skipped
 * and an all-timed session falls back to the one before it.
 */
function latestWorkingSets(ex: EngineExercise, sessions: ExerciseSession[]): EngineSet[] {
  const counts = isHoldTracking(ex) ? (s: EngineSet) => (s.holdS ?? 0) > 0 : (s: EngineSet) => (s.reps ?? 0) > 0;
  for (let i = sessions.length - 1; i >= 0; i--) {
    const work = pairSides(sessions[i]!.sets.filter((s) => isWorkingSet(s) && counts(s)));
    if (work.length > 0) return work;
  }
  return [];
}

/**
 * A loaded hold (a weighted carry or hold) progresses like double progression with time as the reps: +2 s on the
 * shortest hold until every top-load hold reaches the cap (the template's hold_s_max, else 45 s), then the load steps up
 * on the exercise's load grid and the holds restart at the template's hold_s, else 75% of the cap rounded to 5 s.
 */
function loadedHoldTarget(
  ex: EngineExercise, work: EngineSet[], template: TemplateTarget | undefined, inv: PlateInventory,
  settings: ExerciseSettings | undefined, base: NextTarget, meetsRir: (s: EngineSet) => boolean,
  available?: readonly number[] | null,
): NextTarget {
  const topKg = Math.max(...work.map((s) => s.weightKg ?? 0));
  const top = work.filter((s) => (s.weightKg ?? 0) === topKg);
  const holds = top.map((s) => s.holdS ?? 0);
  // A hold_s_max that is not above hold_s (or not above 0 with no hold_s) would put the cap at or below the start time
  // and raise the load every session, so it counts as absent.
  const startS = template?.holdS ?? 0;
  const cap = template?.holdSMax != null && template.holdSMax > startS ? template.holdSMax : Math.max(LOADED_HOLD_CAP_S, startS);
  const loadField = { weight_kg: topKg > 0 ? topKg : null };
  if (holds.every((h) => h >= cap)) {
    if (!top.every(meetsRir)) return { ...base, ...loadField, action: 'repeat', hold_s: holds };
    const reset = template?.holdS != null && template.holdS < cap ? template.holdS : Math.round((cap * 0.75) / 5) * 5;
    const weight = increasedLoad(ex, inv, settings, topKg, available);
    if (weight === null) return { ...base, ...loadField, action: 'repeat', hold_s: holds };
    return { ...base, action: 'increase_load', weight_kg: weight, hold_s: holds.map(() => reset) };
  }
  const next = [...holds];
  const i = argmin(next);
  next[i] = next[i]! + HOLD_STEP_S;
  return { ...base, ...loadField, action: 'add_hold', hold_s: next };
}

/**
 * Spec §7.3 double progression, from the LATEST session's working (normal/failure) sets.
 * Returns null for duration/distance exercises or when there are no working sets.
 */
export function nextTarget(
  ex: EngineExercise, sessions: ExerciseSession[], template: TemplateTarget | undefined, inv: PlateInventory,
  settings?: ExerciseSettings, available?: readonly number[] | null,
): NextTarget | null {
  if (settings?.ignoreNextTarget) return null;
  if (sessions.length === 0) return null;
  const work = latestWorkingSets(ex, sessions);
  if (work.length === 0) return null;
  const rirTarget = template?.rirTarget ?? DEFAULT_RIR_TARGET;
  const meetsRir = (s: EngineSet) => effectiveRir(s.rir, s.type) >= rirTarget;
  const range = repRange(ex, template, settings);
  const base: NextTarget = {
    action: 'repeat', weight_kg: null, added_kg: null, assist_kg: null, reps: null, hold_s: null,
    reps_min: null, reps_max: null, rir_target: rirTarget,
    rep_range_source: isHoldTracking(ex) ? (template?.holdS != null ? 'template' : 'default') : range.source,
  };

  if (ex.trackingType === 'duration' || ex.trackingType === 'distance_duration') return null;

  if (isHoldTracking(ex)) {
    const loaded = work.some((s) => (s.weightKg ?? 0) > 0) || ex.equipment.some((e) => LOAD_EQUIPMENT.has(e));
    if (loaded) return loadedHoldTarget(ex, work, template, inv, settings, base, meetsRir, available);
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
      const weight = increasedLoad(ex, inv, settings, topKg, available);
      // The heaviest available load is already in use: nothing heavier can be loaded, so keep working at the top.
      if (weight === null) return { ...withRange, action: 'repeat', reps };
      return { ...withRange, action: 'increase_load', weight_kg: weight, reps: restart };
    }
    if (assist > 0) {
      const next = round2(Math.max(0, assist - ASSIST_STEP_KG));
      return { ...withRange, action: 'reduce_assist', assist_kg: next > 0 ? next : null, reps: restart };
    }
    // Weighted bodyweight: the exercise's own load step, else 2.5 (upper) or 5 (lower). assist_kg keeps ASSIST_STEP_KG.
    const own = settings?.loadIncrementKg;
    const step = own != null && own > 0 ? own : lower ? BODYWEIGHT_ADD_KG.lower : BODYWEIGHT_ADD_KG.upper;
    return { ...withRange, action: 'increase_load', added_kg: round2(added + step), reps: restart };
  }
  if (allAtMax) return { ...withRange, action: 'repeat', reps };
  const next = [...reps];
  const i = argmin(next);
  next[i] = Math.min(range.max, next[i]! + 1);
  return { ...withRange, action: 'add_rep', reps: next };
}
