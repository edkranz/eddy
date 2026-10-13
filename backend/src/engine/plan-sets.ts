import type { TemplateDoc } from '../shared/template-doc';
import type { EngineSet } from './types';

/** Spec §7.1: a missing RIR is treated as 2. Planned sets without rir_target use the same default. */
export const DEFAULT_PLANNED_RIR = 2;

/**
 * Converts a planned session into synthetic EngineSets at `at`, so M3's setEvents can project its fatigue.
 * Each plan is one synthetic workout (`workoutId = idPrefix`), which M3's "new exercise" rule needs.
 * The exercises must be in `EngineInput.exercises`, or setEvents skips them.
 */
export function planToEngineSets(doc: TemplateDoc, at: number, idPrefix: string): EngineSet[] {
  const out: EngineSet[] = [];
  let n = 0;
  for (const block of doc.blocks) {
    for (const item of block.items) {
      for (const s of item.sets) {
        const sort = n++;
        out.push({
          id: `${idPrefix}:${sort}`,
          workoutId: idPrefix,
          workoutStartedAt: at,
          exerciseId: item.exercise_id,
          at,
          sort,
          type: s.type,
          side: null,
          reps: s.reps_target ?? s.reps_max ?? s.reps_min ?? null,
          holdS: s.hold_s ?? null,
          weightKg: s.weight_kg ?? null,
          addedKg: s.added_kg ?? null,
          assistKg: s.assist_kg ?? null,
          durationS: s.duration_s ?? null,
          distanceM: s.distance_m ?? null,
          rir: s.type === 'failure' ? 0 : (s.rir_target ?? DEFAULT_PLANNED_RIR),
          rirEstimated: s.type !== 'failure' && s.rir_target === undefined,
          isMaxTest: false,
        });
      }
    }
  }
  return out;
}
