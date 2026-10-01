/** Hevy-compatible workout CSV (spec §10 Hevy import columns) plus Eddy extras. Pure. */

export const HEVY_COLUMNS = [
  'title', 'start_time', 'end_time', 'description', 'exercise_title', 'superset_id', 'exercise_notes',
  'set_index', 'set_type', 'weight_kg', 'reps', 'distance_km', 'duration_seconds', 'rpe',
] as const;
export const EXTRA_COLUMNS = ['rir', 'added_kg', 'assist_kg', 'side'] as const;
export const CSV_COLUMNS = [...HEVY_COLUMNS, ...EXTRA_COLUMNS];

export interface ExportRow {
  workout_id: string;
  title: string;
  started_at: string;
  ended_at: string | null;
  notes: string | null;
  workout_exercise_id: string;
  exercise_title: string;
  superset: string | null;
  exercise_notes: string | null;
  set_type: string;
  side: string | null;
  weight_kg: number | null;
  added_kg: number | null;
  assist_kg: number | null;
  reps: number | null;
  hold_s: number | null;
  duration_s: number | null;
  distance_m: number | null;
  rir: number | null;
  rir_estimated: number;
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const SET_TYPES: Record<string, string> = { warmup: 'warmup', normal: 'normal', failure: 'failure', drop: 'dropset', negative: 'normal' };

/** Hevy's "d MMM yyyy, HH:mm" in `timezone`. Month names are fixed (ICU en-GB would give "Sept"). */
export function formatHevyTime(iso: string, timezone: string): string {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: timezone, year: 'numeric', month: 'numeric', day: 'numeric',
    hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
  }).formatToParts(new Date(iso));
  const get = (type: Intl.DateTimeFormatPartTypes): string => parts.find((p) => p.type === type)?.value ?? '';
  const month = MONTHS[Number(get('month')) - 1] ?? '';
  return `${Number(get('day'))} ${month} ${get('year')}, ${get('hour')}:${get('minute')}`;
}

/** Quoted text cell. Leading = + - @ tab/CR get a ' prefix so spreadsheets never evaluate them. */
export function csvText(value: string | null | undefined): string {
  let s = value ?? '';
  if (/^[=+\-@\t\r]/.test(s)) s = `'${s}`;
  return `"${s.replace(/"/g, '""')}"`;
}

function csvNumber(value: number | null | undefined): string {
  if (value == null || !Number.isFinite(value)) return '';
  return String(Math.round(value * 1000) / 1000);
}

export function buildWorkoutsCsv(rows: readonly ExportRow[], timezone: string): string {
  const lines = [CSV_COLUMNS.map((c) => `"${c}"`).join(',')];
  let currentExercise = '';
  let setIndex = 0;
  for (const r of rows) {
    if (r.workout_exercise_id !== currentExercise) {
      currentExercise = r.workout_exercise_id;
      setIndex = 0;
    } else {
      setIndex += 1;
    }
    const weight = r.weight_kg ?? (r.added_kg != null && r.added_kg > 0 ? r.added_kg : null);
    const rpe = r.rir != null && !r.rir_estimated ? 10 - r.rir : null;
    lines.push([
      csvText(r.title),
      csvText(formatHevyTime(r.started_at, timezone)),
      csvText(r.ended_at ? formatHevyTime(r.ended_at, timezone) : ''),
      csvText(r.notes),
      csvText(r.exercise_title),
      csvText(r.superset),
      csvText(r.exercise_notes),
      String(setIndex),
      csvText(SET_TYPES[r.set_type] ?? 'normal'),
      csvNumber(weight),
      csvNumber(r.reps),
      csvNumber(r.distance_m != null ? r.distance_m / 1000 : null),
      csvNumber(r.duration_s ?? r.hold_s),
      csvNumber(rpe),
      csvNumber(r.rir),
      csvNumber(r.added_kg),
      csvNumber(r.assist_kg),
      csvText(r.side),
    ].join(','));
  }
  return `${lines.join('\n')}\n`;
}
