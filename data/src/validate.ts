import { validateMedia } from './media';
import { validateMuscles } from './muscles';
import { CATEGORIES, TRACKING_TYPES, type Reference } from './types';
import { EQUIPMENT } from './vocab';

const SLUG = /^[a-z0-9]+(-[a-z0-9]+)*$/;
const BODYWEIGHT_TYPES = new Set(['bodyweight_reps', 'reps_per_side', 'hold', 'hold_per_side']);

/** Schema checks for the whole reference set (spec §12). Returns problems; empty means valid. */
export function validateReference(ref: Reference): string[] {
  const errors = validateMuscles(ref.muscles);
  const muscleIds = new Set(ref.muscles.map((m) => m.id));
  const equipment = new Set<string>(EQUIPMENT);
  const categories = new Set<string>(CATEGORIES);
  const tracking = new Set<string>(TRACKING_TYPES);
  const seen = new Set<string>();
  const names = new Map<string, string>();

  for (const e of ref.exercises) {
    if (seen.has(e.id)) errors.push(`${e.id}: duplicate id`);
    seen.add(e.id);
    if (!SLUG.test(e.id)) errors.push(`${e.id}: id is not a slug`);
    if (!categories.has(e.category)) errors.push(`${e.id}: bad category ${e.category}`);
    if (!tracking.has(e.tracking_type)) errors.push(`${e.id}: bad tracking_type ${e.tracking_type}`);
    for (const q of e.equipment) if (!equipment.has(q)) errors.push(`${e.id}: unknown equipment ${q}`);
    if (!e.muscles.some((m) => m.role === 'primary')) errors.push(`${e.id}: no primary muscle`);
    const mids = e.muscles.map((m) => m.muscle_id);
    if (new Set(mids).size !== mids.length) errors.push(`${e.id}: muscle listed twice`);
    for (const m of mids) if (!muscleIds.has(m)) errors.push(`${e.id}: unknown muscle ${m}`);
    if (e.bw_factor !== null && !BODYWEIGHT_TYPES.has(e.tracking_type)) errors.push(`${e.id}: bw_factor on a loaded exercise`);
    errors.push(...validateMedia(e.id, e.media));
    for (const label of [e.name, ...e.aliases]) {
      const key = label.trim().toLowerCase();
      const owner = names.get(key);
      if (owner && owner !== e.id) errors.push(`${e.id}: name/alias "${label}" already used by ${owner}`);
      names.set(key, e.id);
    }
  }
  return errors;
}
