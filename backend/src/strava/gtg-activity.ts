// A GTG day as one Strava activity (#25 - GTG days on Strava, spec §5): every done set with reps of the user's local
// day across their GTG programs, as a WeightTraining strength file (the manual activity is the fallback, as for
// workouts). Strava needs a duration; a GTG day spreads over hours, so it counts 60 s per set.
import { parseEquipment } from '../engine/load';
import { localDateOf } from '../lib/zoned';
import { DEFAULT_TIMEZONE, isTimeZone } from '../plans/settings';
import { describeSets, describeWorkout, muscleList, startDateLocal, strengthFile, type PreparedWorkout, type SummarySet } from './activity';
import { stravaExerciseType } from './exercise-types';

/** Strava's elapsed_time per GTG set. */
export const GTG_SECONDS_PER_SET = 60;
const NAME_PREFIX = 'Grease the Groove: ';
/** A local day lies within 14 h either side of its UTC date. */
const PAD_MS = 14 * 3_600_000;

export const gtgExternalId = (day: string): string => `eddy-gtg-${day}`;

type GtgSetRow = {
  exercise_id: string; reps: number; at: string; name: string | null; category: string | null; tracking_type: string | null;
  muscles: string | null; equipment: string | null;
};

const summarySet = (reps: number): SummarySet => ({
  type: 'normal', side: null, weight_kg: null, added_kg: null, assist_kg: null, reps, hold_s: null, duration_s: null, distance_m: null,
});

/** The activity and strength file for the user's GTG on local `day`, or null when no done set with reps fell on it. */
export async function buildGtgDayActivity(db: D1Database, userId: string, day: string): Promise<PreparedWorkout | null> {
  const from = new Date(Date.parse(`${day}T00:00:00Z`) - PAD_MS).toISOString();
  const to = new Date(Date.parse(`${day}T00:00:00Z`) + 86_400_000 + PAD_MS).toISOString();
  const [settings, rows] = await db.batch([
    db.prepare('SELECT units, timezone FROM user_settings WHERE id = ? AND user_id = ?').bind(userId, userId),
    db.prepare(`SELECT g.exercise_id, g.reps, g.at, e.name, e.category, e.tracking_type, e.muscles, e.equipment
                FROM gtg_sets g LEFT JOIN exercises e ON e.id = g.exercise_id AND (e.user_id IS NULL OR e.user_id = g.user_id)
                WHERE g.user_id = ? AND g.deleted_at IS NULL AND g.status = 'done' AND g.reps > 0 AND g.at >= ? AND g.at < ?
                ORDER BY g.at`).bind(userId, from, to),
  ]);
  const s = (settings!.results as { units: string | null; timezone: string | null }[])[0];
  const timeZone = s?.timezone && isTimeZone(s.timezone) ? s.timezone : DEFAULT_TIMEZONE;
  const sets = (rows!.results as GtgSetRow[]).filter((r) => localDateOf(Date.parse(r.at), timeZone) === day);
  if (sets.length === 0) return null;

  // By exercise, in the order each was first done that day.
  const byExercise = new Map<string, { row: GtgSetRow; sets: SummarySet[] }>();
  for (const r of sets) {
    const entry = byExercise.get(r.exercise_id) ?? { row: r, sets: [] };
    entry.sets.push(summarySet(r.reps));
    byExercise.set(r.exercise_id, entry);
  }
  const exercises = [...byExercise.values()].map(({ row, sets: exSets }) => ({
    exerciseId: row.exercise_id, name: row.name ?? row.exercise_id, category: row.category ?? '',
    trackingType: row.tracking_type ?? 'bodyweight_reps', sets: exSets, pr: false, muscles: row.muscles, equipment: row.equipment,
  }));
  const imperial = s?.units === 'imperial';
  const startedAt = sets[0]!.at;
  const elapsed = sets.length * GTG_SECONDS_PER_SET;
  const name = NAME_PREFIX + exercises.map((e) => `${e.name} ${describeSets(e.sets, e.trackingType, imperial) ?? ''}`.trim()).join(', ');
  return {
    activity: {
      name: name.slice(0, 120),
      sport_type: 'WeightTraining',
      start_date_local: startDateLocal(startedAt, timeZone),
      elapsed_time: elapsed,
      description: describeWorkout(exercises, imperial),
      trainer: true,
    },
    file: strengthFile(exercises.map((e) => ({
      trackingType: e.trackingType, sets: e.sets,
      exerciseType: stravaExerciseType({
        id: e.exerciseId, name: e.name, category: e.category, trackingType: e.trackingType,
        muscles: muscleList(e.muscles), equipment: e.equipment ? parseEquipment(e.equipment) : [],
      }),
    })), startedAt, elapsed, timeZone),
    startedAtMs: Date.parse(startedAt),
    kind: 'gtg',
  };
}
