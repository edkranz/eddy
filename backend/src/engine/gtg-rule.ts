import type { Warning } from '../shared/plans';
import { gtgSessionWarnings } from './gtg';
import type { PlanRule } from './validate-plan';

/**
 * M8: warns (never blocks) when GTG work, logged plus every remaining prompt before the session, leaves a primary
 * muscle of the plan's main blocks under 85% at session start. `validatePlan` drops it for a muscle that already has
 * `under_recovered` (reconciliation R6).
 */
export const gtgFatigueRule: PlanRule = (ctx) => {
  const mainExerciseIds = ctx.plan.doc.blocks
    .filter((b) => b.kind === 'main')
    .flatMap((b) => b.items.filter((i) => i.sets.some((s) => s.type !== 'warmup')).map((i) => i.exercise_id));
  return gtgSessionWarnings(ctx.engine, ctx.eventsBefore, { id: ctx.plan.id, at: ctx.plan.at, mainExerciseIds })
    .map((w): Warning => ({ code: 'gtg_fatigue', muscle_id: w.muscleId, exercise_id: w.exerciseId, message: w.message }));
};
