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
