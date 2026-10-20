/** Equipment vocabulary shared by exercises.equipment and equipment_profiles.equipment. [] means bodyweight. */
export const EQUIPMENT = [
  'barbell', 'ez_bar', 'dumbbell', 'kettlebell', 'cable', 'machine', 'bands', 'medicine_ball', 'exercise_ball',
  'foam_roller', 'bench', 'pull_up_bar', 'dip_bars', 'rings', 'parallettes',
  'squat_rack', 'box', 'back_extension_bench', 'ghd', 'landmine', 'sled', 'trap_bar', 'suspension_trainer', 'other',
] as const;

/** The 22 canonical muscles, in spec §4 order. */
export const CANONICAL_MUSCLES = [
  'chest', 'front_delts', 'side_delts', 'rear_delts', 'serratus', 'lats', 'upper_back', 'traps', 'lower_back', 'neck',
  'biceps', 'triceps', 'forearms', 'abs', 'obliques', 'hip_flexors', 'glutes', 'quads', 'hamstrings', 'adductors',
  'abductors', 'calves',
] as const;
