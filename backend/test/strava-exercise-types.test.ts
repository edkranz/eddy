import { env } from 'cloudflare:test';
import { beforeAll, describe, expect, it } from 'vitest';
import { STRAVA_EXERCISE_TYPE_MAP } from '../src/strava/exercise-type-map';
import {
  genericStravaType, normaliseExerciseName, stravaExerciseType, type StravaExerciseInput,
} from '../src/strava/exercise-types';
import { isStravaExerciseType, STRAVA_EXERCISE_TYPES } from '../src/strava/strava-exercises';

interface CatalogRow {
  id: string;
  name: string;
  category: string;
  tracking_type: string;
  muscles: string;
  equipment: string;
}

/** The reference catalog as test/setup.ts seeded it (seed/reference.sql: free-exercise-db plus data/curated). */
let catalog: Map<string, StravaExerciseInput>;
beforeAll(async () => {
  const { results } = await env.DB.prepare(
    `SELECT id, name, category, tracking_type, muscles, equipment FROM exercises WHERE user_id IS NULL`,
  ).all<CatalogRow>();
  catalog = new Map(results.map((r) => [r.id, {
    id: r.id, name: r.name, category: r.category, trackingType: r.tracking_type,
    muscles: JSON.parse(r.muscles) as StravaExerciseInput['muscles'], equipment: JSON.parse(r.equipment) as string[],
  }]));
});

const catalogType = (id: string) => {
  const ex = catalog.get(id);
  if (!ex) throw new Error(`no catalog exercise ${id}`);
  return stravaExerciseType(ex);
};

/** A custom exercise: a uuid id the map never holds, so only the name rules and generic types apply. */
function custom(name: string, over: Partial<StravaExerciseInput> = {}): StravaExerciseInput {
  return {
    id: crypto.randomUUID(), name, category: 'strength', trackingType: 'weight_reps', muscles: [], equipment: [], ...over,
  };
}
const primary = (...ids: string[]) => ids.map((muscle_id) => ({ muscle_id, role: 'primary' }));

describe('supported exercise types', () => {
  it('lists each Strava value once', () => {
    expect(new Set(STRAVA_EXERCISE_TYPES).size).toBe(STRAVA_EXERCISE_TYPES.length);
    expect(STRAVA_EXERCISE_TYPES.length).toBe(656);
    expect(isStravaExerciseType('LATERAL_RAISE_GENERIC')).toBe(true);
    expect(isStravaExerciseType('BENCH_PRESS')).toBe(false);
  });
});

