import { CANONICAL_MUSCLES, EQUIPMENT } from './vocab';

export { CANONICAL_MUSCLES };

/** Tracking types a stretch or mobility drill may use. */
export const MOBILITY_TRACKING = ['hold', 'hold_per_side', 'reps_per_side', 'bodyweight_reps', 'duration'] as const;

const LEVELS = ['beginner', 'intermediate', 'expert'];
const SLUG = /^[a-z0-9]+(-[a-z0-9]+)*$/;

export interface CuratedMuscle { muscle_id: string; role: 'primary' | 'secondary' }
export interface CuratedExercise {
  id: string; name: string; source: string; category: string; equipment: string[]; mechanic: string | null;
  force: string | null; level: string; instructions: string[]; tracking_type: string; bw_factor: number | null;
  eccentric_heavy: boolean; straight_arm: boolean; muscles: CuratedMuscle[]; media: unknown[]; aliases: string[];
}

/** Checks one curated stretch/mobility exercise. Returns readable problems; empty means valid. */
export function validateMobilityExercise(ex: CuratedExercise): string[] {
  const errs: string[] = [];
  if (!SLUG.test(ex.id)) errs.push('id is not a lowercase slug');
  if (!ex.name || ex.name.trim() === '') errs.push('name is empty');
  if (ex.category !== 'stretch' && ex.category !== 'mobility') errs.push(`category ${ex.category} is not stretch|mobility`);
  if (!(MOBILITY_TRACKING as readonly string[]).includes(ex.tracking_type)) {
    errs.push(`tracking_type ${ex.tracking_type} is not a stretch/mobility tracking type`);
  }
  if (!LEVELS.includes(ex.level)) errs.push(`level ${ex.level} is not beginner|intermediate|expert`);
  // Reconciliation R2: [] means body weight only; every entry is in the shared vocabulary.
  if (!Array.isArray(ex.equipment)) errs.push('equipment is not a list');
  else for (const eq of ex.equipment) {
    if (!(EQUIPMENT as readonly string[]).includes(eq)) errs.push(`equipment "${eq}" is not in the equipment vocabulary`);
  }
  if (!Array.isArray(ex.instructions) || ex.instructions.length < 2) errs.push('needs at least 2 instruction lines');
  else ex.instructions.forEach((line, i) => { if (line.trim().length < 20) errs.push(`instruction ${i + 1} is too short`); });
  const seen = new Set<string>();
  let primaries = 0;
  for (const m of ex.muscles ?? []) {
    if (!(CANONICAL_MUSCLES as readonly string[]).includes(m.muscle_id)) errs.push(`unknown muscle ${m.muscle_id}`);
    if (seen.has(m.muscle_id)) errs.push(`muscle ${m.muscle_id} listed twice`);
    seen.add(m.muscle_id);
    if (m.role === 'primary') primaries += 1;
    else if (m.role !== 'secondary') errs.push(`muscle ${m.muscle_id} has role ${String(m.role)}`);
  }
  if (primaries === 0) errs.push('no primary muscle');
  if (ex.bw_factor !== null) errs.push('bw_factor must be null for stretches');
  if (ex.eccentric_heavy || ex.straight_arm) errs.push('stretches are never eccentric_heavy or straight_arm');
  return errs;
}

const SMR = /(^|[\s-])smr$/i;
const REP_DRILL = /\b(circles?|raises?|swings?|hops|groiners|inchworm|lunge|squats?|kick|touchers|toe touches|superman|windmills|rotation|dynamic|elbows back|shoulder raise|iron crosses|curl|pelvic tilt|vacuum)\b/i;

/** Tracking type a stretch gets from its name: foam rolling is timed, rep drills count reps, the rest are holds. */
export function stretchTrackingFromName(name: string): 'hold' | 'duration' | 'bodyweight_reps' {
  if (SMR.test(name)) return 'duration';
  if (REP_DRILL.test(name)) return 'bodyweight_reps';
  return 'hold';
}

