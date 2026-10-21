import { isStretchExercise } from '../engine/stretch';
import { STRAVA_EXERCISE_TYPE_MAP } from './exercise-type-map';
import { isStravaExerciseType, type StravaExerciseType } from './strava-exercises';

/**
 * Eddy exercise → Strava `exercise_type` (POST /uploads, data_type json; developers.strava.com/docs/uploads, "Supported
 * Exercises"). Strava draws its muscle map from these, so every set needs one Strava accepts.
 *
 * Three steps, each stricter about what it claims: the reference catalog's curated map (exercise-type-map.ts), then name
 * rules for custom and future exercises, then a generic type from the category and primary muscle. A specific type
 * that names the wrong lift is worse than a generic one, so the rules only fire on clear names.
 */

export interface StravaExerciseInput {
  /** Eddy exercise id (the reference catalog's slug, or a custom exercise's uuid). */
  id: string;
  name: string;
  category: string;
  trackingType: string;
  /** Parsed `exercises.muscles` JSON. */
  muscles: readonly { muscle_id: string; role: string }[];
  /** Parsed `exercises.equipment` JSON. */
  equipment: readonly string[];
}

/** What the exercise is loaded with. `bw` is bodyweight, alone or on a bar, rings, parallettes or a bench. */
type Gear = 'barbell' | 'dumbbell' | 'kettlebell' | 'cable' | 'machine' | 'smith' | 'band' | 'rings' | 'bw';

/**
 * A rule's answer: one type, or one per gear. `_` covers any other gear; without it the rule only fires for the gear it
 * lists. A `rings` exercise takes the `bw` answer when the rule has no `rings` one.
 */
type Pick = StravaExerciseType | ({ readonly [g in Gear]?: StravaExerciseType } & { readonly _?: StravaExerciseType });
type Rule = readonly [RegExp, Pick];