describe('catalog map', () => {
  it('holds only supported values', () => {
    const bad = Object.entries(STRAVA_EXERCISE_TYPE_MAP).filter(([, t]) => !isStravaExerciseType(t));
    expect(bad).toEqual([]);
  });

  it('holds only ids in the reference catalog, sorted', () => {
    const ids = Object.keys(STRAVA_EXERCISE_TYPE_MAP);
    expect(ids.filter((id) => !catalog.has(id))).toEqual([]);
    expect(ids).toEqual([...ids].sort());
    expect(ids.length).toBeGreaterThan(850);
  });

  it('gives every catalog exercise a supported type', () => {
    expect(catalog.size).toBeGreaterThan(1000);
    const bad = [...catalog.values()].filter((ex) => !isStravaExerciseType(stravaExerciseType(ex))).map((ex) => ex.id);
    expect(bad).toEqual([]);
  });

  it.each([
    ['barbell-bench-press-medium-grip', 'BARBELL_BENCH_PRESS'],
    ['dumbbell-bench-press', 'DUMBBELL_BENCH_PRESS'],
    ['barbell-incline-bench-press-medium-grip', 'INCLINE_BARBELL_BENCH_PRESS'],
    ['close-grip-barbell-bench-press', 'CLOSE_GRIP_BARBELL_BENCH_PRESS'],
    ['barbell-squat', 'BARBELL_BACK_SQUAT'],
    ['front-barbell-squat', 'BARBELL_FRONT_SQUAT'],
    ['front-squat-clean-grip', 'BARBELL_FRONT_SQUAT'],
    ['goblet-squat', 'GOBLET_SQUAT'],
    ['leg-press', 'MACHINE_LEG_PRESS'],
    ['barbell-deadlift', 'BARBELL_DEADLIFT'],
    ['romanian-deadlift', 'BARBELL_ROMANIAN_DEADLIFT'],
    ['sumo-deadlift', 'SUMO_DEADLIFT'],
    ['bent-over-barbell-row', 'BENT_OVER_BARBELL_ROW'],
    ['one-arm-dumbbell-row', 'DUMBBELL_ROW'],
    ['seated-cable-rows', 'SEATED_CABLE_ROW'],
    ['inverted-row', 'INVERTED_ROW'],
    ['face-pull', 'FACE_PULL'],
    ['pullups', 'PULL_UP_GENERIC'],
    ['chin-up', 'CLOSE_GRIP_CHIN_UP'],
    ['wide-grip-lat-pulldown', 'LAT_PULLDOWN'],
    ['dips-chest-version', 'CHEST_DIP'],
    ['dips-triceps-version', 'TRICEP_DIP'],
    ['ring-dips', 'RING_DIP'],
    ['pushups', 'PUSH_UP_GENERIC'],
    ['diamond-push-up', 'DIAMOND_PUSH_UP'],
    ['pike-push-up', 'PIKE_PUSH_UP'],
    ['handstand-push-ups', 'HANDSTAND_PUSH_UP'],
    ['barbell-shoulder-press', 'OVERHEAD_BARBELL_PRESS'],
    ['dumbbell-shoulder-press', 'OVERHEAD_DUMBBELL_PRESS'],
    ['side-lateral-raise', 'LATERAL_RAISE_GENERIC'],
    ['barbell-curl', 'BARBELL_BICEPS_CURL'],
    ['hammer-curls', 'DUMBBELL_HAMMER_CURL'],
    ['triceps-pushdown', 'CABLE_TRICEPS_PUSHDOWN'],
    ['ez-bar-skullcrusher', 'SKULL_CRUSHER'],
    ['barbell-walking-lunge', 'WALKING_LUNGE'],
    ['dumbbell-bulgarian-split-squat', 'DUMBBELL_BULGARIAN_SPLIT_SQUATS'],
    ['barbell-hip-thrust', 'BARBELL_HIP_THRUST'],
    ['standing-calf-raises', 'STANDING_CALF_RAISE'],
    ['seated-calf-raise', 'SEATED_CALF_RAISE'],
    ['calf-press-on-the-leg-press-machine', 'MACHINE_CALF_PRESS'],
    ['kettlebell-swing', 'KETTLEBELL_SWING'],
    ['power-clean', 'BARBELL_POWER_CLEAN'],
    ['plank', 'PLANK_GENERIC'],
    ['side-bridge', 'SIDE_PLANK'],
    ['hanging-leg-raise', 'HANGING_LEG_RAISE'],
    ['ab-roller', 'AB_WHEEL_ROLLOUT'],
    ['dragon-flag', 'DRAGON_FLAG'],
    ['nordic-curl', 'NORDIC_CURL'],
    ['pistol-squat', 'PISTOL_SQUAT'],
    ['strict-bar-muscle-up', 'BAR_MUSCLE_UP'],
    ['muscle-up', 'BAR_MUSCLE_UP'],
    ['strict-ring-muscle-up', 'RING_MUSCLE_UP'],
    ['full-front-lever', 'FRONT_LEVER_HOLD'],
    ['tuck-front-lever', 'MODIFIED_FRONT_LEVER'],
    ['front-lever-raise', 'FRONT_LEVER_RAISE'],
    ['freestanding-handstand', 'HANDSTAND_HOLD'],
    ['l-sit', 'LEG_RAISE_PARALLEL_BARS'],
    ['l-pull-up', 'PULL_UP_GENERIC'],
    ['l-sit-dip', 'BODY_WEIGHT_DIP'],
    ['reverse-machine-flyes', 'MACHINE_REAR_DELT_REVERSE_FLY'],
    ['farmers-walk', 'FARMERS_WALK'],
    ['dead-hang', 'DEAD_HANG'],
    ['pigeon-stretch', 'PIGEON_POSE'],
    ['worlds-greatest-stretch', 'WORLDS_GREATEST_STRETCH'],
    ['hamstring-stretch', 'STRETCH'],
    ['quadriceps-smr', 'WARM_UP_GENERIC'],
    ['running-treadmill', 'RUNNING'],
    ['rowing-stationary', 'ROWING_MACHINE'],
    ['prowler-sprint', 'SLED_PUSH'],
    ['bicycling', 'CARDIO_GENERIC'],
  ])('%s maps to %s', (id, type) => {
    expect(catalogType(id)).toBe(type);
  });
});

