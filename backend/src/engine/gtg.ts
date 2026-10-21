// M8 grease the groove: pure engine helpers (spec §7.1, §7.2, §10).
import { addDays, localDateOf, planStartEpoch } from '../lib/zoned';
import type { GtgStateEntry } from '../shared/training-state';
import { HARD_SET_MAX_RIR, RECOVERY_WINDOW_MS, ROLE_WEIGHT, effectiveRir, effortFactor } from './params';
import { recoveryAt } from './recovery';
import { isWorkingSet } from './sessions';
import { gtgDaySchedule, gtgDayState, gtgDeliveredOutsidePause, type GtgAnswer, type GtgDayState } from './gtg-schedule';
import type {
  EngineExercise, EngineGtgProgram, EngineGtgSet, EngineInput, EnginePlannedSession, EngineSet, FatigueEvent,
  TrackingType,
} from './types';

/** Effort factor for a GTG set whose RIR cannot be estimated: no max known, or not rep-tracked (spec §7.1). */
export const GTG_FALLBACK_EFFORT = 0.15;
const DAY_MS = 86_400_000;
/**
 * Logged sets up to 14 days before a GTG set (inclusive) can raise its estimated max. Two weeks keeps the estimate
 * current while the max climbs, and every GTG set inside the 7-day volume window then has its whole look-back in the
 * data engine/load.ts already reads (22 days of GTG sets, 56 days of workout sets).
 */
export const GTG_MAX_WINDOW_MS = 14 * DAY_MS;

/** GTG sets log reps only, so the RIR estimate needs a rep-tracked exercise; holds and timed work use the fallback. */
const REP_TRACKING = new Set<TrackingType>(['bodyweight_reps', 'reps_per_side', 'weight_reps']);
/** Workout sets compare with GTG reps only at body weight: GTG sets carry no load, so weight_reps sets never match. */
const BODYWEIGHT_TRACKING = new Set<TrackingType>(['bodyweight_reps', 'reps_per_side']);

/** Suggested reps per GTG set from a max test: max(1, round(0.5 × max)). */
export function suggestRepsPerSet(maxReps: number): number {
  return Math.max(1, Math.round(0.5 * maxReps));
}

const unloaded = (kg: number | null) => kg === null || kg === 0;

/** A workout set comparable with GTG reps: same exercise, normal/failure, reps logged, no added, assisting or bar load. */
function comparableWorkoutSet(s: EngineSet, exercise: EngineExercise): boolean {
  return s.exerciseId === exercise.id && BODYWEIGHT_TRACKING.has(exercise.trackingType) && isWorkingSet(s)
    && s.reps !== null && s.reps > 0 && unloaded(s.weightKg) && unloaded(s.addedKg) && unloaded(s.assistKg);
}

/**
 * Estimated max reps for `exerciseId` at `at`, or null when none is known (spec §7.1): the HIGHER of
 * (a) the latest max test at or before `at` (a GTG program's current_max, or a comparable workout set logged as a max
 *     test), and
 * (b) the most reps in one set in the GTG_MAX_WINDOW_MS up to `at` (comparable workout sets and done GTG sets).
 * GTG sets alone never establish a max (they are sub-maximal by design): without a max test or a comparable workout
 * set the result is null. Always null for exercises that are not rep-tracked.
 */
export function gtgEstimatedMax(input: EngineInput, exerciseId: string, at: number): number | null {
  const exercise = input.exercises.get(exerciseId);
  if (!exercise || !REP_TRACKING.has(exercise.trackingType)) return null;
  const from = at - GTG_MAX_WINDOW_MS;

  let testAt = Number.NEGATIVE_INFINITY;
  let testReps: number | null = null;
  for (const p of input.gtgPrograms ?? []) {
    if (p.exerciseId !== exerciseId || p.currentMax == null || !(p.currentMax > 0)) continue;
    const t = p.maxTestedAt ?? Number.NEGATIVE_INFINITY; // a max without a date is the oldest test
    if (t <= at && (testReps === null || t > testAt)) [testAt, testReps] = [t, p.currentMax];
  }
  let workoutBest: number | null = null;
  for (const s of input.sets) {
    if (s.at > at || !comparableWorkoutSet(s, exercise)) continue;
    const reps = s.reps as number;
    if (s.isMaxTest && (testReps === null || s.at > testAt)) [testAt, testReps] = [s.at, reps];
    if (s.at >= from) workoutBest = Math.max(workoutBest ?? 0, reps);
  }
  if (testReps === null && workoutBest === null) return null;

  let best = Math.max(testReps ?? 0, workoutBest ?? 0);
  for (const g of input.gtgSets) {
    if (g.exerciseId === exerciseId && g.status === 'done' && g.at <= at && g.at >= from) best = Math.max(best, g.reps);
  }
  return best;
}

