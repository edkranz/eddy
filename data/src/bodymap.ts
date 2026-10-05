// Regions drawn by Eddy's own body map (ios/Eddy/Core/BodyMap/BodyMapArtwork.swift, generated from
// ios/scripts/bodymap/{front,back}.svg). Ids are "<view>:<region>"; a region is named after the one
// canonical muscle it shows. The DB/wire column keeps its M1 name, `musclemap_ids`.
// BodyMapArtworkTests (iOS) checks this list against the drawn artwork.
export const BODY_MAP_REGIONS = {
  front: [
    'abductors', 'abs', 'adductors', 'biceps', 'calves', 'chest', 'forearms', 'front_delts', 'hip_flexors', 'neck',
    'obliques', 'quads', 'serratus', 'side_delts', 'traps', 'triceps',
  ],
  back: [
    'abductors', 'adductors', 'calves', 'forearms', 'glutes', 'hamstrings', 'lats', 'lower_back', 'neck', 'obliques',
    'rear_delts', 'side_delts', 'traps', 'triceps', 'upper_back',
  ],
} as const satisfies Record<'front' | 'back', readonly string[]>;

/** The canonical 22 muscles (spec §4) → body map regions. Every muscle has its own regions. */
export const CANONICAL_BODY_MAP_IDS: Record<string, string[]> = {
  chest: ['front:chest'],
  front_delts: ['front:front_delts'],
  side_delts: ['front:side_delts', 'back:side_delts'],
  rear_delts: ['back:rear_delts'],
  serratus: ['front:serratus'],
  lats: ['back:lats'],
  upper_back: ['back:upper_back'],
  traps: ['front:traps', 'back:traps'],
  lower_back: ['back:lower_back'],
  neck: ['front:neck', 'back:neck'],
  biceps: ['front:biceps'],
  triceps: ['front:triceps', 'back:triceps'],
  forearms: ['front:forearms', 'back:forearms'],
  abs: ['front:abs'],
  obliques: ['front:obliques', 'back:obliques'],
  hip_flexors: ['front:hip_flexors'],
  glutes: ['back:glutes'],
  quads: ['front:quads'],
  hamstrings: ['back:hamstrings'],
  adductors: ['front:adductors', 'back:adductors'],
  abductors: ['front:abductors', 'back:abductors'],
  calves: ['front:calves', 'back:calves'],
};

export function isValidBodyMapId(id: string): boolean {
  const [view, region, ...rest] = id.split(':');
  if (rest.length > 0 || region === undefined) return false;
  if (view !== 'front' && view !== 'back') return false;
  return (BODY_MAP_REGIONS[view] as readonly string[]).includes(region);
}

/** Error strings for muscles with no region ids or ids the body map does not draw. Empty = valid. */
export function bodyMapIdErrors(muscles: { id: string; musclemap_ids: string[] }[]): string[] {
  const errors: string[] = [];
  for (const m of muscles) {
    if (m.musclemap_ids.length === 0) errors.push(`${m.id}: no body map region ids`);
    for (const id of m.musclemap_ids) {
      if (!isValidBodyMapId(id)) errors.push(`${m.id}: invalid body map region id "${id}"`);
    }
  }
  return errors;
}
