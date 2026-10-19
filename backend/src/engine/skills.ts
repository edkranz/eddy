import {
  fmtMeasure,
  fmtNum,
  type MeasurementCriterionT,
  type SetCriterion,
  type SkillSummary,
} from '../shared/skills';
import { advancesBetween, ancestorIds, firstStepId, nextStepId } from './skill-graph';
import type { EngineInput, EngineSkillGoal, EngineSkillMeasurement, EngineSkillStep, SkillSet } from './types';


export interface SessionScore {
  at: number;
  /** 0..1, capped per set at the target. */
  pct: number;
  met: boolean;
  summary: string;
  /** Uncapped score used for improvement and trend (sets: mean value/target; measurements: signed value). */
  raw: number;
}
export type SessionResult = Omit<SessionScore, 'at'>;

/** Integer 0..100 for display; 100 is reserved for a met criterion. */
export function pctOf(s: { pct: number; met: boolean }): number {
  return s.met ? 100 : Math.max(0, Math.min(99, Math.round(s.pct * 100)));
}

function setValue(c: SetCriterion, s: SkillSet): number | null {
  return c.type === 'hold' ? (s.holdS ?? s.durationS) : s.reps;
}

function qualifies(c: SetCriterion, s: SkillSet, bodyweightKg: number | null): boolean {
  if (s.type === 'warmup') return false;
  if (c.type !== 'negatives' && s.type === 'negative') return false;
  const v = setValue(c, s);
  if (v === null || v <= 0) return false;
  // Reconciliation R5: max_rir is coaching advice only, so RIR never disqualifies a set.
  if (c.type === 'reps') {
    if (c.added_load_bw_pct !== undefined) {
      if (bodyweightKg === null) return false;
      const added = s.addedKg ?? s.weightKg ?? 0;
      if (added < (c.added_load_bw_pct / 100) * bodyweightKg) return false;
    }
  }
  if (c.type === 'negatives' && s.durationS !== null && s.reps !== null && s.reps > 0) {
    if (s.durationS / s.reps < c.eccentric_s) return false;
  }
  return true;
}

interface SideScore {
  pct: number;
  raw: number;
  met: boolean;
  values: number[];
}

function scoreValues(values: number[], sets: number, target: number): SideScore {
  const top = [...values].sort((a, b) => b - a).slice(0, sets);
  let pct = 0;
  let raw = 0;
  for (const v of top) {
    pct += Math.min(1, v / target);
    raw += v / target;
  }
  return { pct: pct / sets, raw: raw / sets, met: top.length === sets && top.every((v) => v >= target), values: top };
}

function fmtValues(values: number[], unit: string): string {
  if (values.length === 0) return '0';
  const first = values[0]!;
  if (values.every((v) => v === first)) return `${values.length} × ${fmtNum(first)}${unit}`;
  return `${values.map(fmtNum).join(', ')}${unit}`;
}

/** The exercises whose sets count for a step: its own and its criterion's `alt_exercise_ids`. */
export function stepExerciseIds(step: { exerciseId: string | null; criterion: { type: string; alt_exercise_ids?: string[] } }): Set<string> {
  const ids = new Set<string>(step.criterion.alt_exercise_ids ?? []);
  if (step.exerciseId !== null) ids.add(step.exerciseId);
  return ids;
}

