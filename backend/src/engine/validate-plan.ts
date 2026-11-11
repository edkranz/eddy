import { alternativesMissingText, availableSet, isDoable, missingFor } from '../exercises/doable';
import { formatLocal } from '../lib/zoned';
import { loadsForExercise, nearestLoads, type AvailableLoads } from '../shared/available-loads';
import type { StoredLimitation } from '../shared/coach';
import { SUPPRESSIBLE_CODES, type ExerciseSettings } from '../shared/exercise-settings';
import type { TimeSource, Warning } from '../shared/plans';
import type { TemplateDoc } from '../shared/template-doc';
import { readyAt, recoveryAt } from './recovery';
import { allEvents } from './events';
import { gtgFatigueRule } from './gtg-rule';
import { limitationRule } from './limitation-rule';
import { interferenceRule, type PlannedSessionRef } from './interference';
import { planToEngineSets } from './plan-sets';
import { skillStepJumpRule, straightArmSpacingRule } from './skill-rules';
import type { EngineInput, FatigueEvent, MuscleParams } from './types';
import { isStretchExercise } from './stretch';
import { timeFields, timeNote } from './time-source';

export const UNDER_RECOVERED_PCT = 85;
const WEEK_MS = 7 * 86_400_000;

export interface PlanExercise {
  id: string;
  name: string;
  /** M7: stretch/mobility items never make a muscle "trained" (spec §7.1). Absent means a training exercise. */
  category?: string;
  equipment: string[];
  /** Other equipment sets that also work; `[]` inside means body weight. Absent means none. */
  equipmentAlternatives?: string[][];
  muscles: { muscle_id: string; role: 'primary' | 'secondary' }[];
  straightArm: boolean;
}
export interface ProjectedPlan { id: string; doc: TemplateDoc; at: number }
export interface PlanProfile { id: string; name: string; equipment: string[]; available_loads?: AvailableLoads }
export interface PlanValidationInput {
  engine: EngineInput;
  exercises: Map<string, PlanExercise>;
  profile: PlanProfile | null;
  plan: ProjectedPlan;
  earlierPlans: ProjectedPlan[];
  /**
   * M5: planned sessions in the 48 h after this plan (one variant per slot). Only straight_arm_spacing reads them;
   * they never enter the fatigue projection.
   */
  laterPlans?: ProjectedPlan[];
  /**
   * M6: planned sessions on the day before, the same day and the day after (not alternatives in the candidate's
   * variant group). Only the interference rule reads them; they never enter the fatigue projection.
   */
  otherPlanned?: PlannedSessionRef[];
  /** #38 - Per-exercise rules: the athlete's settings by exercise id. Defaults to `engine.exerciseSettings`. */
  exerciseSettings?: Map<string, ExerciseSettings>;
  /** #40 - Limitations and coach tasks: the athlete's limitations. Only the limitation rule reads them (the `active` ones warn). */
  limitations?: StoredLimitation[];
  timezone: string;
  /**
   * #34 - Training time per weekday: where `plan.at` came from. The time-based warnings (under_recovered, gtg_fatigue)
   * then carry projected_at and time_source and name the source in their message; absent, they carry neither.
   */
  timeSource?: TimeSource;
}
export interface PlanRuleContext extends PlanValidationInput {
  /** History plus earlier planned sessions, excluding this plan (reconciliation R6). */
  eventsBefore: FatigueEvent[];
  /** History plus earlier planned sessions plus this plan. */
  eventsWithPlan: FatigueEvent[];
  trainedMuscles: Set<string>;
  muscleParams: Map<string, MuscleParams>;
}
export type PlanRule = (ctx: PlanRuleContext) => Warning[];

export function trainedMuscles(doc: TemplateDoc, exercises: Map<string, PlanExercise>): Set<string> {
  const out = new Set<string>();
  for (const block of doc.blocks) {
    for (const item of block.items) {
      if (!item.sets.some((s) => s.type !== 'warmup')) continue;
      const ex = exercises.get(item.exercise_id);
      if (!ex || isStretchExercise(ex)) continue; // spec §7.1: stretching a muscle never needs it recovered
      for (const m of ex.muscles) if (m.role === 'primary') out.add(m.muscle_id);
    }
  }
  return out;
}

export function projectEvents(engine: EngineInput, plans: ProjectedPlan[], at: number): FatigueEvent[] {
  const extra = plans.flatMap((p) => planToEngineSets(p.doc, p.at, p.id));
  const input: EngineInput = { ...engine, now: at, sets: [...engine.sets, ...extra] };
  // M3's allEvents is the one list of fatigue sources (M6 adds activities, M8 adds GTG sets there).
  return allEvents(input);
}

