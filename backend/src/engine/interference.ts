// Spec §7.3 interference: hard/long runs near heavy leg sessions. Heuristic constants.
import { formatLocal } from '../lib/zoned';
import type { Warning } from '../shared/plans';
import type { TemplateDoc } from '../shared/template-doc';
import {
  activityLoad, HARD_SE, INTENSITY_FACTOR, isHardOrLong, LONG_ACTIVITY_MIN, LONG_ACTIVITY_MULTIPLIER, MS_PER_HOUR, MS_PER_MIN,
  type HrParams,
} from './cardio';
import type { EngineExercise, EngineInput } from './types';
import type { PlanRule } from './validate-plan';

type TemplateItem = TemplateDoc['blocks'][number]['items'][number];
type TemplateSet = TemplateItem['sets'][number];

export const LEG_MUSCLES: readonly string[] = ['quads', 'hamstrings', 'glutes'];
export const HEAVY_LEG_SETS = 6;
export const INTERFERENCE_WARN_MS = 6 * MS_PER_HOUR;
export const INTERFERENCE_SOFT_MS = 24 * MS_PER_HOUR;
export const SOFT_WARNING_PREFIX = 'Soft warning: ';
/** When a planned run has only a distance, assume 6:00/km to estimate its minutes. */
export const PLANNED_RUN_PACE_S_PER_M = 0.36;

const NON_LOADING_CATEGORIES: ReadonlySet<string> = new Set(['stretch', 'mobility', 'cardio']);
const RUN_EXERCISE_ID = /(^|-)(run|running|jog|jogging|sprint|sprints)(-|$)/;

export interface PlannedSessionRef {
  id: string;
  at: number;
  doc: TemplateDoc;
}

export interface InterferenceArgs {
  input: EngineInput;
  doc: TemplateDoc;
  /** Planned start of `doc`, epoch ms. */
  at: number;
  /** Other planned sessions near `at` (not alternatives of the same variant group). */
  otherPlanned: readonly PlannedSessionRef[];
}

/** Largest role weight among quads, hamstrings and glutes: 1 (primary), 0.5 (secondary) or 0. */
export function legRoleWeight(ex: EngineExercise | undefined): number {
  if (!ex || NON_LOADING_CATEGORIES.has(ex.category)) return 0;
  let w = 0;
  for (const m of ex.muscles) {
    if (LEG_MUSCLES.includes(m.muscleId)) w = Math.max(w, m.role === 'primary' ? 1 : 0.5);
  }
  return w;
}

function isHardSet(s: TemplateSet): boolean {
  return s.type !== 'warmup' && (s.rir_target ?? 2) <= 4;
}

/** Fractional hard sets across quads + hamstrings + glutes (each set counts once, at its largest leg role). */
export function legHardSets(doc: TemplateDoc, exercises: ReadonlyMap<string, EngineExercise>): number {
  let total = 0;
  for (const block of doc.blocks) {
    if (block.kind === 'warmup') continue;
    for (const item of block.items) {
      const w = legRoleWeight(exercises.get(item.exercise_id));
      if (w === 0) continue;
      for (const s of item.sets) if (isHardSet(s)) total += w;
    }
  }
  return total;
}

export function isRunItem(item: TemplateItem, exercises: ReadonlyMap<string, EngineExercise>): boolean {
  return exercises.get(item.exercise_id)?.category === 'cardio' && RUN_EXERCISE_ID.test(item.exercise_id);
}

export function plannedRunMinutes(item: TemplateItem): number {
  let seconds = 0;
  for (const s of item.sets) {
    if (s.duration_s != null && s.duration_s > 0) seconds += s.duration_s;
    else if (s.distance_m != null && s.distance_m > 0) seconds += s.distance_m * PLANNED_RUN_PACE_S_PER_M;
  }
  return seconds / 60;
}

/** A planned run has no HR yet: score it as "steady" (IF 0.5), with ×1.25 when longer than 90 min. */
export function plannedRunIsHardOrLong(minutes: number): boolean {
  const long = minutes > LONG_ACTIVITY_MIN;
  const se = (minutes / 10) * INTENSITY_FACTOR.steady * (long ? LONG_ACTIVITY_MULTIPLIER : 1);
  return se >= HARD_SE || long;
}

/** Minutes of each hard or long run in the doc's main and cooldown blocks (warm-up jogs never count). */
export function plannedHardRuns(doc: TemplateDoc, exercises: ReadonlyMap<string, EngineExercise>): number[] {
  const out: number[] = [];
  for (const block of doc.blocks) {
    if (block.kind === 'warmup') continue;
    for (const item of block.items) {
      if (!isRunItem(item, exercises)) continue;
      const minutes = plannedRunMinutes(item);
      if (plannedRunIsHardOrLong(minutes)) out.push(minutes);
    }
  }
  return out;
}

/** The run's exercise id when a (non-warm-up) run item comes before the first hard leg item, else null. */
export function runBeforeLegs(doc: TemplateDoc, exercises: ReadonlyMap<string, EngineExercise>): string | null {
  let firstRun: string | null = null;
  for (const block of doc.blocks) {
    if (block.kind === 'warmup') continue;
    for (const item of block.items) {
      if (isRunItem(item, exercises)) {
        firstRun ??= item.exercise_id;
        continue;
      }
      if (legRoleWeight(exercises.get(item.exercise_id)) > 0 && item.sets.some(isHardSet)) return firstRun;
    }
  }
  return null;
}

/**
 * Logged workouts as [first set, last set] windows with their fractional hard leg sets. A logged set is hard when it is
 * not a warm-up and its RIR is 4 or less (a missing RIR counts as 2), weighted like planned sets (legRoleWeight).
 */
