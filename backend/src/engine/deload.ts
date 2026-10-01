import { e1rm } from './e1rm';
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

/** Rule 1: the last two session-to-session changes were both below +1% (flat or falling). */
export function e1rmStalled(bests: (number | null)[]): boolean {
  const v = bests.filter((b): b is number => b !== null);
  if (v.length < 3) return false;
  const [b1, b2, b3] = v.slice(-3) as [number, number, number];
  return b2 < b1 * (1 + TREND_BAND) && b3 < b2 * (1 + TREND_BAND);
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
