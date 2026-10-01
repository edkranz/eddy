// MuscleMap 1.6.4 (github.com/melihcolpan/MuscleMap) regions drawn on BOTH the male and female
// body for each view, from Sources/MuscleMap/Data/{Male,Female}{Front,Back}Paths.swift.
// musclemap_ids use "<view>:<MuscleMap.Muscle rawValue>" because the same region id
// ("deltoids") means side delts on the front view and rear delts on the back view.
export const MUSCLEMAP_REGIONS = {
  front: [
    'abs', 'adductors', 'ankles', 'biceps', 'calves', 'chest', 'deltoids', 'feet', 'forearm', 'front-deltoid',
    'hands', 'hip-flexors', 'inner-quad', 'knees', 'lower-abs', 'lower-chest', 'neck', 'obliques', 'outer-quad',
    'quadriceps', 'serratus', 'tibialis', 'trapezius', 'triceps', 'upper-abs', 'upper-chest',
  ],
  back: [
    'adductors', 'calves', 'deltoids', 'feet', 'forearm', 'gluteal', 'hamstring', 'hands', 'lower-back', 'neck',
    'trapezius', 'triceps', 'upper-back',
  ],
} as const satisfies Record<'front' | 'back', readonly string[]>;

/** The canonical 22 muscles (spec §4) → MuscleMap regions. Shared regions are painted with the
 *  least-recovered muscle and list every muscle when tapped. */
export const CANONICAL_MUSCLEMAP_IDS: Record<string, string[]> = {
  chest: ['front:chest'],
  front_delts: ['front:front-deltoid'],
  side_delts: ['front:deltoids'],
  rear_delts: ['back:deltoids'],
  serratus: ['front:serratus'],
  lats: ['back:upper-back'],
  upper_back: ['back:upper-back'],
  traps: ['front:trapezius', 'back:trapezius'],
  lower_back: ['back:lower-back'],
  neck: ['front:neck', 'back:neck'],
  biceps: ['front:biceps'],
  triceps: ['front:triceps', 'back:triceps'],
  forearms: ['front:forearm', 'back:forearm'],
  abs: ['front:abs'],
  obliques: ['front:obliques'],
  hip_flexors: ['front:hip-flexors'],
  glutes: ['back:gluteal'],
  quads: ['front:quadriceps'],
  hamstrings: ['back:hamstring'],
  adductors: ['front:adductors', 'back:adductors'],
  abductors: ['back:gluteal'],
  calves: ['front:calves', 'back:calves'],
};

export function isValidMusclemapId(id: string): boolean {
  const [view, region, ...rest] = id.split(':');
  if (rest.length > 0 || region === undefined) return false;
  if (view !== 'front' && view !== 'back') return false;
  return (MUSCLEMAP_REGIONS[view] as readonly string[]).includes(region);
}

/** Error strings for muscles with no ids or ids MuscleMap cannot draw. Empty = valid. */
export function musclemapIdErrors(muscles: { id: string; musclemap_ids: string[] }[]): string[] {
  const errors: string[] = [];
  for (const m of muscles) {
    if (m.musclemap_ids.length === 0) errors.push(`${m.id}: no musclemap_ids`);
    for (const id of m.musclemap_ids) {
      if (!isValidMusclemapId(id)) errors.push(`${m.id}: invalid musclemap id "${id}"`);
    }
  }
  return errors;
}