/** Scores one session's sets of the step exercise against a set-based criterion. */
export function scoreSession(c: SetCriterion, sets: SkillSet[], bodyweightKg: number | null): SessionResult {
  const unit = c.type === 'hold' ? ' s' : '';
  const qualifying = sets.filter((s) => qualifies(c, s, bodyweightKg));
  const valueOf = (s: SkillSet) => setValue(c, s) as number;
  let targetLabel = `${c.sets} × ${fmtNum(c.target)}${unit}`;
  if (c.type === 'negatives') targetLabel += ' negatives';
  if (c.per_side) targetLabel += ' per side';
  if (c.type === 'reps' && c.added_load_bw_pct !== undefined) targetLabel += ` at +${fmtNum(c.added_load_bw_pct)}% BW`;

  if (c.per_side) {
    const left = scoreValues(qualifying.filter((s) => s.side !== 'right').map(valueOf), c.sets, c.target);
    const right = scoreValues(qualifying.filter((s) => s.side !== 'left').map(valueOf), c.sets, c.target);
    return {
      pct: Math.min(left.pct, right.pct),
      raw: Math.min(left.raw, right.raw),
      met: left.met && right.met,
      summary: `L ${fmtValues(left.values, unit)} · R ${fmtValues(right.values, unit)} of ${targetLabel}`,
    };
  }
  const all = scoreValues(qualifying.map(valueOf), c.sets, c.target);
  return { pct: all.pct, raw: all.raw, met: all.met, summary: `${fmtValues(all.values, unit)} of ${targetLabel}` };
}

/** Spec §13 K3: a set-based step's criterion was met in at least one workout of `sets` (its own or alternate exercises). */
export function stepAchieved(step: EngineSkillStep, sets: SkillSet[], bodyweightKg: number | null): boolean {
  const c = step.criterion;
  if (c.type !== 'reps' && c.type !== 'hold' && c.type !== 'negatives') return false;
  const counts = stepExerciseIds(step);
  const byWorkout = new Map<string, SkillSet[]>();
  for (const s of sets) if (counts.has(s.exerciseId)) byWorkout.set(s.workoutId, [...(byWorkout.get(s.workoutId) ?? []), s]);
  return [...byWorkout.values()].some((w) => scoreSession(c, w, bodyweightKg).met);
}

/**
 * Spec §13 K3: where a new goal starts, from what the history already shows. A step met in any workout is achieved,
 * and so is every step it requires (doing Bulgarian split squats implies the split squat). The goal starts at the first
 * step in ladder order that is not achieved and whose prerequisites in the skill all are; at the last step when every
 * step is achieved; at the first step without history.
 */
export function inferStartStepId(steps: EngineSkillStep[], sets: SkillSet[], bodyweightKg: number | null): string | null {
  const ordered = [...steps].sort((a, b) => a.sort - b.sort);
  if (ordered.length === 0) return null;
  const inSkill = new Set(ordered.map((s) => s.id));
  const achieved = new Set<string>();
  for (const s of ordered) {
    if (!stepAchieved(s, sets, bodyweightKg)) continue;
    achieved.add(s.id);
    for (const a of ancestorIds(steps, s.id)) achieved.add(a);
  }
  if (achieved.size === 0) return firstStepId(steps);
  const open = ordered.find((s) => !achieved.has(s.id) && s.requires.filter((r) => inSkill.has(r)).every((r) => achieved.has(r)));
  return (open ?? ordered[ordered.length - 1]!).id;
}

export function meetsTarget(c: MeasurementCriterionT, value: number): boolean {
  return c.comparator === 'gte' ? value >= c.target : value <= c.target;
}

/** Share of the way from `baseline` (value when the step started) to the target, 0..1. */
export function measurementPct(c: MeasurementCriterionT, value: number, baseline: number): number {
  if (meetsTarget(c, value)) return 1;
  const span = c.comparator === 'gte' ? c.target - baseline : baseline - c.target;
  if (span <= 0) return 0;
  const gained = c.comparator === 'gte' ? value - baseline : baseline - value;
  return Math.max(0, Math.min(1, gained / span));
}

export function measurementSummary(c: MeasurementCriterionT, value: number): string {
  return `${fmtMeasure(value, c.unit)} (target ${c.comparator === 'lte' ? '≤' : '≥'} ${fmtMeasure(c.target, c.unit)})`;
}

/** Local calendar date (YYYY-MM-DD) of `at` in `timeZone`. */
export function dayKey(at: number, timeZone: string): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(at));
}

