import { describe, expect, it } from 'vitest';
import {
  computeDuplicates, sourceRank, typeFamily, type DedupeActivity, type DedupeWorkout,
} from '../src/activities/dedupe';

const WATCH = { source_bundle_id: 'com.apple.health.5B6C2C35', source_name: 'Workout', device_name: 'Apple Watch', device_model: 'Watch', product_type: 'Watch7,3' };
const STRAVA = { source_bundle_id: 'com.strava.stravaride', source_name: 'Strava', device_name: 'iPhone', device_model: 'iPhone', product_type: 'iPhone16,1' };
const NRC = { source_bundle_id: 'com.nike.nikeplus-gps', source_name: 'Nike Run Club', device_name: 'iPhone', device_model: 'iPhone' };
const HEVY = { source_bundle_id: 'com.hevyapp.hevy', source_name: 'Hevy', device_name: 'iPhone', device_model: 'iPhone' };

const T = (hhmm: string) => `2026-10-01T${hhmm}:00.000Z`;

function act(id: string, type: string, start: string, end: string, meta: unknown = null, created = '2026-10-01T12:00:00.000Z'): DedupeActivity {
  return { id, type, started_at: T(start), ended_at: T(end), meta, created_at: created };
}
function wo(id: string, start: string, end: string | null): DedupeWorkout {
  return { id, started_at: T(start), ended_at: end === null ? null : T(end) };
}

describe('sourceRank', () => {
  it.each([
    ['Apple Watch (Workout app)', WATCH, 0],
    ['third-party app recording on an Apple Watch', { source_bundle_id: 'com.example.watchrun', product_type: 'Watch6,2' }, 0],
    ['device named Apple Watch only', { device_name: "Ed's Apple Watch" }, 0],
    ['Strava app', STRAVA, 1],
    ['Strava app recording on the Watch still ranks as Strava', { source_bundle_id: 'com.strava.stravaride.watchkitapp', device_model: 'Watch' }, 1],
    ['other Health source', NRC, 2],
    ['a Garmin watch is not an Apple Watch', { source_bundle_id: 'com.garmin.connect.mobile', device_name: 'Forerunner 965', device_model: 'Forerunner 965' }, 2],
    ['no meta (rows from before v1.1)', null, 2],
    ['meta stored as a JSON string', JSON.stringify(WATCH), 0],
    ['malformed meta', 'not json', 2],
  ])('%s -> rank %s', (_name, meta, rank) => {
    expect(sourceRank(meta)).toBe(rank);
  });
});

describe('typeFamily', () => {
  it.each([
    ['run', 'run'], ['walk', 'walk'], ['cycle', 'cycle'], ['swim', 'swim'],
    ['yoga', 'mobility'], ['flexibility', 'mobility'], ['other', 'other'], ['kayaking', 'other'],
  ])('%s -> %s', (type, family) => {
    expect(typeFamily(type)).toBe(family);
  });
});

interface Case {
  name: string;
  activities: DedupeActivity[];
  workouts?: DedupeWorkout[];
  expected: Record<string, string | null>;
}