/**
 * A GTG set at or below this fraction of the estimated max stays at the fallback (0.15, never a hard set), whatever its
 * absolute RIR. 40–60% of max is the GTG protocol band (Tsatsouline): those sets are spread hours apart and stop far
 * from failure, but with a low max the absolute RIR reads as hard (4 of 8 is RIR 4), which would turn a day of easy
 * prompts into a day of hard sets.
 */
export const GTG_EASY_FRACTION = 0.6;
const EASY_EPS = 1e-9; // 0.6 × max is not exact in floating point (0.6 × 6 = 3.5999…)

export interface GtgSetEffort {
  effort: number;
  /** Counts toward weekly hard sets (above GTG_EASY_FRACTION of the max and estimated RIR ≤ 4). */
  hard: boolean;
  estimatedMax: number | null;
  /** Estimated RIR (estimatedMax − reps, clamped 0..5), or null when no max is known. */
  rir: number | null;
}

/**
 * One GTG set's effort. Above GTG_EASY_FRACTION of the estimated max: E(estimated RIR), the same table as workout sets,
 * and a hard set when that RIR is ≤ 4. At or below it, or with no max known: the 0.15 fallback, never a hard set.
 */
export function gtgSetEffort(input: EngineInput, exerciseId: string, at: number, reps: number): GtgSetEffort {
  const estimatedMax = gtgEstimatedMax(input, exerciseId, at);
  if (estimatedMax === null || !Number.isFinite(reps)) {
    return { effort: GTG_FALLBACK_EFFORT, hard: false, estimatedMax, rir: null };
  }
  const rir = effectiveRir(estimatedMax - reps);
  if (reps <= GTG_EASY_FRACTION * estimatedMax + EASY_EPS) {
    return { effort: GTG_FALLBACK_EFFORT, hard: false, estimatedMax, rir };
  }
  return { effort: effortFactor(rir), hard: rir <= HARD_SET_MAX_RIR, estimatedMax, rir };
}

/**
 * Fatigue events for one GTG set of `reps` reps of `exerciseId` at `at` (spec §7.1, §7.2): above 60% of the estimated
 * max, pool A gets role × E(estimated RIR) and weekly hard sets get role (1 | 0.5) when that RIR is ≤ 4; at or below
 * 60%, or without an estimate, role × 0.15 and no volume. Pool B stays 0 (sub-maximal, no eccentric overload).
 */
export function gtgEventsAt(input: EngineInput, exerciseId: string, at: number, reps: number): FatigueEvent[] {
  const exercise = input.exercises.get(exerciseId);
  if (!exercise) return [];
  const { effort, hard } = gtgSetEffort(input, exerciseId, at, reps);
  return exercise.muscles.map((m) => ({
    at,
    muscleId: m.muscleId,
    poolA: ROLE_WEIGHT[m.role] * effort,
    poolB: 0,
    hardSets: hard ? ROLE_WEIGHT[m.role] : 0,
  }));
}

