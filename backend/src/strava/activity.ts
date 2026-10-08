import { tzOffsetMs } from '../lib/time';
import { DEFAULT_TIMEZONE, isTimeZone } from '../plans/settings';
import { isStretchExercise } from '../engine/stretch';
import type { CreateActivity } from './api';

/**
 * How an Eddy workout becomes a Strava manual activity. Workouts logged in the app and workouts the athlete told Claude
 * about (MCP log_workout, source 'claude': the coach logs only sessions the athlete says they did) go to Strava, under
 * the same rules (finished, ended after the Strava connect, so no backfill). Hevy imports are history from another app,
 * and Apple Health imports live in `activities`, never in `workouts` (they came from another app, which has likely
 * sent them to Strava already).
 */
export const UPLOAD_SOURCES: readonly string[] = ['app', 'claude'];
const MAX_DESCRIPTION = 1800;
const LB_PER_KG = 1 / 0.45359237;
const PER_SIDE = new Set(['reps_per_side', 'hold_per_side']);

export interface SummarySet {
  type: string;
  side: string | null;
  weight_kg: number | null;
  added_kg: number | null;
  assist_kg: number | null;
  reps: number | null;
  hold_s: number | null;
  duration_s: number | null;
  distance_m: number | null;
}

export interface SummaryExercise {
  name: string;
  category: string;
  trackingType: string;
  sets: SummarySet[];
  /** This workout beat every earlier one on the exercise's headline number. */
  pr: boolean;
}

export interface WorkoutRow {
  id: string;
  name: string;
  started_at: string;
  ended_at: string | null;
  source: string;
  deleted_at: string | null;
}

const num = (x: number) => String(Number(x.toFixed(2)));

function weight(kg: number, imperial: boolean): string {
  return imperial ? `${num(Math.round(kg * LB_PER_KG * 10) / 10)} lb` : `${num(kg)} kg`;
}

