import type { FedbMuscleMap, MuscleDef } from './types';
import { CANONICAL_MUSCLES, MUSCLEMAP_IDS } from './vocab';

const REGIONS = new Set(['upper', 'arms', 'core', 'lower']);

/** Returns a list of problems; empty means valid. */
export function validateMuscles(muscles: MuscleDef[]): string[] {
  const errors: string[] = [];
  const ids = muscles.map((m) => m.id);
  if (JSON.stringify(ids) !== JSON.stringify(CANONICAL_MUSCLES)) {
    errors.push(`muscles must be exactly the canonical list in order: ${CANONICAL_MUSCLES.join(', ')}`);
  }
  const known = new Set<string>(MUSCLEMAP_IDS);
  for (const m of muscles) {
    if (!REGIONS.has(m.region)) errors.push(`${m.id}: bad region ${m.region}`);
    if (m.musclemap_ids.length === 0) errors.push(`${m.id}: no musclemap_ids`);
    for (const r of m.musclemap_ids) if (!known.has(r)) errors.push(`${m.id}: unknown MuscleMap id ${r}`);
    if (![24, 30, 36].includes(m.tau_h)) errors.push(`${m.id}: tau_h must be 24, 30 or 36`);
    if (m.capacity_c <= 0) errors.push(`${m.id}: capacity_c must be > 0`);
    if (m.weekly_target_min > m.weekly_target_max) errors.push(`${m.id}: weekly min > max`);
  }
  return errors;
}

/** Every free-exercise-db muscle name must map to known canonical muscles. */
export function validateMuscleMap(map: FedbMuscleMap, fedbMuscleNames: Iterable<string>): string[] {
  const errors: string[] = [];
  const canonical = new Set<string>(CANONICAL_MUSCLES);
  for (const name of fedbMuscleNames) if (!map[name]) errors.push(`fedb muscle "${name}" is not mapped`);
  for (const [name, targets] of Object.entries(map)) {
    if (targets.length === 0) errors.push(`"${name}" maps to nothing`);
    for (const t of targets) {
      if (!canonical.has(t.muscle_id)) errors.push(`"${name}" → unknown muscle ${t.muscle_id}`);
      if (!(t.weight > 0 && t.weight <= 1)) errors.push(`"${name}" → ${t.muscle_id}: weight must be in (0, 1]`);
    }
  }
  return errors;
}