export const SKILL_RECENT_SESSIONS = 3;
export const SKILL_READY_SESSIONS = 2;
export const SKILL_STALL_DAYS = 21;
/** Heuristic: set sessions older than this do not count toward readiness or stall. */
export const SKILL_WINDOW_DAYS = 56;
export const SKILL_HISTORY_LIMIT = 12;
export const SKILL_JUMP_WINDOW_DAYS = 14;
const DAY_MS = 86_400_000;
const SET_TREND_EPS = 0.02;
const MEASUREMENT_TREND_EPS = 0.5;

export interface GoalEvaluation {
  goalId: string;
  skillId: string;
  currentStepId: string | null;
  nextStepId: string | null;
  progressPct: number;
  readyToAdvance: boolean;
  stalled: boolean;
  trend: 'up' | 'flat' | 'down' | null;
  bestRecent: SessionScore | null;
  /** Oldest first, at most SKILL_HISTORY_LIMIT. */
  history: SessionScore[];
  advances14d: number;
}

export interface EvaluateOptions {
  now: number;
  timezone: string;
  bodyweightKg: number | null;
}

type EvaluationBase = Pick<GoalEvaluation, 'goalId' | 'skillId' | 'currentStepId' | 'nextStepId' | 'advances14d'>;

/** When the current step became current: its latest history entry, else the goal start. */
export function stepSince(goal: EngineSkillGoal): number {
  for (let i = goal.stepHistory.length - 1; i >= 0; i--) {
    const entry = goal.stepHistory[i]!;
    if (entry.stepId === goal.currentStepId) return entry.at;
  }
  return goal.startedAt;
}

function better(c: MeasurementCriterionT, a: number, b: number): boolean {
  return c.comparator === 'gte' ? a > b : a < b;
}

function measurementSessions(
  c: MeasurementCriterionT,
  ms: EngineSkillMeasurement[],
  baseline: number,
  timeZone: string,
): SessionScore[] {
  const byDay = new Map<string, EngineSkillMeasurement>();
  for (const m of ms) {
    const key = dayKey(m.at, timeZone);
    const current = byDay.get(key);
    if (!current || better(c, m.value, current.value)) byDay.set(key, m);
  }
  return [...byDay.values()]
    .sort((a, b) => a.at - b.at)
    .map((m) => ({
      at: m.at,
      pct: measurementPct(c, m.value, baseline),
      met: meetsTarget(c, m.value),
      raw: c.comparator === 'gte' ? m.value : -m.value,
      summary: measurementSummary(c, m.value),
    }));
}

function trendOf(sessions: SessionScore[], eps: number): GoalEvaluation['trend'] {
  if (sessions.length < 2) return null;
  const last = sessions[sessions.length - 1]!.raw;
  const prev = sessions.slice(-3, -1);
  const mean = prev.reduce((sum, s) => sum + s.raw, 0) / prev.length;
  if (last > mean + eps) return 'up';
  if (last < mean - eps) return 'down';
  return 'flat';
}

function finish(base: EvaluationBase, goal: EngineSkillGoal, sessions: SessionScore[], eps: number, now: number): GoalEvaluation {
  const recent = sessions.slice(-SKILL_RECENT_SESSIONS);
  let best: SessionScore | null = null;
  for (const s of recent) if (best === null || s.pct >= best.pct) best = s;
  const readyToAdvance = recent.filter((s) => s.met).length >= SKILL_READY_SESSIONS;

  const cutoff = now - SKILL_STALL_DAYS * DAY_MS;
  let stalled = false;
  if (!readyToAdvance && stepSince(goal) <= cutoff) {
    const before = sessions.filter((s) => s.at <= cutoff);
    const after = sessions.filter((s) => s.at > cutoff);
    if (before.length > 0 && after.length > 0) {
      stalled = Math.max(...after.map((s) => s.raw)) <= Math.max(...before.map((s) => s.raw));
    }
  }
  return {
    ...base,
    progressPct: best === null ? 0 : pctOf(best),
    readyToAdvance,
    stalled,
    trend: trendOf(sessions, eps),
    bestRecent: best,
    history: sessions.slice(-SKILL_HISTORY_LIMIT),
  };
}

