import {
  DAMAGE_FRACTION, FAILURE_MULTIPLIER, HARD_SET_MAX_RIR, NOVELTY_WINDOW_MS, ROLE_WEIGHT, SIDE_FACTOR,
  effectiveRir, effortFactor,
} from './params';
import type { EngineExercise, EngineInput, EngineSet, FatigueEvent } from './types';

const NO_FATIGUE_CATEGORIES = new Set(['stretch', 'mobility', 'cardio']);

/** Warm-up sets and stretch/mobility/cardio exercises add no fatigue and no volume. */
export function isFatiguingSet(set: EngineSet, exercise: EngineExercise): boolean {
  return set.type !== 'warmup' && !NO_FATIGUE_CATEGORIES.has(exercise.category);
}

/** exerciseId → ascending distinct workout start times of sessions with a non-warm-up set. */
function sessionStartsByExercise(sets: EngineSet[]): Map<string, number[]> {
  const out = new Map<string, Set<number>>();
  for (const s of sets) {
    if (s.type === 'warmup') continue;
    let starts = out.get(s.exerciseId);
    if (!starts) out.set(s.exerciseId, (starts = new Set()));
    starts.add(s.workoutStartedAt);
  }
  return new Map([...out].map(([id, starts]) => [id, [...starts].sort((a, b) => a - b)]));
}

/** True when the exercise has no earlier session in the 28 days before this set's workout. */
export function isNewToUser(set: EngineSet, starts: number[] | undefined): boolean {
  if (!starts) return true;
  const from = set.workoutStartedAt - NOVELTY_WINDOW_MS;
  return !starts.some((t) => t < set.workoutStartedAt && t >= from);
}

/**
 * Spec §7.1. For each fatiguing set at or before `now`:
 *   f = role(1 | 0.5) × E(RIR) × M_fail(1.2 if type=failure or RIR 0) × side(0.5 if left/right row)
 *   pool A += f; pool B += 0.3 × f when eccentric_heavy, type=negative, or new to the user.
 *   hardSets += role × side when RIR ≤ 4 (missing RIR counts as 2, or 0 on a failure set).
 * Events are NOT windowed here: recoveryAt applies the 21-day window relative to its own t.
 */
export function setEvents(input: EngineInput): FatigueEvent[] {
  const starts = sessionStartsByExercise(input.sets);
  const events: FatigueEvent[] = [];
  for (const set of input.sets) {
    if (set.at > input.now) continue;
    const exercise = input.exercises.get(set.exerciseId);
    if (!exercise || !isFatiguingSet(set, exercise)) continue;
    const rir = effectiveRir(set.rir, set.type);
    const failure = set.type === 'failure' || rir === 0 ? FAILURE_MULTIPLIER : 1;
    const side = set.side === null ? 1 : SIDE_FACTOR;
    const f = effortFactor(set.rir, set.type) * failure * side;
    const damaging =
      exercise.eccentricHeavy || set.type === 'negative' || isNewToUser(set, starts.get(set.exerciseId));
    const hard = rir <= HARD_SET_MAX_RIR ? side : 0;
    for (const m of exercise.muscles) {
      const w = ROLE_WEIGHT[m.role];
      events.push({
        at: set.at,
        muscleId: m.muscleId,
        poolA: w * f,
        poolB: damaging ? w * f * DAMAGE_FRACTION : 0,
        hardSets: w * hard,
      });
    }
  }
  return events;
}
