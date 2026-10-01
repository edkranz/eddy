// M8 grease the groove: pure engine helpers (spec §7.1, §10).
import { RECOVERY_WINDOW_MS, ROLE_WEIGHT } from './params';
import type { EngineInput, FatigueEvent } from './types';

/** Effort factor for a GTG set, regardless of RIR (spec §7.1). */
export const GTG_EFFORT = 0.15;

/** Suggested reps per GTG set from a max test: max(1, round(0.5 × max)). */
export function suggestRepsPerSet(maxReps: number): number {
  return Math.max(1, Math.round(0.5 * maxReps));
}

/** Fatigue events for one GTG set of `exerciseId` at `at`. Never counts as volume. */
export function gtgEventsAt(input: EngineInput, exerciseId: string, at: number): FatigueEvent[] {
  const exercise = input.exercises.get(exerciseId);
  if (!exercise) return [];
  return exercise.muscles.map((m) => ({
    at,
    muscleId: m.muscleId,
    poolA: ROLE_WEIGHT[m.role] * GTG_EFFORT,
    poolB: 0,
    hardSets: 0,
  }));
}

/** Logged, done GTG sets within the 21-day window → fatigue events. */
export function gtgEvents(input: EngineInput): FatigueEvent[] {
  const out: FatigueEvent[] = [];
  for (const s of input.gtgSets) {
    if (s.status !== 'done') continue;
    if (s.at > input.now || s.at < input.now - RECOVERY_WINDOW_MS) continue;
    out.push(...gtgEventsAt(input, s.exerciseId, s.at));
  }
  return out;
}