/** Tracking type for a stretch/mobility row whose current type is not timed or rep-based. */
export function defaultStretchTracking(ex: { name: string; category: string; tracking_type: string }): string {
  if (ex.category !== 'stretch' && ex.category !== 'mobility') return ex.tracking_type;
  if ((MOBILITY_TRACKING as readonly string[]).includes(ex.tracking_type)) return ex.tracking_type;
  return stretchTrackingFromName(ex.name);
}

/** True when the guided player can time this exercise: timed tracking, or a rep drill that is a stretch/mobility move. */
export function isGuidableExercise(ex: { category: string; tracking_type: string }): boolean {
  if (['hold', 'hold_per_side', 'duration'].includes(ex.tracking_type)) return true;
  return ['reps_per_side', 'bodyweight_reps'].includes(ex.tracking_type) && (ex.category === 'stretch' || ex.category === 'mobility');
}

export interface TemplateSetSrc { type: string; reps_min?: number; reps_max?: number; hold_s?: number; duration_s?: number }
export interface TemplateItemSrc { exercise_id: string; rest_s?: number; notes?: string; sets: TemplateSetSrc[] }
export interface TemplateDocSrc { v: 1; guided?: boolean; blocks: { kind: 'warmup' | 'main' | 'cooldown'; items: TemplateItemSrc[] }[] }
export interface RoutineTemplateSource { id: string; name: string; description: string; doc: TemplateDocSrc }
export interface RoutineTemplate extends RoutineTemplateSource { focus_muscles: string[] }
export interface ExerciseLite { id: string; category: string; tracking_type: string; muscles: { muscle_id: string; role: string }[] }

function setTimingError(tracking: string, set: TemplateSetSrc, label: string): string | null {
  const pos = (n: number | undefined) => typeof n === 'number' && n > 0;
  if (tracking === 'hold' || tracking === 'hold_per_side') return pos(set.hold_s) ? null : `${label} needs hold_s > 0`;
  if (tracking === 'duration') return pos(set.duration_s) ? null : `${label} needs duration_s > 0`;
  return pos(set.reps_min) && pos(set.duration_s) ? null : `${label} needs reps_min > 0 and duration_s > 0`;
}

/** Validates the built-in templates against the final exercise list and adds each one's primary focus muscles. */
export function buildRoutineTemplates(sources: RoutineTemplateSource[], exercises: Map<string, ExerciseLite>): RoutineTemplate[] {
  const ids = new Set<string>();
  return sources.map((t) => {
    const errs: string[] = [];
    if (!SLUG.test(t.id)) errs.push('id is not a lowercase slug');
    if (ids.has(t.id)) errs.push('duplicate id');
    ids.add(t.id);
    if (!t.name?.trim()) errs.push('name is empty');
    if (t.doc?.v !== 1) errs.push('doc.v must be 1');
    if (t.doc?.guided !== true) errs.push('built-in templates must set guided: true');
    if (!Array.isArray(t.doc?.blocks) || t.doc.blocks.length === 0) errs.push('doc has no blocks');
    const focus = new Set<string>();
    for (const block of t.doc?.blocks ?? []) {
      if (!['warmup', 'main', 'cooldown'].includes(block.kind)) errs.push(`bad block kind ${block.kind}`);
      for (const item of block.items) {
        const ex = exercises.get(item.exercise_id);
        if (!ex) { errs.push(`unknown exercise ${item.exercise_id}`); continue; }
        if (!isGuidableExercise(ex)) { errs.push(`${item.exercise_id} is not guidable`); continue; }
        if (item.rest_s !== undefined && (!Number.isInteger(item.rest_s) || item.rest_s < 0)) errs.push(`${item.exercise_id} rest_s must be a non-negative integer`);
        if (item.sets.length === 0) errs.push(`${item.exercise_id} has no sets`);
        item.sets.forEach((set, i) => {
          const err = setTimingError(ex.tracking_type, set, `${item.exercise_id} set ${i + 1}`);
          if (err) errs.push(err);
        });
        for (const m of ex.muscles) if (m.role === 'primary') focus.add(m.muscle_id);
      }
    }
    if (errs.length) throw new Error(`routine template ${t.id}: ${errs.join('; ')}`);
    return { ...t, focus_muscles: [...focus].sort() };
  });
}