const fmtSets = (n: number) => (Number.isInteger(n) ? String(n) : n.toFixed(1));

export const underRecoveredRule: PlanRule = (ctx) => {
  const at = ctx.plan.at;
  const out: Warning[] = [];
  for (const muscleId of ctx.trainedMuscles) {
    const params = ctx.muscleParams.get(muscleId);
    if (!params) continue;
    const events = ctx.eventsBefore.filter((e) => e.muscleId === muscleId);
    const pct = recoveryAt(events, params, at, ctx.engine.trainingStatus);
    if (pct >= UNDER_RECOVERED_PCT) continue;
    const ready = readyAt(events, params, at, ctx.engine.trainingStatus, UNDER_RECOVERED_PCT);
    out.push({
      code: 'under_recovered',
      muscle_id: muscleId,
      message:
        `${muscleId} projected ${Math.round(pct)}% recovered at ${formatLocal(at, ctx.timezone)}${timeNote(ctx.timeSource)} (below ${UNDER_RECOVERED_PCT}%)` +
        (ready ? `; reaches ${UNDER_RECOVERED_PCT}% around ${formatLocal(ready, ctx.timezone)}` : ''),
      ...timeFields(at, ctx.timezone, ctx.timeSource),
    });
  }
  return out;
};

export const overWeeklyMaxRule: PlanRule = (ctx) => {
  const at = ctx.plan.at;
  const inWeek = (e: FatigueEvent) => e.at > at - WEEK_MS && e.at <= at;
  const sum = (events: FatigueEvent[], muscleId: string) =>
    events.filter((e) => e.muscleId === muscleId && inWeek(e)).reduce((t, e) => t + e.hardSets, 0);
  const touched = new Set(ctx.eventsWithPlan.filter((e) => e.at === at && e.hardSets > 0).map((e) => e.muscleId));
  const out: Warning[] = [];
  for (const muscleId of touched) {
    const params = ctx.muscleParams.get(muscleId);
    if (!params) continue;
    const total = sum(ctx.eventsWithPlan, muscleId);
    if (total <= params.weeklyMax) continue;
    out.push({
      code: 'over_weekly_max',
      muscle_id: muscleId,
      message: `${muscleId} would reach ${fmtSets(total)} hard sets in the 7 days to this session (weekly max ${fmtSets(params.weeklyMax)}; ${fmtSets(sum(ctx.eventsBefore, muscleId))} before this plan)`,
    });
  }
  return out;
};

export const equipmentMissingRule: PlanRule = (ctx) => {
  if (!ctx.profile) return [];
  const have = availableSet(ctx.profile.equipment);
  const seen = new Set<string>();
  const out: Warning[] = [];
  for (const block of ctx.plan.doc.blocks) {
    for (const item of block.items) {
      if (seen.has(item.exercise_id)) continue;
      seen.add(item.exercise_id);
      const ex = ctx.exercises.get(item.exercise_id);
      if (!ex) continue;
      const needs = { equipment: ex.equipment, equipmentAlternatives: ex.equipmentAlternatives ?? [] };
      if (isDoable(needs, have)) continue;
      const alt = alternativesMissingText(needs, have);
      out.push({
        code: 'equipment_missing',
        exercise_id: ex.id,
        message:
          `${ctx.profile.name} has no ${missingFor(needs, have).join(', ')}${alt ? ` (or ${alt})` : ''}. ` +
          'Add it to the profile if the gym has one, or pick another exercise.',
      });
    }
  }
  return out;
};

/**
 * #42 - Available loads: one `load_unavailable` warning per exercise whose non-warmup weights are not loads the plan's
 * profile has (its mapped stack, or pairs of its dumbbells), naming the nearest loads below and above each.
 */