function clock(seconds: number): string {
  const total = Math.max(0, Math.round(seconds));
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, '0')}`;
}

/** Sets that count: no warm-ups, and one row per left/right pair of a per-side exercise. */
export function workingSets(sets: readonly SummarySet[]): SummarySet[] {
  const working = sets.filter((s) => s.type !== 'warmup');
  return working.some((s) => s.side === 'left') ? working.filter((s) => s.side !== 'right') : working;
}

interface Token { count: string; load: string | null }

function token(s: SummarySet, trackingType: string, imperial: boolean): Token | null {
  const side = PER_SIDE.has(trackingType) ? '/side' : '';
  switch (trackingType) {
    case 'weight_reps':
    case 'reps_per_side':
      if (s.reps == null) return null;
      return { count: `${s.reps}${side}`, load: s.weight_kg ? weight(s.weight_kg, imperial) : null };
    case 'bodyweight_reps': {
      if (s.reps == null) return null;
      const net = (s.added_kg ?? 0) - (s.assist_kg ?? 0);
      const load = net > 0 ? `+${weight(net, imperial)}` : net < 0 ? `−${weight(-net, imperial)} assist` : null;
      return { count: String(s.reps), load };
    }
    case 'hold':
    case 'hold_per_side':
      return s.hold_s == null ? null : { count: `${num(s.hold_s)} s${side}`, load: null };
    case 'duration':
      return s.duration_s == null ? null : { count: clock(s.duration_s), load: null };
    case 'distance_duration':
      if (s.distance_m == null) return null;
      return { count: `${num(s.distance_m / 1000)} km${s.duration_s ? ` in ${clock(s.duration_s)}` : ''}`, load: null };
    default:
      return s.reps == null ? null : { count: String(s.reps), load: null };
  }
}

/** "3×8 @ 62.5 kg", "8/8/6 @ 62.5 kg", "2×8 @ 60 kg, 6 @ 65 kg", "3×30 s". Null when no set has a value. */
export function describeSets(sets: readonly SummarySet[], trackingType: string, imperial: boolean): string | null {
  const tokens = workingSets(sets).map((s) => token(s, trackingType, imperial)).filter((t): t is Token => t !== null);
  if (tokens.length === 0) return null;
  const groups: { n: number; t: Token }[] = [];
  for (const t of tokens) {
    const last = groups[groups.length - 1];
    if (last && last.t.count === t.count && last.t.load === t.load) last.n += 1;
    else groups.push({ n: 1, t });
  }
  const at = (load: string | null) => (load ? ` @ ${load}` : '');
  if (groups.length === 1) {
    const g = groups[0]!;
    return `${g.n > 1 ? `${g.n}×` : ''}${g.t.count}${at(g.t.load)}`;
  }
  const loads = new Set(tokens.map((t) => t.load));
  if (loads.size === 1 && tokens[0]!.load !== null) return `${tokens.map((t) => t.count).join('/')}${at(tokens[0]!.load)}`;
  return groups.map((g) => `${g.n > 1 ? `${g.n}×` : ''}${g.t.count}${at(g.t.load)}`).join(', ');
}

/** The Strava description: one line per exercise, a trophy on PRs, then the Eddy credit. */
export function describeWorkout(exercises: readonly SummaryExercise[], imperial: boolean): string {
  const footer = 'Logged with Eddy';
  const lines: string[] = [];
  let length = footer.length + 4; // the blank line before the footer, and room for "\n…"
  for (const ex of exercises) {
    const sets = describeSets(ex.sets, ex.trackingType, imperial);
    if (sets === null) continue;
    const line = `${ex.name} ${sets}${ex.pr ? ' 🏆' : ''}`;
    if (length + line.length + 1 > MAX_DESCRIPTION) {
      lines.push('…');
      break;
    }
    lines.push(line);
    length += line.length + 1;
  }
  return lines.length > 0 ? `${lines.join('\n')}\n\n${footer}` : footer;
}

/** Strava's sport type: "Workout" for an all-stretch/mobility session (a mobility routine), else "WeightTraining". */
export function sportType(exercises: readonly SummaryExercise[]): string {
  const worked = exercises.filter((e) => workingSets(e.sets).length > 0);
  return worked.length > 0 && worked.every((e) => isStretchExercise(e)) ? 'Workout' : 'WeightTraining';
}

/** Wall-clock start in the user's zone. Strava reads start_date_local as local time and ignores the Z. */
export function startDateLocal(startedAt: string, timeZone: string): string {
  const utc = Date.parse(startedAt);
  return `${new Date(utc + tzOffsetMs(utc, timeZone)).toISOString().slice(0, 19)}Z`;
}

type ExerciseRow = { wex_id: string; exercise_id: string; name: string | null; category: string | null; tracking_type: string | null };
type SetRow = SummarySet & { workout_exercise_id: string };
type BestRow = { exercise_id: string; w: number | null; r: number | null; h: number | null };

function headline(trackingType: string, sets: readonly SummarySet[]): { key: 'w' | 'r' | 'h'; value: number } | null {
  const working = sets.filter((s) => s.type !== 'warmup');
  const max = (f: (s: SummarySet) => number | null) => Math.max(0, ...working.map((s) => f(s) ?? 0));
  switch (trackingType) {
    case 'weight_reps':
    case 'reps_per_side':
      return { key: 'w', value: max((s) => s.weight_kg) };
    case 'bodyweight_reps':
      return { key: 'r', value: max((s) => s.reps) };
    case 'hold':
    case 'hold_per_side':
      return { key: 'h', value: max((s) => s.hold_s) };
    default:
      return null;
  }
}

/**
 * The activity for a workout, or null when it must not go to Strava: missing, deleted, unfinished, imported, or
 * without a single working set. The name is the workout's; the description lists exercises and sets.
 */
export async function buildWorkoutActivity(
  db: D1Database, userId: string, workoutId: string,
): Promise<{ activity: CreateActivity; startedAtMs: number } | null> {
  const [w, ex, sets, settings] = await db.batch([
    db.prepare('SELECT id, name, started_at, ended_at, source, deleted_at FROM workouts WHERE id = ? AND user_id = ?').bind(workoutId, userId),
    db.prepare(`SELECT we.id AS wex_id, we.exercise_id, e.name, e.category, e.tracking_type
                FROM workout_exercises we LEFT JOIN exercises e ON e.id = we.exercise_id AND (e.user_id IS NULL OR e.user_id = we.user_id)
                WHERE we.workout_id = ? AND we.user_id = ? AND we.deleted_at IS NULL ORDER BY we.sort`).bind(workoutId, userId),
    db.prepare(`SELECT s.workout_exercise_id, s.type, s.side, s.weight_kg, s.added_kg, s.assist_kg, s.reps, s.hold_s, s.duration_s, s.distance_m
                FROM sets s JOIN workout_exercises we ON we.id = s.workout_exercise_id AND we.user_id = s.user_id
                WHERE we.workout_id = ? AND s.user_id = ? AND s.deleted_at IS NULL ORDER BY s.sort, s.created_at`).bind(workoutId, userId),
    db.prepare('SELECT units, timezone FROM user_settings WHERE id = ? AND user_id = ?').bind(userId, userId),
  ]);
  const workout = (w!.results as WorkoutRow[])[0];
  if (!workout || workout.deleted_at !== null || workout.ended_at === null || !UPLOAD_SOURCES.includes(workout.source)) return null;
  const setsByWex = new Map<string, SummarySet[]>();
  for (const { workout_exercise_id, ...s } of sets!.results as SetRow[]) {
    setsByWex.set(workout_exercise_id, [...(setsByWex.get(workout_exercise_id) ?? []), s]);
  }
  const rows = ex!.results as ExerciseRow[];
  const exercises: (SummaryExercise & { exerciseId: string })[] = rows.map((r) => ({
    exerciseId: r.exercise_id, name: r.name ?? r.exercise_id, category: r.category ?? '', trackingType: r.tracking_type ?? 'weight_reps',
    sets: setsByWex.get(r.wex_id) ?? [], pr: false,
  }));
  if (!exercises.some((e) => workingSets(e.sets).length > 0)) return null;

  await markPrs(db, userId, workout.started_at, exercises);
  const s = (settings!.results as { units: string | null; timezone: string | null }[])[0];
  const timeZone = s?.timezone && isTimeZone(s.timezone) ? s.timezone : DEFAULT_TIMEZONE;
  const elapsed = Math.max(60, Math.round((Date.parse(workout.ended_at) - Date.parse(workout.started_at)) / 1000));
  const activity: CreateActivity = {
    name: workout.name.trim().slice(0, 120) || 'Workout',
    sport_type: sportType(exercises),
    start_date_local: startDateLocal(workout.started_at, timeZone),
    elapsed_time: elapsed,
    description: describeWorkout(exercises, s?.units === 'imperial'),
    trainer: true,
  };
  return { activity, startedAtMs: Date.parse(workout.started_at) };
}

/** Flags exercises whose headline number (heaviest weight, most reps, longest hold) beats every earlier workout. */
async function markPrs(db: D1Database, userId: string, startedAt: string, exercises: (SummaryExercise & { exerciseId: string })[]): Promise<void> {
  const ids = [...new Set(exercises.map((e) => e.exerciseId))].slice(0, 90);
  if (ids.length === 0) return;
  const { results } = await db.prepare(
    `SELECT we.exercise_id, MAX(s.weight_kg) AS w, MAX(s.reps) AS r, MAX(s.hold_s) AS h
     FROM sets s
     JOIN workout_exercises we ON we.id = s.workout_exercise_id AND we.user_id = s.user_id
     JOIN workouts w ON w.id = we.workout_id AND w.user_id = s.user_id
     WHERE s.user_id = ? AND s.deleted_at IS NULL AND s.type <> 'warmup' AND we.deleted_at IS NULL AND w.deleted_at IS NULL
       AND w.started_at < ? AND we.exercise_id IN (${ids.map(() => '?').join(', ')})
     GROUP BY we.exercise_id`,
  ).bind(userId, startedAt, ...ids).all<BestRow>();
  const prior = new Map(results.map((r) => [r.exercise_id, r]));
  for (const e of exercises) {
    const h = headline(e.trackingType, e.sets);
    const before = prior.get(e.exerciseId)?.[h?.key ?? 'w'] ?? 0;
    e.pr = h !== null && before > 0 && h.value > before;
  }
}