describe('custom exercises', () => {
  it.each([
    ['Incline Barbell Bench Press', ['barbell'], 'INCLINE_BARBELL_BENCH_PRESS'],
    ['DB Romanian Deadlift', [], 'DUMBBELL_ROMANIAN_DEADLIFTS'],
    ['Paused Bench Press', ['barbell'], 'PAUSED_BENCH_PRESS'],
    ['Weighted Chin-Ups', ['pull_up_bar'], 'WEIGHTED_CHIN_UP'],
    ['Wide Grip Pull-ups', ['pull_up_bar'], 'WIDE_PULL_UP'],
    ['Ring Muscle-Up', ['rings'], 'RING_MUSCLE_UP'],
    ['Muscle-up', ['rings'], 'RING_MUSCLE_UP'],
    ['Bulgarian Split Squat', ['dumbbell', 'bench'], 'DUMBBELL_BULGARIAN_SPLIT_SQUATS'],
    ['Bulgarian Split Squat', ['bench'], 'REAR_LEG_RAISED_LUNGE'],
    ['Cable Lateral Raises', ['cable'], 'CABLE_LATERAL_RAISE'],
    ['Hip Thrust', ['barbell', 'bench'], 'BARBELL_HIP_THRUST'],
    ['Press-ups', [], 'PUSH_UP_GENERIC'],
    ['Kettlebell Goblet Squat', ['kettlebell'], 'GOBLET_SQUAT'],
    ['Back Squat', ['barbell'], 'BARBELL_BACK_SQUAT'],
    ['Tuck Planche', [], 'PLANK_GENERIC'],
    ['Straddle L-Sit', ['parallettes'], 'LEG_RAISE_PARALLEL_BARS'],
    ['Rear Delt Fly', ['cable'], 'CABLE_REAR_DELT_FLY'],
    ['Overhead Tricep Extension', ['cable'], 'CABLE_OVERHEAD_TRICEPS_EXTENSION'],
    ['Copenhagen Plank', [], 'PLANK_GENERIC'],
  ])('%s %j maps to %s', (name, equipment, type) => {
    expect(stravaExerciseType(custom(name, { equipment }))).toBe(type);
  });

  it('keeps a sprint drill in a strength exercise out of RUNNING', () => {
    expect(stravaExerciseType(custom('Bench Sprint', { muscles: primary('quads') }))).toBe('SQUAT_GENERIC');
    expect(stravaExerciseType(custom('Hill Sprints', { category: 'cardio', trackingType: 'distance_duration' })))
      .toBe('RUNNING');
  });

  it.each([['box'], ['suspension_trainer'], ['pull_up_bar']])(
    'treats %s as bodyweight kit, so a jump squat on it is still the bodyweight variant',
    (kit) => {
      expect(stravaExerciseType(custom('Jump Squat', { equipment: [kit], muscles: primary('quads') }))).toBe('BODY_WEIGHT_JUMP_SQUAT');
    },
  );

  it.each([
    ['chest', [], 'PUSH_UP_GENERIC'],
    ['chest', ['barbell'], 'BENCH_PRESS_GENERIC'],
    ['lats', ['pull_up_bar'], 'PULL_UP_GENERIC'],
    ['lats', ['cable'], 'ROW_GENERIC'],
    ['upper_back', ['dumbbell'], 'ROW_GENERIC'],
    ['rear_delts', ['cable'], 'FACE_PULL'],
    ['rear_delts', ['dumbbell'], 'DUMBBELL_REAR_DELT_FLY'],
    ['front_delts', ['dumbbell'], 'SHOULDER_PRESS_GENERIC'],
    ['side_delts', ['cable'], 'LATERAL_RAISE_GENERIC'],
    ['biceps', ['cable'], 'CURL_GENERIC'],
    ['triceps', [], 'TRICEPS_EXTENSION_GENERIC'],
    ['quads', ['machine'], 'SQUAT_GENERIC'],
    ['hamstrings', ['machine'], 'LEG_CURL_GENERIC'],
    ['glutes', [], 'HIP_RAISE_GENERIC'],
    ['calves', [], 'CALF_RAISE_GENERIC'],
    ['abs', [], 'CORE_GENERIC'],
    ['traps', ['barbell'], 'SHRUG_GENERIC'],
    ['lower_back', [], 'HYPEREXTENSION_GENERIC'],
    ['adductors', ['machine'], 'HIP_STABILITY_GENERIC'],
  ])('falls back on the primary muscle: %s %j maps to %s', (muscle, equipment, type) => {
    const muscles = [{ muscle_id: 'abs', role: 'secondary' }, ...primary(muscle)];
    const ex = custom('Thing My Coach Invented', { equipment, muscles });
    expect(stravaExerciseType(ex)).toBe(type);
  });

  it('maps stretches by name, else by whether they are held', () => {
    const stretch = (name: string, trackingType: string) => custom(name, { category: 'stretch', trackingType });
    expect(stravaExerciseType(stretch('Pigeon Pose', 'hold_per_side'))).toBe('PIGEON_POSE');
    expect(stravaExerciseType(stretch('Standing Quad Stretch', 'hold'))).toBe('STANDING_QUAD_STRETCH');
    expect(stravaExerciseType(stretch('Wall Calf Lean', 'hold'))).toBe('STRETCH');
    expect(stravaExerciseType(custom('Hip Openers', { category: 'mobility', trackingType: 'reps_per_side' })))
      .toBe('WARM_UP_GENERIC');
    // A stretch is never matched against the lift rules: "Squat" here is a deep squat hold.
    expect(stravaExerciseType(stretch('Deep Squat', 'hold'))).toBe('STRETCH');
  });

  it('uses CARDIO_GENERIC for cardio with no named machine', () => {
    expect(stravaExerciseType(custom('Swim', { category: 'cardio', trackingType: 'distance_duration' })))
      .toBe('CARDIO_GENERIC');
  });

  it('ends at TOTAL_BODY_GENERIC with nothing to go on', () => {
    expect(stravaExerciseType(custom('Mystery'))).toBe('TOTAL_BODY_GENERIC');
    expect(stravaExerciseType(custom('Mystery', { muscles: primary('elbows') }))).toBe('TOTAL_BODY_GENERIC');
    expect(genericStravaType(custom('Mystery'))).toBe('TOTAL_BODY_GENERIC');
  });

  it('prefers the curated map over the name rules', () => {
    const ex = catalog.get('muscle-up')!;
    expect(stravaExerciseType({ ...ex, id: crypto.randomUUID() })).toBe('MUSCLE_UP');
    expect(stravaExerciseType(ex)).toBe('BAR_MUSCLE_UP');
  });
});

describe('normaliseExerciseName', () => {
  it('folds punctuation and common spellings', () => {
    expect(normaliseExerciseName('Push-Ups')).toBe('push up');
    expect(normaliseExerciseName("Farmer's Walk")).toBe('farmers walk');
    expect(normaliseExerciseName('Incline DB Flyes')).toBe('incline dumbbell fly');
    expect(normaliseExerciseName('Lat Pull-Down')).toBe('lat pulldown');
    expect(normaliseExerciseName('EZ-Bar Skullcrushers')).toBe('ez bar skull crusher');
  });
});
