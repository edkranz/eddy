// M8 grease the groove: pure engine helpers (spec §7.1, §10).
import { addDays, localDateOf } from '../lib/zoned';
import type { GtgStateEntry } from '../shared/training-state';
import { RECOVERY_WINDOW_MS, ROLE_WEIGHT } from './params';
import { recoveryAt } from './recovery';
import { gtgDaySchedule, type GtgAnswer } from './gtg-schedule';
import type { EngineGtgProgram, EngineGtgSet, EngineInput, EnginePlannedSession, FatigueEvent } from './types';

/** Effort factor for a GTG set, regardless of RIR (spec §7.1). */
export const GTG_EFFORT = 0.15;
const DAY_MS = 86_400_000;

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

/**
 * Prompt instants for `program` with fromMs < t < toMs, ascending: each local day's adaptive schedule
 * (`gtgDaySchedule`, notifications §9.8) from that day's answers in `sets` (other programs' sets are ignored), so the
 * projection agrees with the app's notifications. A day without answers is the wall-clock grid: window_start,
 * +interval … ≤ window_end on allowed ISO weekdays. Windows that cross midnight (end ≤ start) produce nothing.
 * Nonexistent DST wall times are skipped; repeated ones fire once (first occurrence). Prompts before the program's
 * `pausedUntil` (a manual pause) are skipped.
 */
export function gtgPromptTimes(
  program: EngineGtgProgram, fromMs: number, toMs: number, tz: string,
  sets: readonly Pick<EngineGtgSet, 'programId' | 'at' | 'status'>[] = [],
): number[] {
  if (!program.active || !(toMs > fromMs)) return [];
  const answersByDate = new Map<string, GtgAnswer[]>();
  for (const s of sets) {
    if (s.programId !== program.id) continue;
    const date = localDateOf(s.at, tz);
    answersByDate.set(date, [...(answersByDate.get(date) ?? []), { at: s.at, status: s.status }]);
  }
  const out: number[] = [];
  const lastDate = localDateOf(toMs, tz);
  for (let date = localDateOf(fromMs, tz); date <= lastDate; date = addDays(date, 1)) {
    for (const t of gtgDaySchedule(program, date, tz, answersByDate.get(date) ?? []).prompts) {
      if (t > fromMs && t < toMs && !(program.pausedUntil != null && t < program.pausedUntil)) out.push(t);
    }
  }
  return out;
}

export const GTG_WARNING_THRESHOLD = 85;
const RECENT_MS = 2 * DAY_MS;
const LOOKAHEAD_MS = 2 * DAY_MS;

export interface GtgSessionWarning {
  programId: string;
  exerciseId: string;
  muscleId: string;
  recoveryPct: number;
  recentSets: number;
  projectedSets: number;
  message: string;
}

/** Primary muscles of the session's main-block exercises. */
function primaryMuscles(input: EngineInput, exerciseIds: string[]): Set<string> {
  const out = new Set<string>();
  for (const id of exerciseIds) {
    for (const m of input.exercises.get(id)?.muscles ?? []) if (m.role === 'primary') out.add(m.muscleId);
  }
  return out;
}

/**
 * Warn when GTG work (logged + all remaining prompts before the session, assuming
 * every prompt is done) leaves a primary muscle of the session's main block below 85%.
 * `events` = logged events (and earlier planned sessions); never the session itself.
 */
export function gtgSessionWarnings(
  input: EngineInput,
  events: FatigueEvent[],
  session: EnginePlannedSession,
): GtgSessionWarning[] {
  const programs = (input.gtgPrograms ?? []).filter((p) => p.active);
  if (programs.length === 0 || session.at <= input.now) return [];
  const sessionMuscles = primaryMuscles(input, session.mainExerciseIds);
  if (sessionMuscles.size === 0) return [];

  const projected: FatigueEvent[] = [];
  const projectedCount = new Map<string, number>();
  for (const p of programs) {
    const times = gtgPromptTimes(p, input.now, session.at, input.timezone, input.gtgSets);
    projectedCount.set(p.id, times.length);
    for (const t of times) projected.push(...gtgEventsAt(input, p.exerciseId, t));
  }
  const all = [...events, ...projected];
  const params = new Map(input.muscles.map((m) => [m.id, m]));
  const warned = new Set<string>();
  const out: GtgSessionWarning[] = [];

  for (const p of programs) {
    const recentSets = input.gtgSets.filter((s) =>
      s.programId === p.id && s.status === 'done' && s.at <= input.now && s.at > input.now - RECENT_MS).length;
    const projectedSets = projectedCount.get(p.id) ?? 0;
    if (recentSets === 0 && projectedSets === 0) continue;

    for (const m of input.exercises.get(p.exerciseId)?.muscles ?? []) {
      if (m.role !== 'primary' || !sessionMuscles.has(m.muscleId) || warned.has(m.muscleId)) continue;
      const muscle = params.get(m.muscleId);
      if (!muscle) continue;
      const recoveryPct = recoveryAt(all, muscle, session.at, input.trainingStatus);
      if (recoveryPct >= GTG_WARNING_THRESHOLD) continue;
      warned.add(m.muscleId);
      out.push({
        programId: p.id, exerciseId: p.exerciseId, muscleId: m.muscleId, recoveryPct, recentSets, projectedSets,
        message:
          `${m.muscleId} projected ${Math.round(recoveryPct)}% recovered at the session ` +
          `(GTG ${p.exerciseId}: ${recentSets} sets in the last 48h, ${projectedSets} more prompts before it). ` +
          'Pause the GTG program or skip prompts until after the session.',
      });
    }
  }
  return out;
}

/** Per active program: today's done sets and reps (user's local day), plus the first pre-session warning within 48h. */
export function gtgState(input: EngineInput, events: FatigueEvent[]): GtgStateEntry[] {
  const today = localDateOf(input.now, input.timezone);
  const sessions = (input.plannedSessions ?? [])
    .filter((s) => s.at > input.now && s.at <= input.now + LOOKAHEAD_MS)
    .sort((a, b) => a.at - b.at);

  return (input.gtgPrograms ?? []).filter((p) => p.active).map((p) => {
    const todays = input.gtgSets.filter((s) =>
      s.programId === p.id && s.status === 'done' && s.at <= input.now && localDateOf(s.at, input.timezone) === today);
    let warning: string | null = null;
    for (const session of sessions) {
      const [first] = gtgSessionWarnings({ ...input, gtgPrograms: [p] }, events, session);
      if (first) {
        warning = first.message;
        break;
      }
    }
    return {
      program_id: p.id,
      exercise_id: p.exerciseId,
      sets_today: todays.length,
      reps_today: todays.reduce((sum, s) => sum + s.reps, 0),
      warning,
    };
  });
}
