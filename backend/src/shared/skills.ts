import { z } from 'zod';

export const SkillKind = z.enum(['strength', 'flexibility']);
export type SkillKind = z.infer<typeof SkillKind>;
export const Comparator = z.enum(['lte', 'gte']);
export type Comparator = z.infer<typeof Comparator>;
export const MeasurementUnit = z.enum(['cm', 'deg', 's']);
export type MeasurementUnit = z.infer<typeof MeasurementUnit>;

const SetCount = z.number().int().min(1).max(10);
/**
 * Other catalogue exercises whose sets also count for a set-based step: variants at least as hard as the step exercise
 * (e.g. the Bulgarian step accepts the dumbbell Bulgarian split squat Hevy imports map to). Spec §13 K2.
 */
const AltExerciseIds = z.array(z.string().min(1)).max(10).optional();

/**
 * Dynamic step: `sets` × `target` reps. `max_rir` is coaching advice shown to the user only; a set that reaches
 * the target counts whatever its RIR (reconciliation R5).
 */
export const RepsCriterion = z
  .object({
    type: z.literal('reps'),
    sets: SetCount,
    target: z.number().int().min(1).max(100),
    max_rir: z.number().int().min(0).max(5).optional(),
    per_side: z.boolean().optional(),
    /** Weighted gate: added load must be ≥ this % of body weight (e.g. 40 for +40% BW). */
    added_load_bw_pct: z.number().positive().max(200).optional(),
    alt_exercise_ids: AltExerciseIds,
  })
  .strict();

/** Static step: `sets` × `target` seconds. */
export const HoldCriterion = z
  .object({
    type: z.literal('hold'),
    sets: SetCount,
    target: z.number().positive().max(600),
    per_side: z.boolean().optional(),
    alt_exercise_ids: AltExerciseIds,
  })
  .strict();

/** Eccentric step: `sets` × `target` negatives, each lowering taking ≥ eccentric_s seconds. */
export const NegativesCriterion = z
  .object({
    type: z.literal('negatives'),
    sets: SetCount,
    target: z.number().int().min(1).max(20),
    eccentric_s: z.number().positive().max(30),
    per_side: z.boolean().optional(),
    alt_exercise_ids: AltExerciseIds,
  })
  .strict();

/** Flexibility step measured with `skill_measurements` (e.g. hip_to_floor ≤ 0 cm). */
export const MeasurementCriterion = z
  .object({
    type: z.literal('measurement'),
    metric: z.string().regex(/^[a-z][a-z0-9_]*$/),
    unit: MeasurementUnit,
    comparator: Comparator,
    target: z.number(),
  })
  .strict();

/** Milestone the user ticks themselves. */
export const SelfAssessedCriterion = z
  .object({ type: z.literal('self_assessed'), description: z.string().min(1) })
  .strict();

export const Criterion = z.discriminatedUnion('type', [
  RepsCriterion,
  HoldCriterion,
  NegativesCriterion,
  MeasurementCriterion,
  SelfAssessedCriterion,
]);
export type Criterion = z.infer<typeof Criterion>;
export type SetCriterion = Extract<Criterion, { type: 'reps' | 'hold' | 'negatives' }>;
export type MeasurementCriterionT = z.infer<typeof MeasurementCriterion>;

export const StepHistoryEntry = z.object({ step_id: z.string(), at: z.string() });
export const StepHistory = z.array(StepHistoryEntry);
export type StepHistory = z.infer<typeof StepHistory>;

/** One element of TrainingState.skills (spec §7.6), exactly these five fields. */
export const SkillSummary = z.object({
  skill_id: z.string(),
  current_step: z.string().nullable(),
  progress_pct: z.number().int().min(0).max(100),
  ready_to_advance: z.boolean(),
  stalled: z.boolean(),
});
export type SkillSummary = z.infer<typeof SkillSummary>;

export const SessionScoreDto = z.object({
  at: z.string(),
  pct: z.number().int().min(0).max(100),
  met: z.boolean(),
  summary: z.string(),
});
export const SkillStepStatus = z.enum(['done', 'current', 'next', 'locked']);
export const SkillStepDto = z.object({
  id: z.string(),
  name: z.string(),
  sort: z.number().int(),
  exercise_id: z.string().nullable(),
  criterion: Criterion,
  criterion_label: z.string(),
  requires: z.array(z.string()),
  status: SkillStepStatus,
});
export const SkillMeasurementDto = z.object({
  id: z.string(),
  at: z.string(),
  metric: z.string(),
  value: z.number(),
  unit: z.string(),
  step_id: z.string().nullable(),
});
export const GoalDto = z.object({
  id: z.string(),
  skill_id: z.string(),
  current_step_id: z.string().nullable(),
  active: z.boolean(),
  started_at: z.string(),
  step_history: StepHistory,
});
export type GoalDto = z.infer<typeof GoalDto>;

/** Response of GET /v1/skills/:id/progress and elements of get_skill_progress. */
export const SkillProgress = z.object({
  as_of: z.string(),
  skill: z.object({
    id: z.string(),
    name: z.string(),
    kind: SkillKind,
    straight_arm: z.boolean(),
    description: z.string(),
  }),
  goal: GoalDto.nullable(),
  current_step_id: z.string().nullable(),
  next_step_id: z.string().nullable(),
  progress_pct: z.number().int().min(0).max(100),
  ready_to_advance: z.boolean(),
  stalled: z.boolean(),
  trend: z.enum(['up', 'flat', 'down']).nullable(),
  best_recent: SessionScoreDto.nullable(),
  history: z.array(SessionScoreDto),
  measurements: z.array(SkillMeasurementDto),
  advances_14d: z.number().int().min(0),
  steps: z.array(SkillStepDto),
});
export type SkillProgress = z.infer<typeof SkillProgress>;

export function fmtNum(n: number): string {
  return Number.isInteger(n) ? String(n) : n.toFixed(1);
}

export function fmtMeasure(value: number, unit: MeasurementUnit): string {
  return unit === 'deg' ? `${fmtNum(value)}°` : `${fmtNum(value)} ${unit}`;
}

export function criterionLabel(c: Criterion): string {
  switch (c.type) {
    case 'reps': {
      let s = `${c.sets} × ${c.target}`;
      if (c.per_side) s += ' per side';
      if (c.added_load_bw_pct !== undefined) s += ` at +${fmtNum(c.added_load_bw_pct)}% BW`;
      if (c.max_rir !== undefined) s += ` (RIR ≤ ${c.max_rir})`;
      return s;
    }
    case 'hold':
      return `${c.sets} × ${fmtNum(c.target)} s${c.per_side ? ' per side' : ''}`;
    case 'negatives':
      return `${c.sets} × ${c.target} negatives (${fmtNum(c.eccentric_s)} s down)${c.per_side ? ' per side' : ''}`;
    case 'measurement':
      return `${c.metric.replace(/_/g, ' ')} ${c.comparator === 'lte' ? '≤' : '≥'} ${fmtMeasure(c.target, c.unit)}`;
    case 'self_assessed':
      return c.description;
  }
}