/** Logged, done GTG sets within the 21-day window → fatigue events. */
export function gtgEvents(input: EngineInput): FatigueEvent[] {
  const out: FatigueEvent[] = [];
  for (const s of input.gtgSets) {
    if (s.status !== 'done') continue;
    if (s.at > input.now || s.at < input.now - RECOVERY_WINDOW_MS) continue;
    out.push(...gtgEventsAt(input, s.exerciseId, s.at, s.reps));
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

const NO_DAY: GtgDayState = {
  schedule: { prompts: [], target: 0, done: 0, short: 0 }, due: null, upcoming: [], planned: 0, done: 0, stillFit: 0, short: 0,
};

/**
 * A program's state today at `now` (spec §4 D): its due prompt, the prompts still to come and how many sets still fit.
 * The server knows no session holds, so every prompt outside a manual pause counts as delivered. Inactive: planned 0.
 */
export function gtgTodayState(
  program: EngineGtgProgram, now: number, tz: string, sets: readonly Pick<EngineGtgSet, 'programId' | 'at' | 'status'>[],
): GtgDayState {
  if (!program.active) return NO_DAY;
  const date = localDateOf(now, tz);
  const answers: GtgAnswer[] = sets
    .filter((s) => s.programId === program.id && s.at <= now && localDateOf(s.at, tz) === date)
    .map((s) => ({ at: s.at, status: s.status }));
  return gtgDayState(program, date, tz, answers, now, gtgDeliveredOutsidePause(program.pausedUntil));
}

/**
 * The prompts still to come before `toMs`, each assumed done: today's re-anchored at now while one is due (a due prompt
 * counts as answerable now), at most what still fits; then later days' on-time projection (`gtgPromptTimes`).
 */
export function gtgRemainingPromptTimes(
  program: EngineGtgProgram, now: number, toMs: number, tz: string,
  sets: readonly Pick<EngineGtgSet, 'programId' | 'at' | 'status'>[],
): number[] {
  if (!program.active || !(toMs > now)) return [];
  const day = gtgTodayState(program, now, tz, sets);
  const outsidePause = gtgDeliveredOutsidePause(program.pausedUntil);
  const today = (day.due !== null ? [now] : []).concat(day.upcoming).slice(0, day.stillFit)
    .filter((t) => t < toMs && outsidePause(t));
  const tomorrow = planStartEpoch(addDays(localDateOf(now, tz), 1), '00:00', tz);
  return tomorrow < toMs ? [...today, ...gtgPromptTimes(program, tomorrow - 1, toMs, tz, sets)] : today;
}

/** `gtg_programs.max_test_interval_days`: days between max tests (spec §6). */
export const GTG_MAX_TEST_INTERVAL = { min: 7, max: 60, default: 14 } as const;

/** The stored max-test interval, clamped to the valid range (default when missing). */
export function maxTestIntervalOf(p: { maxTestIntervalDays?: number | null }): number {
  const d = p.maxTestIntervalDays;
  if (typeof d !== 'number' || !Number.isFinite(d)) return GTG_MAX_TEST_INTERVAL.default;
  return Math.min(GTG_MAX_TEST_INTERVAL.max, Math.max(GTG_MAX_TEST_INTERVAL.min, Math.round(d)));
}

/** The latest max test of the program's exercise: the program's own, or a workout set marked as a max test. */
export function gtgLatestMaxTestAt(input: EngineInput, program: EngineGtgProgram): number | null {
  let latest = program.maxTestedAt ?? null;
  for (const s of input.sets) {
    if (s.isMaxTest && s.exerciseId === program.exerciseId && (s.reps ?? 0) > 0 && s.at <= input.now && (latest === null || s.at > latest)) {
      latest = s.at;
    }
  }
  return latest;
}

/** Spec §6: a max test is due for an active, unpaused program with none in the last `max_test_interval_days`. */
export function gtgMaxTestDue(
  program: Pick<EngineGtgProgram, 'active' | 'pausedUntil' | 'maxTestIntervalDays'>, latestTestAt: number | null, now: number,
): boolean {
  if (!program.active || (program.pausedUntil != null && program.pausedUntil > now)) return false;
  return latestTestAt === null || now - latestTestAt >= maxTestIntervalOf(program) * 86_400_000;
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
 * Warn when GTG work (logged + the remaining prompts before the session, re-anchored at now while one is due, assuming
 * each is done) leaves a primary muscle of the session's main block below 85%.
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
    const times = gtgRemainingPromptTimes(p, input.now, session.at, input.timezone, input.gtgSets);
    projectedCount.set(p.id, times.length);
    // Each remaining prompt is projected as done at the prescribed reps, with the same RIR estimate as a logged set.
    for (const t of times) projected.push(...gtgEventsAt(input, p.exerciseId, t, p.repsPerSet));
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
          `${m.muscleId} projected ${Math.round(recoveryPct)}% recovered at the session${session.when ? ` at ${session.when}` : ''} ` +
          `(GTG ${p.exerciseId}: ${recentSets} sets in the last 48h, ${projectedSets} more prompts before it). ` +
          'Pause the GTG program or skip prompts until after the session.',
      });
    }
  }
  return out;
}

/**
 * Per active program: today's done sets and reps (user's local day), the sets planned and still fitting today, whether a
 * max test is due (and the latest one), plus the first pre-session warning within 48h.
 */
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
    const day = gtgTodayState(p, input.now, input.timezone, input.gtgSets);
    const testedAt = gtgLatestMaxTestAt(input, p);
    return {
      program_id: p.id,
      exercise_id: p.exerciseId,
      sets_today: todays.length,
      reps_today: todays.reduce((sum, s) => sum + s.reps, 0),
      sets_planned: day.planned,
      sets_still_fit: day.stillFit,
      max_test_due: gtgMaxTestDue(p, testedAt, input.now),
      max_tested_at: testedAt === null ? null : new Date(testedAt).toISOString(),
      warning,
    };
  });
}
