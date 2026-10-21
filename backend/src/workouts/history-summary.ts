import { localDate } from '../lib/time';
import type { HistoryExercise, HistorySet, HistoryWorkout } from './history';

export interface SummaryExercise {
  workout_exercise_id: string; exercise_id: string; name: string;
  /** "30x10, 30x10, 30x9 @2": see formatSets. */
  sets: string;
  notes?: string;
  excluded?: true;
  /** How many warm-up sets were skipped from `sets`. */
  warmups?: number;
}
export interface SummaryWorkout { id: string; date: string; name: string; source: string; notes?: string; exercises: SummaryExercise[] }

/** planned_workout_id -> exercise_id -> the plan item's notes. */
export type PlanItemNotes = Map<string, Map<string, string>>;

/** Recursively drops null and undefined object keys. Array entries stay (they are records, not optional fields). */
export function omitNulls<T>(value: T): T {
  if (Array.isArray(value)) return value.map(omitNulls) as T;
  if (value && typeof value === 'object') {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value)) if (v !== null && v !== undefined) out[k] = omitNulls(v);
    return out as T;
  }
  return value;
}

/**
 * The athlete's note for an exercise. Rows with `plan_notes` already keep `notes` athlete-only, so it stays as written.
 * Legacy rows (no plan_notes) copied the coach cue into `notes`; one that just repeats the linked plan item's note is not the athlete's.
 */
export function athleteNotes(w: HistoryWorkout, e: HistoryExercise, planNotes: PlanItemNotes): string | null {
  const own = e.notes?.trim();
  if (!own) return null;
  if (e.plan_notes !== null) return e.notes;
  const cue = w.planned_workout_id ? planNotes.get(w.planned_workout_id)?.get(e.exercise_id)?.trim() : undefined;
  return cue !== undefined && cue === own ? null : e.notes;
}

const num = (n: number) => String(Math.round(n * 1000) / 1000);
const clock = (seconds: number) => {
  const total = Math.round(seconds); // round first so 119.6 s reads 2:00, never 1:60
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, '0')}`;
};
const TYPE_TAG: Record<string, string> = { drop: 'drop', failure: 'failure', negative: 'negative' };

/** One set's value, without side or RIR: "30x10", "10", "+10x5", "-20x5", "45s", "16kg 40s", "400m 2:30". */
function value(s: HistorySet): string {
  const load = s.weight_kg !== null ? `${num(s.weight_kg)}kg ` : '';
  if (s.distance_m !== null) return `${load}${num(s.distance_m)}m${s.duration_s !== null ? ` ${clock(s.duration_s)}` : ''}`;
  if (s.hold_s !== null) return `${load}${num(s.hold_s)}s`;
  if (s.reps !== null) {
    if (s.weight_kg !== null) return `${num(s.weight_kg)}x${s.reps}`;
    if (s.added_kg !== null) return `+${num(s.added_kg)}x${s.reps}`;
    if (s.assist_kg !== null) return `-${num(s.assist_kg)}x${s.reps}`;
    return String(s.reps);
  }
  if (s.duration_s !== null) return `${load}${clock(s.duration_s)}`;
  return load.trim() || '-';
}

function suffix(s: HistorySet): string {
  return (s.rir !== null ? ` @${s.rir}` : '') + (TYPE_TAG[s.type] ? ` ${TYPE_TAG[s.type]}` : '');
}

/** Working sets as strings: a left set followed by a right set reads "L 10 / R 9"; RIR trails each. */
function setStrings(sets: HistorySet[]): string[] {
  const out: string[] = [];
  for (let i = 0; i < sets.length; i++) {
    const s = sets[i]!;
    const next = sets[i + 1];
    if (s.side === 'left' && next?.side === 'right') {
      // One shared suffix when both sides agree; otherwise each side keeps its own RIR and type.
      out.push(suffix(s) === suffix(next) ? `L ${value(s)} / R ${value(next)}${suffix(next)}` : `L ${value(s)}${suffix(s)} / R ${value(next)}${suffix(next)}`);
      i++;
    } else if (s.side === 'left' || s.side === 'right') {
      out.push(`${s.side === 'left' ? 'L' : 'R'} ${value(s)}${suffix(s)}`);
    } else out.push(`${value(s)}${suffix(s)}`);
  }
  return out;
}

/** Identical consecutive sets collapse: "3×30x10 @2". */
function formatSets(sets: HistorySet[]): string {
  const parts: string[] = [];
  let run: { text: string; count: number } | null = null;
  for (const text of setStrings(sets)) {
    if (run && run.text === text) run.count++;
    else {
      if (run) parts.push(run.count > 1 ? `${run.count}×${run.text}` : run.text);
      run = { text, count: 1 };
    }
  }
  if (run) parts.push(run.count > 1 ? `${run.count}×${run.text}` : run.text);
  return parts.join(', ');
}

export function summarizeHistory(workouts: HistoryWorkout[], planItemNotes: PlanItemNotes, timezone: string): SummaryWorkout[] {
  return workouts.map((w) => ({
    id: w.id,
    date: localDate(w.started_at, timezone),
    name: w.name,
    source: w.source,
    ...(w.notes ? { notes: w.notes } : {}),
    exercises: w.exercises.map((e): SummaryExercise => {
      const notes = athleteNotes(w, e, planItemNotes);
      const warmups = e.sets.filter((s) => s.type === 'warmup').length;
      return {
        workout_exercise_id: e.workout_exercise_id, exercise_id: e.exercise_id, name: e.name,
        sets: formatSets(e.sets.filter((s) => s.type !== 'warmup')),
        ...(notes ? { notes } : {}),
        ...(e.excluded ? { excluded: true as const } : {}),
        ...(warmups > 0 ? { warmups } : {}),
      };
    }),
  }));
}