export function evaluateGoal(
  goal: EngineSkillGoal,
  sets: SkillSet[],
  measurements: EngineSkillMeasurement[],
  o: EvaluateOptions,
): GoalEvaluation {
  const steps = goal.skill.steps;
  const step = steps.find((s) => s.id === goal.currentStepId) ?? null;
  const base: EvaluationBase = {
    goalId: goal.id,
    skillId: goal.skill.id,
    currentStepId: step?.id ?? null,
    nextStepId: nextStepId(steps, step?.id ?? null),
    advances14d: advancesBetween(goal.stepHistory, steps, o.now - SKILL_JUMP_WINDOW_DAYS * DAY_MS, o.now),
  };
  const empty: GoalEvaluation = { ...base, progressPct: 0, readyToAdvance: false, stalled: false, trend: null, bestRecent: null, history: [] };
  if (step === null) return empty;
  const c = step.criterion;
  if (c.type === 'self_assessed') return empty;

  if (c.type === 'measurement') {
    const ms = measurements
      .filter((m) => m.skillId === goal.skill.id && m.metric === c.metric && m.at <= o.now)
      .sort((a, b) => a.at - b.at);
    if (ms.length === 0) return empty;
    const since = stepSince(goal);
    const before = ms.filter((m) => m.at <= since);
    const baseline = (before.length > 0 ? before[before.length - 1]! : ms[0]!).value;
    return finish(base, goal, measurementSessions(c, ms, baseline, o.timezone), MEASUREMENT_TREND_EPS, o.now);
  }

  const from = o.now - SKILL_WINDOW_DAYS * DAY_MS;
  const counts = stepExerciseIds(step);
  const byWorkout = new Map<string, SkillSet[]>();
  for (const s of sets) {
    if (!counts.has(s.exerciseId) || s.at > o.now || s.at <= from) continue;
    const list = byWorkout.get(s.workoutId);
    if (list) list.push(s);
    else byWorkout.set(s.workoutId, [s]);
  }
  const sessions = [...byWorkout.values()]
    .filter((list) => list.some((s) => s.type !== 'warmup'))
    .map((list) => ({ at: Math.min(...list.map((s) => s.at)), ...scoreSession(c, list, o.bodyweightKg) }))
    .sort((a, b) => a.at - b.at);
  return finish(base, goal, sessions, SET_TREND_EPS, o.now);
}

/** Active goals, one per skill (latest updatedAt wins), sorted by skill id. */
export function activeGoalsBySkill(goals: EngineSkillGoal[]): EngineSkillGoal[] {
  const bySkill = new Map<string, EngineSkillGoal>();
  for (const g of goals) {
    if (!g.active) continue;
    const current = bySkill.get(g.skill.id);
    if (!current || g.updatedAt > current.updatedAt) bySkill.set(g.skill.id, g);
  }
  return [...bySkill.values()].sort((a, b) => a.skill.id.localeCompare(b.skill.id));
}

export function evaluateSkills(input: EngineInput): GoalEvaluation[] {
  const o = { now: input.now, timezone: input.timezone, bodyweightKg: input.bodyweightKg };
  return activeGoalsBySkill(input.skillGoals).map((g) => evaluateGoal(g, input.sets, input.skillMeasurements, o));
}

export function toSkillSummary(e: GoalEvaluation): SkillSummary {
  return {
    skill_id: e.skillId,
    current_step: e.currentStepId,
    progress_pct: e.progressPct,
    ready_to_advance: e.readyToAdvance,
    stalled: e.stalled,
  };
}
