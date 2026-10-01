import type { EngineSet } from './types';

export interface ExerciseSession { workoutId: string; startedAt: number; lastAt: number; sets: EngineSet[] }

/** Sessions of one exercise with at least one non-warm-up set at or before `now`,
 *  oldest first; `sets` holds the non-warm-up sets in workout order. */
export function exerciseSessions(sets: EngineSet[], exerciseId: string, now: number): ExerciseSession[] {
  const byWorkout = new Map<string, ExerciseSession>();
  for (const s of sets) {
    if (s.exerciseId !== exerciseId || s.type === 'warmup' || s.at > now) continue;
    let session = byWorkout.get(s.workoutId);
    if (!session) {
      session = { workoutId: s.workoutId, startedAt: s.workoutStartedAt, lastAt: s.at, sets: [] };
      byWorkout.set(s.workoutId, session);
    }
    session.sets.push(s);
    session.lastAt = Math.max(session.lastAt, s.at);
  }
  const sessions = [...byWorkout.values()].sort((a, b) => a.startedAt - b.startedAt);
  for (const session of sessions) session.sets.sort((a, b) => a.at - b.at || a.sort - b.sort);
  return sessions;
}

export function isWorkingSet(s: EngineSet): boolean {
  return s.type === 'normal' || s.type === 'failure';
}
