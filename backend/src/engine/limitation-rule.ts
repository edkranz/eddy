import type { Warning } from '../shared/plans';
import { isStretchExercise } from './stretch';
import type { PlanRule } from './validate-plan';

/**
 * #40 - Limitations and coach tasks: one `limitation` warning for each exercise of the plan that an `active` limitation
 * covers, either by listing the exercise or because the exercise's primary muscles meet its `muscle_ids`. A stretch or
 * mobility item matches only when listed (stretching a muscle is not loading it). `watch` and `resolved` limitations
 * do not warn. The code is not in SUPPRESSIBLE_CODES, so no exercise setting can switch it off.
 */
export const limitationRule: PlanRule = (ctx) => {
  const active = (ctx.limitations ?? []).filter((l) => l.status === 'active');
  if (active.length === 0) return [];
  const seen = new Set<string>();
  const out: Warning[] = [];
  for (const block of ctx.plan.doc.blocks) {
    for (const item of block.items) {
      if (seen.has(item.exercise_id)) continue;
      seen.add(item.exercise_id);
      const ex = ctx.exercises.get(item.exercise_id);
      const primary = ex && !isStretchExercise(ex) ? ex.muscles.filter((m) => m.role === 'primary').map((m) => m.muscle_id) : [];
      for (const l of active) {
        if (!l.exercise_ids.includes(item.exercise_id) && !l.muscle_ids.some((m) => primary.includes(m))) continue;
        out.push({
          code: 'limitation',
          exercise_id: item.exercise_id,
          message: `${ex?.name ?? item.exercise_id} conflicts with the active limitation ${l.area}: ${l.rule}`,
        });
      }
    }
  }
  return out;
};
