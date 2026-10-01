import { e1rm, effectiveLoad } from './e1rm';
import { REBOUND_THRESHOLD_PCT, VOLUME_WINDOW_MS } from './params';
import { recoveryAt } from './recovery';
import type { ExerciseSession } from './sessions';
import { isWorkingSet } from './sessions';
import { isFatiguingSet } from './set-events';
import type { EngineExercise, EngineSet, FatigueEvent, MuscleParams, TrainingStatus } from './types';

export const TREND_BAND = 0.01; // ±1% counts as flat

const round1 = (v: number) => Math.round(v * 10) / 10;

/**
 * Best e1RM of a session (1 decimal). Uses M2's `e1rm` (engine/e1rm.ts), the same rule as the
 * progress endpoint: normal/failure/drop sets, 1..10 reps, Epley with RIR.
 */
export function sessionBestE1rm(session: ExerciseSession, ex: EngineExercise, bodyweightKg: number | null): number | null {
  const ctx = { trackingType: ex.trackingType, bwFactor: ex.bwFactor, bodyweightKg };
  let best: number | null = null;
  for (const s of session.sets) {
    const v = e1rm(s, ctx)?.value ?? null;
    if (v !== null && (best === null || v > best)) best = v;
  }
  return best === null ? null : round1(best);
}

/** Latest vs previous session best: ≥ +1% up, ≤ −1% down, else flat; null with < 2 values. */
export function e1rmTrend(bests: (number | null)[]): 'up' | 'flat' | 'down' | null {
  const v = bests.filter((b): b is number => b !== null);
  if (v.length < 2) return null;
  const [prev, cur] = v.slice(-2) as [number, number];
  if (cur >= prev * (1 + TREND_BAND)) return 'up';
  if (cur <= prev * (1 - TREND_BAND)) return 'down';
  return 'flat';
}

/** What a session achieved at its heaviest working load. */
export interface SessionPerformance {
  loadKg: number;        // heaviest effective load of a working (normal/failure) set
  topReps: number;       // total reps of the working sets at that load
  best: number | null;   // session-best e1RM (sessionBestE1rm)
}

const LOAD_EPS = 1e-6;

/** Heaviest working load and the reps done at it; null when no working set has a computable load. */
export function sessionPerformance(
  session: ExerciseSession, ex: EngineExercise, bodyweightKg: number | null,
): SessionPerformance | null {
  const ctx = { trackingType: ex.trackingType, bwFactor: ex.bwFactor, bodyweightKg };
  const loaded = session.sets
    .filter(isWorkingSet)
    .map((s) => ({ kg: effectiveLoad(s, ctx)?.kg ?? null, reps: s.reps ?? 0 }))
    .filter((x): x is { kg: number; reps: number } => x.kg !== null);
  if (loaded.length === 0) return null;
  const loadKg = Math.max(...loaded.map((x) => x.kg));
  const topReps = loaded.filter((x) => x.kg >= loadKg - LOAD_EPS).reduce((sum, x) => sum + x.reps, 0);
  return { loadKg, topReps, best: sessionBestE1rm(session, ex, bodyweightKg) };
}

/** A session-to-session change counts as progress when the top load went up, the reps at an unchanged
 *  top load went up, or the session-best e1RM rose by at least 1%. */
function progressed(prev: SessionPerformance, cur: SessionPerformance): boolean {
  if (cur.loadKg > prev.loadKg + LOAD_EPS) return true;
  if (Math.abs(cur.loadKg - prev.loadKg) <= LOAD_EPS && cur.topReps > prev.topReps) return true;
  return prev.best !== null && cur.best !== null && cur.best >= prev.best * (1 + TREND_BAND);
}

/**
 * Rule 1: performance flat or falling over the last 2 session-to-session changes (needs 3 sessions).
 * Judged at the working load rather than by session-best e1RM alone, so following the app's own
 * double progression (+1 rep on the lowest set, or a load jump that restarts at reps_min) is never a stall.
 */
export function e1rmStalled(perf: (SessionPerformance | null)[]): boolean {
  const v = perf.filter((p): p is SessionPerformance => p !== null);
  if (v.length < 3) return false;
  const [p1, p2, p3] = v.slice(-3) as [SessionPerformance, SessionPerformance, SessionPerformance];
  return !progressed(p1, p2) && !progressed(p2, p3);
}

function setKey(s: EngineSet): string {
  return [s.weightKg, s.addedKg, s.assistKg, s.reps, s.side].join('|');
}

function maxRirByKey(session: ExerciseSession): Map<string, number> {
  const out = new Map<string, number>();
  for (const s of session.sets) {
    if (!isWorkingSet(s) || s.rir === null || s.rirEstimated) continue;
    const k = setKey(s);
    out.set(k, Math.max(out.get(k) ?? -1, s.rir));
  }
  return out;
}

/** Rule 2: same load and reps as the previous session, logged (not estimated) RIR at least 1 lower. */
export function rirDrift(sessions: ExerciseSession[]): boolean {
  if (sessions.length < 2) return false;
  const [prev, cur] = sessions.slice(-2).map(maxRirByKey) as [Map<string, number>, Map<string, number>];
  for (const [k, rir] of cur) {
    const before = prev.get(k);
    if (before !== undefined && rir <= before - 1) return true;
  }
  return false;
}

/** Rule 3: recovery < 70% at the start of each of the last 2 sessions that trained the muscle. */
export function recoveryNotRebounding(
  events: FatigueEvent[], sets: EngineSet[], exercises: Map<string, EngineExercise>,
  m: MuscleParams, status: TrainingStatus, now: number,
): boolean {
  const starts = new Set<number>();
  for (const s of sets) {
    if (s.at > now) continue;
    const ex = exercises.get(s.exerciseId);
    if (!ex || !isFatiguingSet(s, ex)) continue;
    if (ex.muscles.some((x) => x.muscleId === m.id)) starts.add(s.workoutStartedAt);
  }
  const lastTwo = [...starts].sort((a, b) => a - b).slice(-2);
  if (lastTwo.length < 2) return false;
  return lastTwo.every((t) => recoveryAt(events, m, t - 1, status) < REBOUND_THRESHOLD_PCT);
}

/** Rule 4 (fallback): 8 consecutive 7-day blocks, each with volume, none ≥ 30% below the peak. */
export function noDeloadIn8Weeks(events: FatigueEvent[], now: number): boolean {
  const blocks = new Array<number>(8).fill(0);
  for (const e of events) {
    if (e.at > now || e.hardSets === 0) continue;
    const k = Math.floor((now - e.at) / VOLUME_WINDOW_MS);
    if (k < 8) blocks[k] = blocks[k]! + e.hardSets;
  }
  const min = Math.min(...blocks);
  const max = Math.max(...blocks);
  return min > 0 && min > 0.7 * max;
}
