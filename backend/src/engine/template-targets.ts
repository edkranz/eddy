import type { TemplateDoc } from '../shared/template-doc';
import type { TemplateTarget } from './types';

/** One logged workout that came from a routine (M3) or plan (M4), with that template's doc. */
export interface TemplateSource { startedAt: number; exerciseIds: string[]; doc: TemplateDoc | null }

/**
 * Spec §7.3: "The rep range comes from the most recent routine or plan."
 * For each exercise, walk sources newest first; the first doc that contains the exercise
 * with a normal/failure set wins. reps_min alone → max = min, and vice versa.
 */
export function templateTargets(sources: TemplateSource[]): Map<string, TemplateTarget> {
  const out = new Map<string, TemplateTarget>();
  const newestFirst = [...sources].sort((a, b) => b.startedAt - a.startedAt);
  for (const src of newestFirst) {
    if (!src.doc) continue;
    for (const exerciseId of src.exerciseIds) {
      if (out.has(exerciseId)) continue;
      const target = targetFromDoc(src.doc, exerciseId);
      if (target) out.set(exerciseId, target);
    }
  }
  return out;
}

function targetFromDoc(doc: TemplateDoc, exerciseId: string): TemplateTarget | null {
  for (const block of doc.blocks) {
    for (const item of block.items) {
      if (item.exercise_id !== exerciseId) continue;
      const set = item.sets.find((s) => s.type === 'normal' || s.type === 'failure');
      if (!set) continue;
      const repsMin = set.reps_min ?? set.reps_max ?? null;
      const repsMax = set.reps_max ?? set.reps_min ?? null;
      return {
        repsMin, repsMax, holdS: set.hold_s ?? null, ...(set.hold_s_max != null ? { holdSMax: set.hold_s_max } : {}),
        rirTarget: set.rir_target ?? null,
      };
    }
  }
  return null;
}
