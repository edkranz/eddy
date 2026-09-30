/** Equipment vocabulary shared by exercises.equipment and equipment_profiles.equipment. [] means bodyweight. */
export const EQUIPMENT = [
  'barbell', 'ez_bar', 'dumbbell', 'kettlebell', 'cable', 'machine', 'bands', 'medicine_ball', 'exercise_ball',
  'foam_roller', 'bench', 'pull_up_bar', 'dip_bars', 'rings', 'parallettes', 'other',
] as const;

/**
 * Region IDs of the MuscleMap SwiftUI package (melihcolpan/MuscleMap 1.6.4, Sources/MuscleMap/Data/Muscle.swift,
 * the raw values of `enum Muscle`). Every canonical muscle must map to at least one of these.
 */
export const MUSCLEMAP_IDS = [
  'abs', 'biceps', 'calves', 'chest', 'deltoids', 'feet', 'forearm', 'gluteal', 'hamstring', 'hands', 'head', 'knees',
  'lower-back', 'obliques', 'quadriceps', 'tibialis', 'trapezius', 'triceps', 'upper-back', 'rotator-cuff', 'serratus',
  'rhomboids', 'ankles', 'adductors', 'neck', 'hip-flexors', 'upper-chest', 'lower-chest', 'inner-quad', 'outer-quad',
  'upper-abs', 'lower-abs', 'front-deltoid', 'rear-deltoid', 'upper-trapezius', 'lower-trapezius',
] as const;

/** The 22 canonical muscles, in spec §4 order. */
export const CANONICAL_MUSCLES = [
  'chest', 'front_delts', 'side_delts', 'rear_delts', 'serratus', 'lats', 'upper_back', 'traps', 'lower_back', 'neck',
  'biceps', 'triceps', 'forearms', 'abs', 'obliques', 'hip_flexors', 'glutes', 'quads', 'hamstrings', 'adductors',
  'abductors', 'calves',
] as const;