export const loadUnavailableRule: PlanRule = (ctx) => {
  const loads = ctx.profile?.available_loads;
  if (!loads) return [];
  const seen = new Set<string>();
  const out: Warning[] = [];
  for (const block of ctx.plan.doc.blocks) {
    for (const item of block.items) {
      if (seen.has(item.exercise_id)) continue;
      seen.add(item.exercise_id);
      const ex = ctx.exercises.get(item.exercise_id);
      const available = loadsForExercise(loads, item.exercise_id, ex?.equipment ?? []);
      if (!available || available.length === 0) continue;
      const bad = new Map<number, string>();
      for (const s of item.sets) {
        if (s.type === 'warmup' || typeof s.weight_kg !== 'number' || s.weight_kg <= 0 || bad.has(s.weight_kg)) continue;
        const near = nearestLoads(available, s.weight_kg);
        if (near.exact) continue;
        const parts = [near.below !== null ? `${near.below} kg below` : null, near.above !== null ? `${near.above} kg above` : null]
          .filter(Boolean).join(' and ');
        bad.set(s.weight_kg, `${s.weight_kg} kg (nearest: ${parts})`);
      }
      if (bad.size === 0) continue;
      out.push({
        code: 'load_unavailable',
        exercise_id: item.exercise_id,
        message:
          `${ex?.name ?? item.exercise_id} is planned at ${[...bad.values()].join(', ')}, which ${ctx.profile!.name} cannot load. ` +
          'Use an available load, or update_equipment_profile if the gym has it.',
      });
    }
  }
  return out;
};

/** #39 - Exercise preferences: one `avoided_exercise` warning per distinct avoided exercise in the plan. */
export const avoidedExerciseRule: PlanRule = (ctx) => {
  const settings = ctx.exerciseSettings ?? ctx.engine.exerciseSettings;
  if (!settings || settings.size === 0) return [];
  const seen = new Set<string>();
  const out: Warning[] = [];
  for (const block of ctx.plan.doc.blocks) {
    for (const item of block.items) {
      if (seen.has(item.exercise_id)) continue;
      seen.add(item.exercise_id);
      if (settings.get(item.exercise_id)?.preference !== 'avoid') continue;
      const name = ctx.exercises.get(item.exercise_id)?.name ?? item.exercise_id;
      out.push({
        code: 'avoided_exercise',
        exercise_id: item.exercise_id,
        message: `${name} is on the athlete's avoid list. Pick another exercise, or clear the preference with set_exercise_settings if they want it back.`,
      });
    }
  }
  return out;
};

/** Plan checks. M5 appended straight-arm spacing and skill-step jumps; M6 interference; M8 GTG fatigue. */
export const PLAN_RULES: PlanRule[] = [
  underRecoveredRule,
  overWeeklyMaxRule,
  equipmentMissingRule,
  straightArmSpacingRule,
  skillStepJumpRule,
  interferenceRule,
  gtgFatigueRule,
  avoidedExerciseRule,
  limitationRule,
  loadUnavailableRule,
];

/** Reconciliation R6: a muscle already warned `under_recovered` gets no duplicate `gtg_fatigue`. */
function dropDuplicateGtgWarnings(warnings: Warning[]): Warning[] {
  const under = new Set(warnings.filter((w) => w.code === 'under_recovered').map((w) => w.muscle_id));
  return warnings.filter((w) => w.code !== 'gtg_fatigue' || !under.has(w.muscle_id));
}

const SUPPRESSIBLE: ReadonlySet<string> = new Set(SUPPRESSIBLE_CODES);

/**
 * #38 - Per-exercise rules: drops a warning when the athlete switched that code off for its exercise. Only
 * suppressible codes count, so a safety code (under_recovered, limitation, ...) survives even if one was stored.
 */
export function dropSuppressed(warnings: Warning[], settings: ReadonlyMap<string, ExerciseSettings> | undefined): Warning[] {
  if (!settings || settings.size === 0) return warnings;
  return warnings.filter((w) => {
    if (!w.exercise_id || !SUPPRESSIBLE.has(w.code)) return true;
    return !(settings.get(w.exercise_id)?.suppressWarnings as string[] | undefined)?.includes(w.code);
  });
}

/** Spec §7.7: projects recovery to the planned time, including earlier planned sessions, and returns warnings. Never throws for a valid plan. */
export function validatePlan(input: PlanValidationInput): Warning[] {
  const at = input.plan.at;
  const ctx: PlanRuleContext = {
    ...input,
    eventsBefore: projectEvents(input.engine, input.earlierPlans, at),
    eventsWithPlan: projectEvents(input.engine, [...input.earlierPlans, input.plan], at),
    trainedMuscles: trainedMuscles(input.plan.doc, input.exercises),
    muscleParams: new Map(input.engine.muscles.map((m) => [m.id, m])),
    exerciseSettings: input.exerciseSettings ?? input.engine.exerciseSettings,
  };
  const warnings = dropDuplicateGtgWarnings(PLAN_RULES.flatMap((rule) => rule(ctx)));
  return dropSuppressed(warnings, ctx.exerciseSettings);
}