/** Lowercase words with punctuation gone and common spellings folded ("Push-Ups" → "push up", "Flyes" → "fly"). */
export function normaliseExerciseName(name: string): string {
  return name
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/['’`]/g, '')
    .replace(/[^a-z0-9]+/g, ' ')
    .trim()
    .replace(/\b(push|pull|chin|sit|step)ups?\b/g, '$1 up')
    .replace(/\b(push|pull|chin|sit|step) ups\b/g, '$1 up')
    .replace(/\bpress ups?\b/g, 'push up')
    .replace(/\bpull ?downs?\b/g, 'pulldown')
    .replace(/\b(push|press) ?downs?\b/g, 'pushdown')
    .replace(/\bpull ?overs?\b/g, 'pullover')
    .replace(/\bpull ?aparts?\b/g, 'pull apart')
    .replace(/\bskull ?crushers?\b/g, 'skull crusher')
    .replace(/\bfl(?:y|ye|yes|ys|ies)\b/g, 'fly')
    .replace(/\btricep\b/g, 'triceps')
    .replace(/\bbicep\b/g, 'biceps')
    .replace(/\b(?:dumbbells|db)\b/g, 'dumbbell')
    .replace(/\b(?:kettlebells|kb)\b/g, 'kettlebell')
    .replace(/\bez ?bar\b/g, 'ez bar');
}

const EQUIPMENT_GEAR: readonly (readonly [string, Gear])[] = [
  ['barbell', 'barbell'], ['ez_bar', 'barbell'], ['dumbbell', 'dumbbell'], ['kettlebell', 'kettlebell'],
  ['cable', 'cable'], ['machine', 'machine'],
];
const BODYWEIGHT_KIT = new Set([
  'pull_up_bar', 'dip_bars', 'rings', 'parallettes', 'bench', 'box', 'suspension_trainer',
]);

/** The name says it first ("Dumbbell Bench Press" on a bench), then the equipment list. Any other load beats bands. */
function gearOf(n: string, equipment: readonly string[]): Gear | undefined {
  if (/\bsmith\b/.test(n)) return 'smith';
  if (/\bkettlebell\b/.test(n)) return 'kettlebell';
  if (/\bdumbbell\b/.test(n)) return 'dumbbell';
  if (/\b(cable|pulley)\b/.test(n)) return 'cable';
  if (/\b(barbell|ez bar)\b/.test(n)) return 'barbell';
  if (/\b(machine|leverage)\b/.test(n)) return 'machine';
  if (/\brings?\b/.test(n)) return 'rings';
  for (const [e, g] of EQUIPMENT_GEAR) if (equipment.includes(e)) return g;
  if (/\b(bands?|banded)\b/.test(n) || equipment.includes('bands')) return 'band';
  if (equipment.includes('rings')) return 'rings';
  if (equipment.every((e) => BODYWEIGHT_KIT.has(e))) return 'bw';
  return undefined;
}

function resolve(pick: Pick, gear: Gear | undefined): StravaExerciseType | undefined {
  if (typeof pick === 'string') return pick;
  return (gear && pick[gear]) ?? (gear === 'rings' ? pick.bw : undefined) ?? pick._;
}

/** Named stretches and warm-ups. Also the only rules a stretch or mobility exercise is matched against. */
const WARM_UP_RULES: readonly Rule[] = [
  [/\b(smr|foam roll(er|ing)?)\b/, 'WARM_UP_GENERIC'],
  [/\bworlds greatest stretch\b/, 'WORLDS_GREATEST_STRETCH'],
  [/\bpigeon\b/, 'PIGEON_POSE'],
  [/\bsleeper stretch\b/, 'SLEEPER_STRETCH'],
  [/\bthread the needle\b/, 'THREAD_THE_NEEDLE_STRETCH'],
  [/\bcat cow\b/, 'CAT_COW'],
  [/\bcobra\b/, 'COBRA'],
  [/\bchilds pose\b/, 'CHILDS_POSE_LAT_STRETCH'],
  [/\barm circles?\b/, 'ARM_CIRCLES'],
  [/\bankle circles?\b/, 'ANKLE_CIRCLES'],
  [/\bstanding hip circles?\b/, 'STANDING_HIP_CIRCLES'],
  [/\bshoulder (circles?|rotations?|cars)\b/, 'SHOULDER_ROTATIONS'],
  [/\bleg swings?\b.*\bside\b|\bside leg swings?\b/, 'SIDE_LEG_SWINGS'],
  [/\bleg swings?\b/, 'FORWARD_AND_BACKWARD_LEG_SWINGS'],
  [/\b(kneeling hip flexor|couch) stretch\b/, 'KNEELING_HIP_FLEXOR_STRETCH'],
  [/\bstanding\b.*\bquad(riceps)? stretch\b/, 'STANDING_QUAD_STRETCH'],
  [/\bseated\b.*\bhamstring stretch\b/, 'SEATED_HAMSTRING_STRETCH'],
  [/\b(lying|supine)\b.*\bhamstring stretch\b/, 'LYING_HAMSTRING_STRETCH'],
  [/\bstanding\b.*\bhamstring stretch\b/, 'STANDING_HAMSTRING_STRETCH'],
  [/\bsoleus\b/, 'SOLEUS_STRETCH'],
  [/\b(heel|calf) drop\b/, 'HEEL_DROP_CALF_STRETCH'],
  [/\b(wall|doorway) (chest|pec) stretch\b/, 'WALL_CHEST_STRETCH'],
  [/\blat stretch\b/, 'LAT_STRETCH'],
  [/\bcross body shoulder stretch\b/, 'CROSS_BODY_SHOULDER_STRETCH'],
  [/\btriceps stretch\b/, 'OVERHEAD_TRICEP_STRETCH'],
  [/\bwall biceps stretch\b/, 'WALL_BICEP_STRETCH'],
  [/\bneck (tilts?|stretch)\b/, 'NECK_TILTS'],
  [/\bspinal twist\b/, 'LYING_SPINAL_TWIST'],
  [/\b(piriformis|figure (4|four)) stretch\b/, 'LYING_PIRIFORMIS_STRETCH'],
  [/\b90 90 hip (switch|switches|rolls?)\b/, 'NINETY_NINETY_HIP_ROLLS'],
  [/\b(thoracic rotation|open book)\b/, 'THORACIC_ROTATION'],
  [/\b(inchworm|walkout)s?\b/, 'WALKOUT'],
];

/** Lifts and drills by name, most specific first. Gear picks the equipment-specific type where Strava has one. */
const STRENGTH_RULES: readonly Rule[] = [
  // Olympic lifts. Before squats and presses: "squat clean", "clean and press", "jerk dip squat".
  [/\bsquat clean\b(?! grip)/, { barbell: 'BARBELL_SQUAT_CLEAN', _: 'CLEAN' }],
  [/\bclean and jerk\b/, 'CLEAN_AND_JERK'],
  [/\b(one|single) arm\b.*\bclean and press\b/, 'SINGLE_ARM_CLEAN_AND_PRESS'],
  [/\bclean and press\b/, { barbell: 'DOUBLE_ARM_CLEAN_AND_PRESS_BARBELL', _: 'DOUBLE_ARM_CLEAN_AND_PRESS' }],
  [/\bhang power clean\b/, { barbell: 'BARBELL_HANG_POWER_CLEAN', _: 'OLYMPIC_LIFT_GENERIC' }],
  [/\bpower clean\b/, { barbell: 'BARBELL_POWER_CLEAN', _: 'CLEAN' }],
  [/\bmuscle clean\b/, 'MUSCLE_CLEAN'],
  [/\bmuscle snatch\b/, 'MUSCLE_SNATCH'],
  [/\b(clean|snatch|jump) shrug\b/, 'JUMP_SHRUG'],
  [/\b(clean|snatch) pull\b/, 'OLYMPIC_LIFT_GENERIC'],
  [/\bsnatch (grip )?deadlift\b/, 'SNATCH_GRIP_DEADLIFT'],
  [/\bclean deadlift\b/, { barbell: 'BARBELL_DEADLIFT', _: 'DEADLIFT_GENERIC' }],
  [/\bclean\b(?! grip)/, { kettlebell: 'KETTLEBELL_CLEAN', dumbbell: 'DUMBBELL_CLEAN', _: 'CLEAN' }],
  [/\bsplit jerk\b/, { barbell: 'BARBELL_SPLIT_JERK', _: 'SPLIT_JERK' }],
  [/\bbehind the neck jerk\b/, 'BEHIND_THE_NECK_JERK'],
  [/\b(push|power) jerk\b/, 'PUSH_JERK'],
  [/\bjerk\b/, { kettlebell: 'PUSH_JERK', _: 'OLYMPIC_LIFT_GENERIC' }],
  [/\bsnatch balance\b/, 'SNATCH_BALANCE'],
  [/\bhang power snatch\b/, 'BARBELL_HANG_POWER_SNATCH'],
  [/\bpower snatch\b/, { barbell: 'BARBELL_POWER_SNATCH', _: 'OLYMPIC_LIFT_GENERIC' }],
  [/\bhang (squat )?snatch\b/, { barbell: 'BARBELL_HANG_SQUAT_SNATCH', _: 'OLYMPIC_LIFT_GENERIC' }],
  [/\b(one|single) arm\b.*\bsnatch\b/, {
    kettlebell: 'SINGLE_ARM_KETTLEBELL_SNATCH', dumbbell: 'SINGLE_ARM_DUMBBELL_SNATCH', _: 'SINGLE_ARM_SNATCH',
  }],
  [/\bsnatch\b/, {
    barbell: 'BARBELL_SNATCH', dumbbell: 'DUMBBELL_DOUBLE_ARM_SNATCH', kettlebell: 'DOUBLE_ARM_SNATCH',
    _: 'OLYMPIC_LIFT_GENERIC',
  }],
  [/\bhigh pull\b/, { barbell: 'BARBELL_HIGH_PULL', _: 'OLYMPIC_LIFT_GENERIC' }],
  [/\bhang pull\b/, { barbell: 'BARBELL_HANG_PULL', dumbbell: 'DUMBBELL_HANG_PULL', _: 'OLYMPIC_LIFT_GENERIC' }],
  [/\bthrusters?\b/, { dumbbell: 'DUMBBELL_THRUSTERS', _: 'THRUSTERS' }],
  [/\bdevil press\b/, 'DEVIL_PRESS'],
  [/\bhalf turkish get up\b/, 'HALF_TURKISH_GET_UP'],
  [/\bturkish get up\b/, 'TURKISH_GET_UP'],

  // Hinges.
  [/\b(single|one) leg(ged)?\b.*\b(romanian|rdl|deadlift)/, {
    dumbbell: 'SINGLE_LEG_DUMBBELL_ROMANIAN_DEADLIFTS', barbell: 'SINGLE_LEG_BARBELL_ROMANIAN_DEADLIFTS',
    bw: 'SINGLE_LEG_BODYWEIGHT_ROMANIAN_DEADLIFTS', _: 'SINGLE_LEG_ROMANIAN_DEADLIFTS',
  }],
  [/\bstaggered (rdl|romanian)/, { barbell: 'BARBELL_STAGGERED_RDLS', _: 'STAGGERED_RDLS' }],
  [/\b(romanian deadlift|rdl)s?\b/, {
    barbell: 'BARBELL_ROMANIAN_DEADLIFT', dumbbell: 'DUMBBELL_ROMANIAN_DEADLIFTS', cable: 'CABLE_RDL',
    _: 'ROMANIAN_DEADLIFTS',
  }],
  [/\b(stiff|straight) leg(ged|s)?\b.*\bdeadlifts?\b/, {
    barbell: 'BARBELL_STRAIGHT_LEG_DEADLIFT', kettlebell: 'KB_STRAIGHT_LEG_DEADLIFT', _: 'STRAIGHT_LEG_DEADLIFT',
  }],
  [/\bsumo deadlifts?\b/, 'SUMO_DEADLIFT'],
  [/\b(trap|hex) bar deadlifts?\b/, 'TRAP_BAR_DEADLIFT'],
  [/\brack pulls?\b/, 'RACK_PULL'],
  [/\bdeadlifts?\b/, {
    barbell: 'BARBELL_DEADLIFT', dumbbell: 'DUMBBELL_DEADLIFT', kettlebell: 'KETTLEBELL_DEADLIFT',
    _: 'DEADLIFT_GENERIC',
  }],
  [/\bgood mornings?\b/, { barbell: 'BARBELL_GOOD_MORNING', cable: 'CABLE_GOOD_MORNING', _: 'GOOD_MORNING' }],

  // Glutes and hips.
  [/\bfrog pumps?\b/, 'FROG_PUMP'],
  [/\b(single|one) leg(ged)?\b.*\bhip thrusts?\b/, {
    dumbbell: 'DUMBBELL_SINGLE_LEG_HIP_THRUST', barbell: 'BARBELL_SINGLE_LEG_HIP_THRUST',
    machine: 'MACHINE_SINGLE_LEG_HIP_THRUST', _: 'SINGLE_LEG_HIP_RAISE',
  }],
  [/\bhip thrusts?\b/, {
    barbell: 'BARBELL_HIP_THRUST', dumbbell: 'DUMBBELL_HIP_THRUST', machine: 'MACHINE_HIP_THRUST', _: 'HIP_THRUST',
  }],
  [/\b(single|one) leg(ged)? (glute|hip) bridges?\b/, 'SINGLE_LEG_GLUTE_BRIDGE'],
  [/\b(glute|hip) bridges?\b|\bbutt lift\b/, { barbell: 'BARBELL_HIP_THRUST_ON_FLOOR', _: 'GLUTE_BRIDGE' }],
  [/\btriceps\b.*\bkickbacks?\b|\bkickbacks?\b.*\btriceps\b/, 'DUMBBELL_KICKBACK'],
  [/\bkickbacks?\b/, {
    cable: 'CABLE_KICKBACK', machine: 'MACHINE_GLUTE_KICKBACK', dumbbell: 'DUMBBELL_KICKBACK',
    _: 'GLUTE_KICKBACK_ON_FLOOR',
  }],
  [/\bdonkey kicks?\b/, 'DONKEY_KICKS'],
  [/\bfire hydrants?\b/, 'FIRE_HYDRANTS'],
  [/\bclam(shell)?s?\b/, { band: 'BANDED_CLAMS', _: 'CLAMS' }],
  [/\babduct(ion|ions|or|ors)?\b/, {
    machine: 'MACHINE_HIP_ABDUCTION', cable: 'CABLE_HIP_ABDUCTION', _: 'HIP_STABILITY_GENERIC',
  }],
  [/\badduct(ion|ions|or|ors)?\b/, { machine: 'MACHINE_HIP_ADDUCTION', _: 'HIP_STABILITY_GENERIC' }],
  [/\b(one|single) arm\b.*\bswings?\b/, {
    kettlebell: 'SINGLE_ARM_KETTLEBELL_SWING', dumbbell: 'SINGLE_ARM_DUMBBELL_SWING',
  }],
  [/\bswings?\b/, { kettlebell: 'KETTLEBELL_SWING', dumbbell: 'HIP_SWING_GENERIC' }],

  // Squats and single-leg work.
  [/\b(assisted|box|counterbalanced|supported) pistol/, 'ASSISTED_PISTOL_SQUATS'],
  [/\bpistols?\b/, { smith: 'SQUAT_GENERIC', _: 'PISTOL_SQUAT' }],
  [/\bshrimp squats?\b/, 'SQUAT_GENERIC'],
  [/\bsissy squats?\b/, 'SISSY_SQUAT'],
  [/\bcossack/, 'COSSACK_SQUAT'],
  [/\bzercher/, 'ZERCHER_SQUAT'],
  [/\boverhead (\w+ )?squats?\b/, 'OVERHEAD_SQUAT'],
  [/\bspanish squats?\b/, 'SPANISH_SQUAT'],
  [/\bbelt squats?\b/, 'BELT_SQUAT'],
  [/\bpendulum squats?\b/, 'PENDULUM_SQUAT'],
  [/\bheel elevated squats?\b/, 'HEEL_ELEVATED_SQUAT'],
  [/\bduck walks?\b/, 'DUCK_WALK'],
  [/\bwall sits?\b/, 'WALL_SIT'],
  [/\bhack squats?\b/, { machine: 'MACHINE_HACK_SQUAT', _: 'SQUAT_GENERIC' }],
  [/\bfront (\w+ )?squats?\b|\bfront racked squats?\b/, {
    barbell: 'BARBELL_FRONT_SQUAT', kettlebell: 'KB_FRONT_RACKED_SQUAT', _: 'SQUAT_GENERIC',
  }],
  [/\bbox squats?\b|\bsquats? to a (bench|box)\b/, { barbell: 'BARBELL_BOX_SQUAT', _: 'SQUAT_GENERIC' }],
  [/\bgoblet squats?\b/, { dumbbell: 'DUMBBELL_GOBLET_SQUATS', _: 'GOBLET_SQUAT' }],
  [/\bsumo squats?\b|\bplie\b/, 'SUMO_SQUAT'],
  [/\bcalf (press|extension)\b/, 'MACHINE_CALF_PRESS'],
  [/\b(single|one) leg(ged)? (leg )?press\b/, 'MACHINE_SINGLE_LEG_PRESS'],
  [/\bleg press\b/, { machine: 'MACHINE_LEG_PRESS', _: 'LEG_PRESS' }],
  [/\bbulgarian split squats?\b/, {
    dumbbell: 'DUMBBELL_BULGARIAN_SPLIT_SQUATS', barbell: 'BARBELL_BULGARIAN_SPLIT_SQUAT', _: 'REAR_LEG_RAISED_LUNGE',
  }],
  [/\bsplit squats?\b/, {
    dumbbell: 'DUMBBELL_SPLIT_SQUAT', barbell: 'BARBELL_SPLIT_SQUAT', smith: 'SMITH_MACHINE_LUNGE', _: 'STATIC_LUNGE',
  }],
  [/\bjump squats?\b|\bsquat jumps?\b/, { bw: 'BODY_WEIGHT_JUMP_SQUAT', _: 'PLYO_GENERIC' }],
  [/\bsquat to calf raise\b/, 'SQUAT_TO_CALF_RAISE'],
  [/\bsquats?\b/, {
    barbell: 'BARBELL_BACK_SQUAT', dumbbell: 'DUMBBELL_SQUAT', kettlebell: 'KETTLEBELL_SQUAT',
    smith: 'SMITH_MACHINE_SQUAT',
    bw: 'AIR_SQUAT', _: 'SQUAT_GENERIC',
  }],
  [/\b(single|one) leg\b.*\b(leg|quad) extensions?\b/, 'MACHINE_SINGLE_LEG_QUAD_EXTENSION'],
  [/\b(leg|quad) extensions?\b/, { band: 'BANDED_QUAD_EXTENSION', _: 'MACHINE_LEG_EXTENSION' }],
  [/\bstep up\b.*\bknee\b/, 'STEP_UP_AND_KNEE_DRIVE'],
  [/\bstep up\b/, { barbell: 'BARBELL_STEP_UP', _: 'STEP_UP' }],

  // Lunges.
  [/\bjump(ing)? lunges?\b|\bsplit jumps?\b|\bscissors? jumps?\b/, 'ALTERNATING_JUMP_LUNGE'],
  [/\bcurtsy lunges?\b|\bcrossover (reverse )?lunges?\b/, 'CURTSY_LUNGE'],
  [/\b(side|lateral) lunges?\b/, { band: 'BANDED_SIDE_LUNGE', _: 'LATERAL_LUNGE' }],
  [/\bskater lunges?\b/, 'SKATER_LUNGE'],
  [/\boverhead lunges?\b/, { barbell: 'BARBELL_OVERHEAD_LUNGE', _: 'OVERHEAD_LUNGE' }],
  [/\bwalking lunges?\b/, { dumbbell: 'DUMBBELL_WALKING_LUNGES', _: 'WALKING_LUNGE' }],
  [/\b(reverse|rear|back) lunges?\b/, {
    barbell: 'BARBELL_REVERSE_LUNGE', dumbbell: 'DUMBBELL_REVERSE_LUNGE', _: 'REVERSE_LUNGE',
  }],
  [/\blunges?\b/, {
    barbell: 'BARBELL_LUNGE', kettlebell: 'KETTLEBELL_LUNGE', smith: 'SMITH_MACHINE_LUNGE', _: 'LUNGE_GENERIC',
  }],

  // Hamstrings and calves.
  [/\bnordic\b/, 'NORDIC_CURL'],
  [/\bglute ham raise\b|\bghr\b/, 'GLUTE_HAM_RAISE'],
  [/\bsingle leg\b.*\bseated leg curl\b|\bseated single leg curl\b/, 'MACHINE_SINGLE_LEG_CURL_SEATED'],
  [/\bseated leg curls?\b/, { machine: 'MACHINE_LEG_CURL_SEATED', _: 'LEG_CURL_GENERIC' }],
  [/\bstanding leg curls?\b/, 'STANDING_LEG_CURL'],
  [/\bslid(ing|er) leg curls?\b/, 'SLIDING_LEG_CURL'],
  [/\b(hamstring|leg) curls?\b/, { band: 'BANDED_HAMSTRING_CURL', _: 'LEG_CURL_GENERIC' }],
  [/\bbanded toe raises?\b/, 'BANDED_TOE_RAISE'],
  [/\b(tibialis|toe) raises?\b/, 'TIBIALIS_RAISE'],
  [/\bseated\b.*\bcalf raises?\b/, { dumbbell: 'SEATED_DUMBBELL_CALF_RAISE', _: 'SEATED_CALF_RAISE' }],
  [/\b(single|one) leg\b.*\bcalf raises?\b/, {
    barbell: 'SINGLE_LEG_BARBELL_CALF_RAISE', dumbbell: 'SINGLE_LEG_DUMBBELL_STANDING_CALF_RAISE',
    _: 'SINGLE_LEG_STANDING_CALF_RAISE',
  }],
  [/\bbent knee calf raises?\b/, { dumbbell: 'BENT_KNEE_DUMBBELL_CALF_RAISE', _: 'BENT_KNEE_CALF_RAISE' }],
  [/\bwalking calf raises?\b/, { dumbbell: 'DUMBBELL_WALKING_CALF_RAISES', _: 'WALKING_CALF_RAISES' }],
  [/\bstanding\b.*\bcalf raises?\b/, 'STANDING_CALF_RAISE'],
  [/\bcalf raises?\b/, 'CALF_RAISE_GENERIC'],

  // Triceps. Before the bench presses: "Lying Close-Grip Triceps Press".
  [/\bskull crusher\b|\b(lying|decline)\b.*\btriceps (extension|press)\b|\btriceps press to chin\b/, {
    dumbbell: 'DUMBBELL_SKULLCRUSHER', _: 'SKULL_CRUSHER',
  }],
  [/\bjm press\b/, 'JM_PRESS'],
  [/\btate press\b/, 'DUMBBELL_WIDEELBOW_TRICEPS_PRESS'],
  [/\b(one|single) arm\b.*\bpushdown\b/, 'CABLE_SINGLE_ARM_TRICEPS_PUSHDOWN'],
  [/\bpushdown\b/, { cable: 'CABLE_TRICEPS_PUSHDOWN', _: 'TRICEPS_PRESSDOWN' }],
  [/\bbent over\b.*\btriceps extension\b/, { dumbbell: 'DUMBBELL_KICKBACK' }],
  [/\b(one|single) arm\b.*\btriceps extension\b/, { dumbbell: 'DUMBBELL_SINGLE_ARM_TRICEP_EXTENSION' }],
  [/\boverhead\b.*\btriceps extension\b|\btriceps overhead extension\b|\bfrench press\b/, {
    cable: 'CABLE_OVERHEAD_TRICEPS_EXTENSION', dumbbell: 'OVERHEAD_DUMBBELL_TRICEPS_EXTENSION',
    _: 'TRICEPS_EXTENSION_GENERIC',
  }],
  [/\bseated triceps press\b/, 'SEATED_TRICEPS_PRESS'],
  [/\btriceps (extension|press)\b/, { machine: 'MACHINE_TRICEP_EXTENSION', _: 'TRICEPS_EXTENSION_GENERIC' }],

  // Chest presses.
  [/\bpaused? bench press\b/, 'PAUSED_BENCH_PRESS'],
  [/\b(board|pin) press(es)?\b/, 'BENCH_PRESS_GENERIC'],
  [/\bfeet up bench press\b/, 'BARBELL_FEET_UP_BENCH_PRESS'],
  [/\bdecline\b.*\bpress\b/, {
    dumbbell: 'DECLINE_DUMBBELL_BENCH_PRESS', machine: 'MACHINE_DECLINE_BENCH_PRESS', _: 'BENCH_PRESS_GENERIC',
  }],
  [/\b(neutral|hammer) grip\b.*\bincline\b.*\bpress\b|\bincline\b.*\b(neutral grip|palms (facing )?in)\b/, {
    dumbbell: 'NEUTRAL_GRIP_DUMBBELL_INCLINE_BENCH_PRESS',
  }],
  [/\bincline\b.*\bpress\b/, {
    barbell: 'INCLINE_BARBELL_BENCH_PRESS', dumbbell: 'INCLINE_DUMBBELL_BENCH_PRESS',
    smith: 'SMITH_MACHINE_INCLINE_BENCH_PRESS', machine: 'MACHINE_INCLINE_CHEST_PRESS', _: 'BENCH_PRESS_GENERIC',
  }],
  [/\b(one|single) arm\b.*\bfloor press\b/, { dumbbell: 'SINGLE_ARM_DUMBBELL_FLOOR_PRESS', _: 'FLOOR_BENCH_PRESS' }],
  [/\bfloor press\b/, { barbell: 'BARBELL_FLOOR_PRESS', dumbbell: 'DUMBBELL_FLOOR_PRESS', _: 'FLOOR_BENCH_PRESS' }],
  [/\bsvend press\b|\bplate squeeze\b/, 'SVEND_PRESS_PLATE_SQUEEZE'],
  [/\bsqueeze press\b/, 'DUMBBELL_SQUEEZE_PRESS'],
  [/\bplate press\b/, 'PLATE_PRESS'],
  [/\b(one|single) arm\b.*\b(bench|chest) press\b/, {
    dumbbell: 'SINGLE_ARM_DUMBBELL_BENCH_PRESS', cable: 'SINGLE_ARM_CABLE_CHEST_PRESS', _: 'BENCH_PRESS_GENERIC',
  }],
  [/\bclose grip\b.*\bpress\b/, {
    barbell: 'CLOSE_GRIP_BARBELL_BENCH_PRESS', dumbbell: 'CLOSE_GRIP_DUMBBELL_CHEST_PRESS', _: 'BENCH_PRESS_GENERIC',
  }],
  [/\bwide grip\b.*\bbench press\b/, { barbell: 'WIDE_GRIP_BARBELL_BENCH_PRESS', _: 'BENCH_PRESS_GENERIC' }],
  [/\b(neutral|hammer) grip\b.*\bbench press\b|\bbench press\b.*\bneutral grip\b/, {
    dumbbell: 'NEUTRAL_GRIP_DUMBBELL_BENCH_PRESS', _: 'BENCH_PRESS_GENERIC',
  }],
  [/\bchest press\b/, { machine: 'MACHINE_CHEST_PRESS', _: 'CHEST_PRESS' }],
  [/\bbench press\b/, {
    barbell: 'BARBELL_BENCH_PRESS', dumbbell: 'DUMBBELL_BENCH_PRESS', machine: 'MACHINE_CHEST_PRESS',
    _: 'BENCH_PRESS_GENERIC',
  }],

  // Flyes, rear delts and raises. After the lunges: "Crossover Reverse Lunge".
  [/\bincline reverse fly\b/, 'INCLINE_REVERSE_FLY'],
  [/\b(rear delt|reverse|back)\b.*\bfly\b|\brear (delt|lateral) raises?\b/, {
    cable: 'CABLE_REAR_DELT_FLY', machine: 'MACHINE_REAR_DELT_REVERSE_FLY', dumbbell: 'DUMBBELL_REAR_DELT_FLY',
    band: 'BAND_PULLAPARTS', _: 'LATERAL_RAISE_GENERIC',
  }],
  [/\b(pec deck|butterfly)\b(?! stretch)/, 'PEC_DECK_BUTTERFLY'],
  [/\blow\b.*\b(crossover|fly)\b/, { cable: 'LOW_CABLE_FLY_CROSSOVERS' }],
  [/\bincline\b.*\bfly\b/, { cable: 'INCLINE_CABLE_FLY', dumbbell: 'INCLINE_DUMBBELL_FLYE', _: 'FLYE_GENERIC' }],
  [/\bcross ?over\b/, { cable: 'CABLE_CROSSOVER', band: 'BAND_CHEST_FLY' }],
  [/\bfly\b/, {
    dumbbell: 'DUMBBELL_FLYE', machine: 'MACHINE_CHEST_FLY', band: 'BAND_CHEST_FLY', kettlebell: 'KETTLEBELL_FLYE',
    _: 'FLYE_GENERIC',
  }],

  // Push-ups and dips.
  [/\b(handstand|headstand) push up\b|\bhspu\b/, 'HANDSTAND_PUSH_UP'],
  [/\bpike push up\b/, 'PIKE_PUSH_UP'],
  [/\barcher push up\b/, 'ARCHER_PUSH_UP'],
  [/\b(one|single) arm push up\b/, 'ONE_ARM_PUSH_UP'],
  [/\bdiamond push up\b/, 'DIAMOND_PUSH_UP'],
  [/\b(decline|feet elevated) push up\b|\bpush up with feet elevated\b/, 'DECLINE_PUSH_UP'],
  [/\bincline push up\b/, 'INCLINE_PUSH_UP'],
  [/\bwall push up\b/, 'WALL_PUSH_UP'],
  [/\b(knee|kneeling|modified) push up\b/, 'MODIFIED_PUSH_UP'],
  [/\b(clap|plyo|plyometric) push up\b/, 'CLAP_PUSH_UPS'],
  [/\bplank to push up\b/, 'PLANK_TO_PUSH_UP'],
  [/\bpush up\b/, 'PUSH_UP_GENERIC'],
  [/\bbench dips?\b/, 'BENCH_DIP'],
  [/\bchair dips?\b/, 'CHAIR_DIPS'],
  [/\bfloor (triceps )?dips?\b/, 'FLOOR_TRICEPS_DIP'],
  [/\bring dips?\b|\brto dips?\b|\brings turned out dips?\b/, 'RING_DIP'],
  [/\bweighted\b.*\bdips?\b/, 'WEIGHTED_CHEST_DIP'],
  [/\bassisted\b.*\bdips?\b/, { machine: 'SEATED_DIP_MACHINE', _: 'ASSISTED_CHEST_DIP' }],
  [/\bdips?\b.*\bchest\b|\bchest dips?\b/, 'CHEST_DIP'],
  [/\bdips?\b.*\btriceps\b|\btriceps dips?\b/, 'TRICEP_DIP'],
  [/\bdips?\b/, { machine: 'SEATED_DIP_MACHINE', _: 'BODY_WEIGHT_DIP' }],

  // Vertical pulls.
  [/\bbar muscle up\b/, 'BAR_MUSCLE_UP'],
  [/\bmuscle up\b/, { rings: 'RING_MUSCLE_UP', _: 'MUSCLE_UP' }],
  [/\bstraight arm\b.*\bpulldown\b/, 'STRAIGHT_ARM_PULLDOWN'],
  [/\b(one|single) arm\b.*\bpulldown\b/, 'SINGLE_ARM_LAT_PULLDOWN'],
  [/\bclose grip\b.*\bpulldown\b/, 'CABLE_LAT_PULLDOWN_CLOSE_GRIP'],
  [/\b(underhand|reverse grip|supinated)\b.*\bpulldown\b/, 'UNDERHAND_LAT_PULLDOWN'],
  [/\b(v bar|neutral grip)\b.*\bpulldown\b/, 'NEUTRAL_GRIP_LAT_PULLDOWN'],
  [/\bpulldown\b/, 'LAT_PULLDOWN'],
  [/\bgironda\b|\bsternum (chin|pull)/, 'GIRONDA_STERNUM_PULL_UP'],
  [/\bweighted\b.*\bchin up\b/, 'WEIGHTED_CHIN_UP'],
  [/\bassisted\b.*\bchin up\b/, { machine: 'MACHINE_ASSISTED_PULL_UP', _: 'ASSISTED_CHIN_UP' }],
  // A standard chin-up is underhand at shoulder width or narrower; Strava has no plain chin-up.
  [/\bchin up\b/, 'CLOSE_GRIP_CHIN_UP'],
  [/\bscap(ular)? pull/, 'SCAPULAR_RETRACTION'],
  [/\bnegative\b.*\bpull up\b|\bpull up negative\b/, 'NEGATIVE_PULL_UP'],
  [/\barcher pull up\b/, 'ARCHER_PULL_UP'],
  [/\bchest to bar\b/, 'CHEST_TO_BAR_PULL_UP'],
  [/\bwide grip\b.*\bpull up\b/, 'WIDE_PULL_UP'],
  [/\b(neutral grip|v bar|hammer grip)\b.*\bpull up\b/, 'NEUTRAL_GRIP_PULL_UP'],
  [/\bassisted\b.*\bpull up\b/, { machine: 'MACHINE_ASSISTED_PULL_UP', _: 'PULL_UP_GENERIC' }],
  [/\bpull up\b/, { rings: 'RING_PULL_UP', _: 'PULL_UP_GENERIC' }],
  [/\brope climbs?\b/, 'ROPE_CLIMB'],

  // Rows.
  [/\bface pulls?\b/, 'FACE_PULL'],
  [/\bupright\b.*\brows?\b/, {
    barbell: 'BARBELL_UPRIGHT_ROW', cable: 'CABLE_UPRIGHT_ROW', kettlebell: 'KETTLEBELL_UPRIGHT_ROW',
    _: 'SHRUG_GENERIC',
  }],
  [/\brenegade rows?\b/, 'RENEGADE_ROW'],
  [/\bmeadows rows?\b/, 'MEADOWS_ROW'],
  [/\bseal rows?\b/, 'SEAL_ROW'],
  [/\bgorilla rows?\b/, 'GORILLA_ROW'],
  [/\bt bar rows?\b/, 'T_BAR_ROW'],
  [/\blandmine rows?\b|\b(one|single) arm long bar rows?\b/, 'LANDMINE_ROW'],
  [/\blong bar rows?\b/, 'T_BAR_ROW'],
  [/\binverted rows?\b|\bbodyweight (mid )?rows?\b|\baustralian pull up\b/, 'INVERTED_ROW'],
  [/\bring rows?\b/, 'RING_ROW'],
  [/\b(suspension|suspended|trx) rows?\b/, 'SUSPENSION_LOW_ROW'],
  [/\bchest supported\b.*\brows?\b|\bincline\b.*\brows?\b/, {
    machine: 'MACHINE_CHEST_SUPPORTED_ROW', _: 'CHEST_SUPPORTED_ROW',
  }],
  [/\b(reverse|underhand) grip\b.*\brows?\b/, { barbell: 'REVERSE_GRIP_BARBELL_ROW', _: 'ROW_GENERIC' }],
  [/\bseated\b.*\brows?\b|\bcable rows?\b/, { cable: 'SEATED_CABLE_ROW', machine: 'MACHINE_SEATED_ROW' }],
  [/\bhigh rows?\b/, { machine: 'MACHINE_ISOLATERAL_HIGH_ROW', _: 'ROW_GENERIC' }],
  [/\b(one|single) arm\b.*\brows?\b/, { dumbbell: 'DUMBBELL_ROW', kettlebell: 'KETTLEBELL_ROW', _: 'ROW_GENERIC' }],
  [/\bbent over\b.*\brows?\b/, {
    barbell: 'BENT_OVER_BARBELL_ROW', dumbbell: 'BENT_OVER_DUMBBELL_ROW', smith: 'SMITH_MACHINE_ROW',
    _: 'BENT_OVER_ROW',
  }],
  [/\brows?\b/, {
    barbell: 'BENT_OVER_BARBELL_ROW', dumbbell: 'DUMBBELL_ROW', kettlebell: 'KETTLEBELL_ROW',
    smith: 'SMITH_MACHINE_ROW',
    _: 'ROW_GENERIC',
  }],
  [/\bpullover\b/, { dumbbell: 'DUMBBELL_PULLOVER', machine: 'MACHINE_PULLOVER', _: 'ROW_GENERIC' }],

  // Overhead presses.
  [/\barnold\b/, 'ARNOLD_PRESS'],
  [/\bz press\b/, 'Z_PRESS'],
  [/\bpush press\b/, { barbell: 'BARBELL_PUSH_PRESS', dumbbell: 'DUMBBELL_PUSH_PRESS', _: 'PUSH_PRESS' }],
  [/\blandmine\b.*\bsquat (and|to) press\b/, 'LANDMINE_SQUAT_AND_PRESS'],
  [/\bbehind (the )?(neck|head)\b.*\bpress\b|\bpress\b.*\bbehind (the )?(neck|head)\b/, {
    barbell: 'BARBELL_BEHIND_THE_HEAD_SHOULDER_PRESS', _: 'SHOULDER_PRESS_GENERIC',
  }],
  [/\b(one|single) arm\b.*\b(shoulder|overhead|military) press\b/, {
    dumbbell: 'STANDING_SINGLE_ARM_SHOULDER_PRESS', kettlebell: 'STANDING_SINGLE_ARM_SHOULDER_PRESS',
    machine: 'MACHINE_SINGLE_ARM_SEATED_SHOULDER_PRESS', _: 'SHOULDER_PRESS_GENERIC',
  }],
  [/\b(one|single) arm\b.*\bpress\b/, {
    dumbbell: 'STANDING_SINGLE_ARM_SHOULDER_PRESS', kettlebell: 'STANDING_SINGLE_ARM_SHOULDER_PRESS',
  }],
  [/\bseated\b.*\b(shoulder|overhead|military|dumbbell|barbell) press\b/, {
    dumbbell: 'SEATED_DUMBBELL_SHOULDER_PRESS', barbell: 'SEATED_BARBELL_PRESS',
    machine: 'MACHINE_SEATED_SHOULDER_PRESS',
    _: 'SHOULDER_PRESS_GENERIC',
  }],
  [/\b(shoulder|overhead|military)\b.*\bpress\b|\bohp\b/, {
    barbell: 'OVERHEAD_BARBELL_PRESS', dumbbell: 'OVERHEAD_DUMBBELL_PRESS', smith: 'SMITH_MACHINE_OVERHEAD_PRESS',
    machine: 'MACHINE_SEATED_SHOULDER_PRESS', _: 'SHOULDER_PRESS_GENERIC',
  }],
  [/\bstanding\b.*\b(dumbbell|barbell) press\b/, {
    dumbbell: 'STANDING_DOUBLE_ARM_SHOULDER_PRESS', barbell: 'STANDING_BARBELL_PRESS',
  }],
  [/\bseated\b.*\b(lateral|side) (lateral )?raises?\b/, { dumbbell: 'SEATED_DUMBBELL_LATERAL_RAISE' }],
  [/\b(lateral|side) raises?\b|\bside laterals?\b/, { cable: 'CABLE_LATERAL_RAISE', _: 'LATERAL_RAISE_GENERIC' }],
  [/\bplate front raises?\b|\bfront plate raises?\b/, 'PLATE_FRONT_RAISE'],
  [/\boverhead plate raises?\b/, 'OVERHEAD_PLATE_RAISE'],
  [/\bfront (?!lever|leg)(\w+ ){0,2}raises?\b/, 'FRONT_RAISE'],
  [/\bpull apart\b/, { cable: 'CABLE_PULL_APART', _: 'BAND_PULLAPARTS' }],
  [/\bhalos?\b/, { kettlebell: 'KETTLEBELL_HALO', _: 'SHOULDER_STABILITY_GENERIC' }],
  [/\baround the worlds?\b/, { kettlebell: 'KETTLEBELL_AROUND_THE_WORLD' }],
  [/\bwall slides?\b/, 'WALL_SLIDE'],
  [/\bwall walks?\b/, 'WALL_WALK'],
  [/\b(external|internal) rotations?\b/, 'SHOULDER_STABILITY_GENERIC'],
  [/\bhandstand\b/, 'HANDSTAND_HOLD'],
  [/\bserratus shrugs?\b/, 'SERRATUS_SHRUG'],
  [/\bshrugs?\b/, { barbell: 'BARBELL_SHRUG', dumbbell: 'DUMBBELL_SHRUG', _: 'SHRUG_GENERIC' }],

  // Curls. After the leg curls and Nordics.
  [/\bbehind the back\b.*\bwrist curls?\b/, 'BARBELL_BEHIND_THE_BACK_BICEP_WRIST_CURL'],
  [/\b(palms? down|reverse|pronated)\b.*\bwrist curls?\b|\bwrist extensions?\b/, {
    barbell: 'BARBELL_REVERSE_WRIST_CURL', dumbbell: 'DUMBBELL_REVERSE_WRIST_CURL', _: 'CURL_GENERIC',
  }],
  [/\b(wrist|finger) curls?\b/, { barbell: 'BARBELL_WRIST_CURL', dumbbell: 'DUMBBELL_WRIST_CURL', _: 'CURL_GENERIC' }],
  [/\bwrist roller\b/, 'WRIST_ROLLER'],
  [/\bcross body\b.*\bhammer curls?\b/, 'CROSS_BODY_HAMMER_CURL'],
  [/\bhammer curls?\b/, { cable: 'CABLE_HAMMER_CURL', dumbbell: 'DUMBBELL_HAMMER_CURL', _: 'CURL_GENERIC' }],
  [/\bzottman\b/, 'DUMBBELL_ZOTTMAN_CURL'],
  [/\bconcentration\b.*\bcurls?\b/, 'CONCENTRATION_CURL'],
  [/\bspider curls?\b/, 'SPIDER_CURL'],
  [/\bdrag curls?\b/, 'DRAG_CURL'],
  [/\bbayesian\b/, 'BAYESIAN_CURL'],
  [/\b21s\b|\btwenty ones?\b/, 'TWENTY_ONES_BICEP_CURL'],
  [/\bpinwheel\b/, 'DUMBBELL_PINWHEEL_CURL'],
  [/\bpreacher\b/, { machine: 'PREACHER_CURL_MACHINE', barbell: 'EZ_BAR_PREACHER_CURL', _: 'CURL_GENERIC' }],
  [/\bplate curls?\b/, 'PLATE_CURL'],
  [/\breverse (grip )?(\w+ )?curls?\b/, {
    barbell: 'BARBELL_REVERSE_CURL', cable: 'REVERSE_CABLE_CURLS', _: 'CURL_GENERIC',
  }],
  [/\bincline\b.*\bcurls?\b/, { dumbbell: 'INCLINE_DUMBBELL_BICEPS_CURL', _: 'CURL_GENERIC' }],
  [/\b(overhead|high) cable curls?\b|\bcable overhead curls?\b/, 'CABLE_OVERHEAD_CURL'],
  [/\b(seated|lying)\b.*\bcurls?\b/, { cable: 'CABLE_BICEPS_CURL', _: 'CURL_GENERIC' }],
  [/\bez bar\b.*\bcurls?\b/, 'STANDING_EZ_BAR_BICEPS_CURL'],
  [/\bcurls?\b/, {
    barbell: 'BARBELL_BICEPS_CURL', dumbbell: 'STANDING_DUMBBELL_BICEPS_CURL', cable: 'CABLE_BICEPS_CURL',
    machine: 'MACHINE_BICEP_CURL', kettlebell: 'KETTLEBELL_BICEPS_CURL', _: 'CURL_GENERIC',
  }],

  // Core and calisthenics holds.
  [/\bdragon flags?\b/, 'DRAGON_FLAG'],
  [/\bfront lever (raise|negative)s?\b/, 'FRONT_LEVER_RAISE'],
  [/\bfront lever rows?\b/, 'ROW_GENERIC'],
  [/\b(tuck|one leg|single leg)\b.*\bfront lever\b/, 'MODIFIED_FRONT_LEVER'],
  [/\bfront lever\b/, 'FRONT_LEVER_HOLD'],
  // Back levers and flags are full-body tension holds with no Strava match.
  [/\bback lever\b|\b(human|vertical) flag\b|\bskin the cat\b/, 'CORE_GENERIC'],
  [/\bab (wheel|roller)\b|\broll ?outs?\b/, { barbell: 'BARBELL_ROLLOUT', _: 'AB_WHEEL_ROLLOUT' }],
  [/\bhanging (straight )?(leg|toe) raises?\b/, 'HANGING_LEG_RAISE'],
  [/\bhanging knee (raises?|tucks?)\b/, 'HANGING_KNEE_RAISE'],
  [/\btoes? to bar\b|\bhanging pike\b/, 'TOES_TO_BAR'],
  [/\braises?\b.*\bparallel bars?\b|\bcaptains chair\b/, 'LEG_RAISE_PARALLEL_BARS'],
  [/\blying\b.*\bleg raises?\b/, 'LYING_STRAIGHT_LEG_RAISE'],
  [/\bleg lifts?\b/, 'LEG_LIFTS'],
  // L-sits, V-sits and manna: the parallel-bar leg raise holds the same support and hip flexion, so Strava draws the
  // same muscles. After the dips and pull-ups so "L-Sit Dip" and "L-Sit Pull-Up" keep their own types.
  [/\b(l|v) sit\b|\bmanna\b/, 'LEG_RAISE_PARALLEL_BARS'],
  // Planche work is a straight-arm plank (French "planche"); frog stands are its first step.
  [/\bplanche\b|\bfrog stand\b|\bcrow (pose|stand)\b/, 'PLANK_GENERIC'],
  [/\bsupport hold\b|\btop hold\b/, 'SHOULDER_STABILITY_GENERIC'],
  [/\bgerman hang\b/, 'STRETCH'],
  [/\bhangs?$/, 'DEAD_HANG'],
  [/\bhollow (body|rock|hold)/, 'HOLLOW_ROCK'],
  [/\bdead ?bugs?\b/, { band: 'BANDED_DEADBUG', _: 'DEADBUG' }],
  [/\bbird ?dogs?\b/, 'BIRD_DOG'],
  [/\bpallof\b/, 'PALLOF_PRESS'],
  [/\bfigure (8|eight)s?\b/, 'FIGURE_OF_8S'],
  [/\bwood ?chops?\b/, { cable: 'CABLE_WOODCHOP', _: 'CHOP_GENERIC' }],
  [/\bcable lift\b/, 'DOWN_TO_UP_CABLE_TWIST'],
  [/\bchops?\b/, 'CHOP_GENERIC'],
  [/\brussian twists?\b/, { dumbbell: 'DUMBBELL_RUSSIAN_TWIST', _: 'RUSSIAN_TWIST' }],
  [/\bab crunch machine\b|\bcrunch machine\b/, 'AB_CRUNCH_MACHINE'],
  [/\breverse crunch(es)?\b/, 'REVERSE_CRUNCH'],
  [/\boblique crunch(es)?\b|\bcross body crunch(es)?\b/, 'OBLIQUE_CRUNCH'],
  [/\bbicycle crunch(es)?\b|\bair bike\b/, 'BICYCLE_CRUNCH'],
  [/\bdecline\b.*\bcrunch(es)?\b/, 'DECLINE_CRUNCH'],
  [/\b(cable|rope)\b.*\bcrunch(es)?\b/, 'CABLE_CRUNCH'],
  [/\bcrunch(es)?\b/, { machine: 'AB_CRUNCH_MACHINE', _: 'CRUNCH' }],
  [/\bside bends?\b/, { dumbbell: 'DUMBBELL_SIDE_BEND', cable: 'CABLE_SIDE_BEND', _: 'SIDE_BEND' }],
  [/\bwindmills?\b/, { kettlebell: 'KETTLEBELL_WINDMILL' }],
  [/\bv up\b|\bjack ?knife sit up\b/, 'V_UP'],
  [/\bghd sit up\b/, 'GHD_SIT_UP'],
  [/\bsit up\b/, 'SIT_UP_GENERIC'],
  [/\b(swiss|stability|exercise) ball\b.*\b(jack ?knife|pull in)\b/, 'SWISS_BALL_JACKKNIFE'],
  [/\b(flutter|scissors?) kicks?\b/, 'FLUTTER_KICKS'],
  [/\belbow to knee\b/, 'ELBOW_TO_KNEE'],
  [/\bheel (touch|tap)(er)?s?\b/, 'HEEL_TAPS'],
  [/\bcross body mountain climbers?\b/, 'CROSS_BODY_MOUNTAIN_CLIMBER'],
  [/\bmountain climbers?\b/, 'MOUNTAIN_CLIMBER'],
  [/\bthe hundred\b|\bhundreds\b/, 'THE_HUNDRED'],
  [/\breverse plank\b/, 'REVERSE_PLANK'],
  [/\bside plank\b|\bside bridge\b/, 'SIDE_PLANK'],
  [/\bplank\b/, 'PLANK_GENERIC'],
  [/\bsuperman\b/, 'SUPERMAN_FROM_FLOOR'],
  [/\breverse hyper/, 'REVERSE_HYPER'],
  [/\bhyperextensions?\b|\bback extensions?\b/, { machine: 'MACHINE_BACK_EXTENSION', _: 'BACK_EXTENSION' }],

  // Carries, conditioning and jumps.
  [/\bfarmers? (walk|carry)\b/, 'FARMERS_WALK'],
  [/\bsuitcase carry\b/, 'SUITCASE_CARRY'],
  [/\boverhead (carry|walk)\b/, 'OVERHEAD_CARRY'],
  [/\bcarry\b|\byoke walk\b/, 'CARRY_GENERIC'],
  [/\bburpee broad jumps?\b/, 'BURPEE_BROAD_JUMP'],
  [/\bburpees?\b/, 'BURPEE'],
  [/\bsquat thrusts?\b/, 'SQUAT_THRUSTS'],
  [/\bt[iy]re flips?\b/, 'TIRE_FLIP'],
  [/\bjump(ing)? rope\b|\brope jump(ing|s)?\b|\bskipping rope\b/, 'JUMP_ROPE'],
  [/\bdouble unders?\b/, 'DOUBLE_UNDERS'],
  [/\bjumping jacks?\b/, 'JUMPING_JACKS'],
  [/\bstar jumps?\b/, 'FULL_STAR_JUMPS'],
  [/\bbattl(e|ing) ropes?\b/, 'BATTLE_ROPES'],
  [/\bsled push\b|\bprowler\b/, 'SLED_PUSH'],
  [/\bsled (pull|drag|row)s?\b/, 'SLED_PULL'],
  [/\bhigh knees?\b/, 'HIGH_KNEES'],
  [/\bwall balls?\b/, 'WALL_BALL'],
  [/\bbear crawls?\b/, 'BEAR_CRAWL'],
  [/\blateral box jumps?\b/, 'LATERAL_BOX_JUMP'],
  [/\bbox jump overs?\b/, 'BOX_JUMP_OVER'],
  [/\b(single|one) leg box jumps?\b/, 'SL_BOX_JUMP'],
  [/\bseated box jumps?\b/, 'SEATED_START_BOX_JUMP'],
  [/\bbox jumps?\b/, 'BOX_JUMP'],
  [/\bdepth jumps?\b/, 'DEPTH_JUMP'],
  [/\b(broad|standing long) jumps?\b/, 'BROAD_JUMP'],
  [/\bhurdle hops?\b/, 'HURDLE_HOPS'],
  [/\bpogo\b/, 'POGO_JUMPS'],
  [/\b(medicine|med) ball slams?\b|\bball slams?\b|\boverhead slams?\b/, 'MEDICINE_BALL_SLAM'],
  [/\boverhead throws?\b/, 'MEDICINE_BALL_OVERHEAD_THROWS'],
  [/\bthrows?\b|\bchest pass\b/, 'PLYO_GENERIC'],
  [/\b(jump|hop|bound|leap)s?\b/, 'PLYO_GENERIC'],
];

/** Machines and outdoor cardio. Only for cardio exercises, so "Bench Sprint" stays a drill. */
const CARDIO_RULES: readonly Rule[] = [
  [/\bsled push\b|\bprowler\b/, 'SLED_PUSH'],
  [/\bski ?erg\b/, 'SKI_ERG'],
  [/\browing\b|\brower\b|\berg\b/, 'ROWING_MACHINE'],
  [/\b(assault|air|echo|fan) bike\b/, 'ASSAULT_BIKE'],
  [/\bstair ?master\b|\bstep ?mill\b|\bstair climb/, 'STAIRMASTER'],
  [/\bagility ladder\b/, 'AGILITY_LADDER'],
  [/\b(run|running|jog|jogging|sprints?)\b/, 'RUNNING'],
];

function firstMatch(rules: readonly Rule[], n: string, gear: Gear | undefined): StravaExerciseType | undefined {
  for (const [re, pick] of rules) {
    if (!re.test(n)) continue;
    const type = resolve(pick, gear);
    if (type) return type;
  }
  return undefined;
}

const HELD = new Set(['hold', 'hold_per_side']);
const isCardio = (ex: StravaExerciseInput) => ex.category === 'cardio' || ex.trackingType === 'distance_duration';

/** The name rules alone: a type when the name clearly says one, else undefined. */
export function stravaTypeFromName(ex: StravaExerciseInput): StravaExerciseType | undefined {
  const n = normaliseExerciseName(ex.name);
  const gear = gearOf(n, ex.equipment);
  if (isStretchExercise(ex)) {
    return ex.equipment.includes('foam_roller') ? 'WARM_UP_GENERIC' : firstMatch(WARM_UP_RULES, n, gear);
  }
  if (isCardio(ex)) {
    const cardio = firstMatch(CARDIO_RULES, n, gear);
    if (cardio) return cardio;
  }
  return firstMatch(WARM_UP_RULES, n, gear) ?? firstMatch(STRENGTH_RULES, n, gear);
}

const REAR_DELT_BY_GEAR: Partial<Record<Gear, StravaExerciseType>> = {
  cable: 'FACE_PULL', machine: 'MACHINE_REAR_DELT_REVERSE_FLY', band: 'BAND_PULLAPARTS',
  dumbbell: 'DUMBBELL_REAR_DELT_FLY',
};

/** Generic type per primary muscle. Gear splits the few muscles whose generic lift depends on it. */
function muscleType(muscle: string, gear: Gear | undefined): StravaExerciseType | undefined {
  const bodyweight = gear === 'bw' || gear === 'rings';
  switch (muscle) {
    case 'chest': return bodyweight ? 'PUSH_UP_GENERIC' : 'BENCH_PRESS_GENERIC';
    case 'lats': return bodyweight ? 'PULL_UP_GENERIC' : 'ROW_GENERIC';
    case 'upper_back': return 'ROW_GENERIC';
    case 'traps': return 'SHRUG_GENERIC';
    case 'front_delts': return 'SHOULDER_PRESS_GENERIC';
    case 'side_delts': return 'LATERAL_RAISE_GENERIC';
    case 'rear_delts': return (gear && REAR_DELT_BY_GEAR[gear]) ?? 'LATERAL_RAISE_GENERIC';
    case 'serratus': return 'SHOULDER_STABILITY_GENERIC';
    case 'biceps': return 'CURL_GENERIC';
    case 'triceps': return 'TRICEPS_EXTENSION_GENERIC';
    case 'forearms': return 'CARRY_GENERIC';
    case 'abs': case 'obliques': return 'CORE_GENERIC';
    case 'hip_flexors': return 'LEG_RAISE_GENERIC';
    case 'lower_back': return 'HYPEREXTENSION_GENERIC';
    case 'glutes': return 'HIP_RAISE_GENERIC';
    case 'quads': return 'SQUAT_GENERIC';
    case 'hamstrings': return 'LEG_CURL_GENERIC';
    case 'adductors': case 'abductors': return 'HIP_STABILITY_GENERIC';
    case 'calves': return 'CALF_RAISE_GENERIC';
    default: return undefined;
  }
}

/** The last step: stretches by tracking (held → STRETCH), cardio, then the primary muscle, then total body. */
export function genericStravaType(ex: StravaExerciseInput): StravaExerciseType {
  if (isStretchExercise(ex)) return HELD.has(ex.trackingType) ? 'STRETCH' : 'WARM_UP_GENERIC';
  if (isCardio(ex)) return 'CARDIO_GENERIC';
  const gear = gearOf(normaliseExerciseName(ex.name), ex.equipment);
  const primary = ex.muscles.find((m) => m.role === 'primary') ?? ex.muscles[0];
  return (primary && muscleType(primary.muscle_id, gear)) ?? 'TOTAL_BODY_GENERIC';
}

/** Always one of Strava's supported values: the catalog's own match, else the name rules, else a generic type. */
export function stravaExerciseType(ex: StravaExerciseInput): string {
  const mapped = STRAVA_EXERCISE_TYPE_MAP[ex.id];
  if (mapped !== undefined && isStravaExerciseType(mapped)) return mapped;
  return stravaTypeFromName(ex) ?? genericStravaType(ex);
}
