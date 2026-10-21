import { ApiError } from '../lib/errors';
import { rankByName } from '../lib/fuzzy';

/**
 * Equipment vocabulary (contracts §12.3), a copy of data/src/vocab.ts EQUIPMENT for the Worker bundle.
 * test/vocab.test.ts keeps the two in step. `[]` means body weight only.
 */
export const EQUIPMENT = [
  'barbell', 'ez_bar', 'dumbbell', 'kettlebell', 'cable', 'machine', 'bands', 'medicine_ball', 'exercise_ball',
  'foam_roller', 'bench', 'pull_up_bar', 'dip_bars', 'rings', 'parallettes',
  'squat_rack', 'box', 'back_extension_bench', 'ghd', 'landmine', 'sled', 'trap_bar', 'suspension_trainer', 'other',
] as const;

const BODYWEIGHT = new Set(['bodyweight', 'body weight', 'body only', 'none']);

/** Common names for vocabulary items, keyed by slug (lower case, spaces and hyphens as underscores). */
const SYNONYMS = new Map<string, string>([
  ['power_rack', 'squat_rack'], ['rack', 'squat_rack'],
  ['step', 'box'], ['plyo_box', 'box'],
  ['hyperextension', 'back_extension_bench'], ['45_degree_bench', 'back_extension_bench'],
  ['glute_ham', 'ghd'],
  ['trx', 'suspension_trainer'], ['suspension', 'suspension_trainer'],
]);

/**
 * Normalises equipment names to the vocabulary ("Pull-up bar" → pull_up_bar; "bodyweight" is dropped) and dedupes.
 * Unknown names fail with a did-you-mean.
 */
export function normaliseEquipment(input: readonly string[]): string[] {
  const out = new Set<string>();
  const errors: string[] = [];
  for (const raw of input) {
    const key = raw.trim().toLowerCase();
    if (BODYWEIGHT.has(key)) continue;
    const slug = key.replace(/[^a-z0-9]+/g, '_').replace(/^_|_$/g, '');
    const hit = EQUIPMENT.find((e) => e === slug || e === slug.replace(/s$/, '') || e.replace(/s$/, '') === slug)
      ?? SYNONYMS.get(slug) ?? SYNONYMS.get(slug.replace(/s$/, ''));
    if (hit) {
      out.add(hit);
      continue;
    }
    const near = rankByName(raw.replace(/_/g, ' '), EQUIPMENT, (e) => [e.replace(/_/g, ' ')], 2).filter((r) => r.score >= 0.2).map((r) => `'${r.item}'`);
    errors.push(`unknown equipment '${raw}'${near.length ? `; did you mean ${near.join(' or ')}?` : ''}`);
  }
  if (errors.length > 0) throw new ApiError(400, 'bad_request', `${errors.join('; ')}. Valid equipment: ${EQUIPMENT.join(', ')} ([] = body weight only)`);
  return EQUIPMENT.filter((e) => out.has(e));
}