const CASES: Case[] = [
  // Rule 1: Eddy sessions win.
  {
    name: 'Hevy WeightTraining copy inside an Eddy (Hevy-imported) workout is hidden by the workout',
    activities: [act('hevy-hk', 'other', '07:02', '07:58', HEVY)],
    workouts: [wo('w1', '07:00', '08:00')],
    expected: { 'hevy-hk': 'w1' },
  },
  {
    name: 'overlap of exactly 50% of the shorter duration hides',
    activities: [act('a', 'other', '07:30', '08:30')],
    workouts: [wo('w1', '07:00', '08:00')],
    expected: { a: 'w1' },
  },
  {
    name: 'overlap under 50% of the shorter duration keeps',
    activities: [act('a', 'other', '07:35', '08:35')],
    workouts: [wo('w1', '07:00', '08:00')],
    expected: { a: null },
  },
  {
    name: 'the shorter duration is the workout when the activity is longer',
    activities: [act('a', 'other', '06:00', '09:00')],
    workouts: [wo('w1', '07:00', '07:20')],
    expected: { a: 'w1' },
  },
  {
    name: 'a run overlapping a workout is kept (rule 1 is for other/strength-like types only)',
    activities: [act('run', 'run', '07:00', '08:00', WATCH)],
    workouts: [wo('w1', '07:00', '08:00')],
    expected: { run: null },
  },
  {
    name: 'an unknown type reads as other and is hidden',
    activities: [act('a', 'functional_strength', '07:00', '08:00')],
    workouts: [wo('w1', '07:00', '08:00')],
    expected: { a: 'w1' },
  },
  {
    name: 'an open (live) workout hides nothing',
    activities: [act('a', 'other', '07:00', '08:00')],
    workouts: [wo('live', '07:00', null)],
    expected: { a: null },
  },
  {
    name: 'touching but not overlapping keeps',
    activities: [act('a', 'other', '08:00', '09:00')],
    workouts: [wo('w1', '07:00', '08:00')],
    expected: { a: null },
  },
  {
    name: 'with two overlapping workouts the larger overlap wins',
    activities: [act('a', 'other', '07:00', '08:00')],
    workouts: [wo('w-small', '06:30', '07:31'), wo('w-big', '07:20', '08:20')],
    expected: { a: 'w-big' },
  },
  // Rule 2: same session from two Health sources.
  {
    name: 'Watch run + Strava-app copy: the Strava copy is the duplicate',
    activities: [act('watch', 'run', '06:00', '06:50', WATCH), act('strava', 'run', '06:02', '06:55', STRAVA)],
    expected: { watch: null, strava: 'watch' },
  },
  {
    name: 'input order does not matter',
    activities: [act('strava', 'run', '06:02', '06:55', STRAVA), act('watch', 'run', '06:00', '06:50', WATCH)],
    expected: { watch: null, strava: 'watch' },
  },
  {
    name: 'Strava beats other Health sources',
    activities: [act('nrc', 'run', '06:00', '06:40', NRC), act('strava', 'run', '06:01', '06:41', STRAVA)],
    expected: { strava: null, nrc: 'strava' },
  },
  {
    name: 'three sources: both losers point at the Watch row',
    activities: [act('nrc', 'run', '06:03', '06:44', NRC), act('strava', 'run', '06:01', '06:41', STRAVA), act('watch', 'run', '06:00', '06:40', WATCH)],
    expected: { watch: null, strava: 'watch', nrc: 'watch' },
  },
  {
    name: 'a Strava-recorded activity with no other copy is kept',
    activities: [act('strava', 'cycle', '06:00', '08:00', STRAVA)],
    expected: { strava: null },
  },
  {
    name: 'start exactly 5 min apart is a duplicate',
    activities: [act('watch', 'run', '06:00', '06:40', WATCH), act('strava', 'run', '06:05', '06:45', STRAVA)],
    expected: { watch: null, strava: 'watch' },
  },
  {
    name: 'start more than 5 min apart keeps both',
    activities: [act('watch', 'run', '06:00', '06:40', WATCH), act('strava', 'run', '06:06', '06:46', STRAVA)],
    expected: { watch: null, strava: null },
  },
  {
    name: 'durations exactly 20% apart (of the longer) is a duplicate',
    activities: [act('watch', 'run', '06:00', '06:50', WATCH), act('strava', 'run', '06:00', '06:40', STRAVA)],
    expected: { watch: null, strava: 'watch' },
  },
  {
    name: 'durations more than 20% apart keep both',
    activities: [act('watch', 'run', '06:00', '06:50', WATCH), act('strava', 'run', '06:00', '06:39', STRAVA)],
    expected: { watch: null, strava: null },
  },
  {
    name: 'different type families keep both (a walk and a run at the same time)',
    activities: [act('watch', 'run', '06:00', '06:40', WATCH), act('strava', 'walk', '06:00', '06:40', STRAVA)],
    expected: { watch: null, strava: null },
  },
  {
    name: 'yoga and flexibility are one family',
    activities: [act('watch', 'yoga', '18:00', '18:45', WATCH), act('other', 'flexibility', '18:01', '18:44', NRC)],
    expected: { watch: null, other: 'watch' },
  },
  {
    name: 'same rank: the earlier-created row is kept',
    activities: [
      act('late', 'run', '06:00', '06:40', NRC, '2026-10-01T09:00:00.000Z'),
      act('early', 'run', '06:01', '06:40', NRC, '2026-10-01T08:00:00.000Z'),
    ],
    expected: { early: null, late: 'early' },
  },
  {
    name: 'two back-to-back runs from one source are separate sessions',
    activities: [act('r1', 'run', '06:00', '06:30', WATCH), act('r2', 'run', '06:31', '07:01', WATCH)],
    expected: { r1: null, r2: null },
  },
  // Rules together.
  {
    name: 'rows hidden by a workout do not take part in rule 2',
    activities: [act('hk-watch', 'other', '07:00', '08:00', WATCH), act('hk-hevy', 'other', '07:01', '07:59', HEVY)],
    workouts: [wo('w1', '07:00', '08:00')],
    expected: { 'hk-watch': 'w1', 'hk-hevy': 'w1' },
  },
  {
    name: 'two other-type copies with no Eddy workout: the Watch copy is kept',
    activities: [act('hk-watch', 'other', '07:00', '08:00', WATCH), act('hk-strava', 'other', '07:01', '07:59', STRAVA)],
    expected: { 'hk-watch': null, 'hk-strava': 'hk-watch' },
  },
  {
    name: 'winner deleted (no longer passed in): the former loser is kept',
    activities: [act('strava', 'run', '06:02', '06:55', STRAVA)],
    expected: { strava: null },
  },
  {
    name: 'rows with unusable times are left shown',
    activities: [act('bad', 'other', '08:00', '07:00')],
    workouts: [wo('w1', '07:00', '08:00')],
    expected: { bad: null },
  },
];

describe('computeDuplicates', () => {
  for (const { name, activities, workouts, expected } of CASES) {
    it(name, () => {
      const out = computeDuplicates(activities, workouts ?? []);
      expect(Object.fromEntries(out)).toEqual(expected);
    });
  }
});