export function loggedLegSessions(input: EngineInput): { workoutId: string; start: number; end: number; sets: number }[] {
  const byWorkout = new Map<string, { workoutId: string; start: number; end: number; sets: number }>();
  for (const s of input.sets) {
    if (s.type === 'warmup' || (s.rir ?? 2) > 4) continue;
    const w = legRoleWeight(input.exercises.get(s.exerciseId));
    if (w === 0) continue;
    const cur = byWorkout.get(s.workoutId) ?? { workoutId: s.workoutId, start: s.workoutStartedAt, end: s.at, sets: 0 };
    cur.start = Math.min(cur.start, s.at);
    cur.end = Math.max(cur.end, s.at);
    cur.sets += w;
    byWorkout.set(s.workoutId, cur);
  }
  return [...byWorkout.values()];
}

/** Time between a [start, end] window and an instant; 0 when the instant is inside it. */
export function gapMs(w: { start: number; end: number }, at: number): number {
  if (at < w.start) return w.start - at;
  if (at > w.end) return at - w.end;
  return 0;
}

const hoursText = (ms: number): string => `${(ms / MS_PER_HOUR).toFixed(1)}h`;

function graded(gap: number, message: string): Warning | null {
  if (gap <= INTERFERENCE_WARN_MS) return { code: 'interference', message };
  if (gap <= INTERFERENCE_SOFT_MS) return { code: 'interference', message: SOFT_WARNING_PREFIX + message };
  return null;
}

interface RunWindow {
  start: number;
  end: number;
  describe: string;
}

export function interferenceWarnings({ input, doc, at, otherPlanned }: InterferenceArgs): Warning[] {
  const warnings: Warning[] = [];
  const legSets = legHardSets(doc, input.exercises);
  const heavy = legSets >= HEAVY_LEG_SETS;
  const docRuns = plannedHardRuns(doc, input.exercises);

  if (heavy) {
    const early = runBeforeLegs(doc, input.exercises);
    if (early) {
      warnings.push({
        code: 'interference',
        exercise_id: early,
        message: `${input.exercises.get(early)?.name ?? early} comes before ${legSets} hard leg sets in this session. Lift first, then run.`,
      });
    }

    const hr: HrParams = { hrRest: input.hrRest, hrMax: input.hrMax, sex: input.sex };
    const runs: RunWindow[] = [];
    for (const a of input.activities) {
      if (a.type !== 'run') continue;
      if (gapMs({ start: a.startedAt, end: a.endedAt }, at) > INTERFERENCE_SOFT_MS) continue;
      const load = activityLoad(a, hr, input.activities);
      if (!isHardOrLong(load)) continue;
      runs.push({
        start: a.startedAt,
        end: a.endedAt,
        describe: `A hard/long run (${Math.round(load.minutes)} min, ${load.se.toFixed(1)} SE) at ${formatLocal(a.startedAt, input.timezone)}`,
      });
    }
    for (const p of otherPlanned) {
      for (const minutes of plannedHardRuns(p.doc, input.exercises)) {
        runs.push({ start: p.at, end: p.at + minutes * MS_PER_MIN, describe: `A planned ${Math.round(minutes)} min run (plan ${p.id})` });
      }
    }
    for (const minutes of docRuns) {
      runs.push({ start: at, end: at, describe: `A ${Math.round(minutes)} min hard/long run in this same session` });
    }

    let closest: { gap: number; run: RunWindow } | null = null;
    for (const run of runs) {
      const gap = gapMs(run, at);
      if (!closest || gap < closest.gap) closest = { gap, run };
    }
    if (closest) {
      const w = graded(
        closest.gap,
        `${closest.run.describe} is ${hoursText(closest.gap)} from this heavy leg session (${legSets} hard leg sets). Keep hard or long runs at least 6h, ideally 24h, away from heavy legs.`,
      );
      if (w) warnings.push(w);
    }
  }

  if (docRuns.length > 0) {
    const longest = Math.max(...docRuns);
    const runWindow = { start: at, end: at + longest * MS_PER_MIN };
    let best: { gap: number; describe: string; sets: number } | null = null;
    for (const p of otherPlanned) {
      const sets = legHardSets(p.doc, input.exercises);
      if (sets < HEAVY_LEG_SETS) continue;
      const gap = gapMs(runWindow, p.at);
      if (!best || gap < best.gap) best = { gap, describe: `the heavy leg session in plan ${p.id}`, sets };
    }
    // Spec §7.3 is symmetric: a hard run planned soon after heavy legs that were already trained also counts.
    for (const session of loggedLegSessions(input)) {
      if (session.sets < HEAVY_LEG_SETS) continue;
      const gap = Math.max(0, session.start - runWindow.end, runWindow.start - session.end);
      if (!best || gap < best.gap) {
        best = { gap, describe: `the heavy leg session logged at ${formatLocal(session.start, input.timezone)}`, sets: session.sets };
      }
    }
    if (best) {
      const w = graded(
        best.gap,
        `This session's ${Math.round(longest)} min hard/long run is ${hoursText(best.gap)} from ${best.describe} (${best.sets} hard leg sets). Keep them at least 6h, ideally 24h, apart.`,
      );
      if (w) warnings.push(w);
    }
  }

  return warnings;
}

/** Registered in PLAN_RULES. Reads the candidate from ctx.plan, history from ctx.engine and neighbours from ctx.otherPlanned. */
export const interferenceRule: PlanRule = (ctx) =>
  interferenceWarnings({ input: ctx.engine, doc: ctx.plan.doc, at: ctx.plan.at, otherPlanned: ctx.otherPlanned ?? [] });
