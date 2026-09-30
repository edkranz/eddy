import { badRequest } from '../../lib/errors';
import { localToUtcIso, toIso } from '../../lib/time';

export type HevySetType = 'warmup' | 'normal' | 'drop' | 'failure';

export interface HevySet {
  index: number;
  type: HevySetType;
  weight_kg: number | null;
  reps: number | null;
  distance_m: number | null;
  duration_s: number | null;
  rpe: number | null;
}

export interface HevyExercise {
  hevy_name: string;
  superset_id: string | null;
  notes: string | null;
  sets: HevySet[];
}

export interface HevyWorkout {
  title: string;
  /** UTC ISO. Hevy writes local wall-clock time; it is converted with the user's time zone. */
  start_time: string;
  end_time: string | null;
  description: string | null;
  exercises: HevyExercise[];
}

const LB_TO_KG = 0.45359237;
const MILE_TO_M = 1609.344;
const MONTHS: Record<string, number> = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 };
const REQUIRED = ['title', 'start_time', 'end_time', 'exercise_title', 'set_index', 'set_type', 'reps'] as const;

/** RFC 4180 CSV: quoted fields may hold commas, newlines and "" escapes. Strips a UTF-8 BOM. */
export function parseCsv(text: string): string[][] {
  const s = text.charCodeAt(0) === 0xfeff ? text.slice(1) : text;
  const rows: string[][] = [];
  let row: string[] = [];
  let field = '';
  let quoted = false;
  for (let i = 0; i < s.length; i++) {
    const ch = s[i]!;
    if (quoted) {
      if (ch === '"') {
        if (s[i + 1] === '"') {
          field += '"';
          i++;
        } else quoted = false;
      } else field += ch;
    } else if (ch === '"') quoted = true;
    else if (ch === ',') {
      row.push(field);
      field = '';
    } else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && s[i + 1] === '\n') i++;
      row.push(field);
      rows.push(row);
      row = [];
      field = '';
    } else field += ch;
  }
  if (quoted) throw badRequest('CSV has an unterminated quoted field');
  if (field !== '' || row.length > 0) {
    row.push(field);
    rows.push(row);
  }
  return rows.filter((r) => r.some((f) => f.trim() !== ''));
}

/** "28 Mar 2025, 17:29" (local) or ISO-8601 (with or without offset). Returns UTC ISO or null. */
export function parseHevyDate(raw: string, timeZone: string): string | null {
  const v = raw.trim();
  if (v === '') return null;
  const m = /^(\d{1,2}) ([A-Za-z]{3})[a-z]* (\d{4}),? (\d{1,2}):(\d{2})(?::(\d{2}))?$/.exec(v);
  if (m) {
    const month = MONTHS[m[2]!.toLowerCase()];
    if (!month) return null;
    const pad = (x: string | number) => String(x).padStart(2, '0');
    return localToUtcIso(`${m[3]}-${pad(month)}-${pad(m[1]!)}T${pad(m[4]!)}:${m[5]}${m[6] ? `:${m[6]}` : ''}`, timeZone);
  }
  if (/(Z|[+-]\d{2}:?\d{2})$/.test(v)) return toIso(v);
  const local = /^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}(?::\d{2})?)$/.exec(v);
  return local ? localToUtcIso(`${local[1]}T${local[2]}`, timeZone) : null;
}

export function mapSetType(raw: string): HevySetType {
  switch (raw.trim().toLowerCase()) {
    case 'warmup':
    case '2':
      return 'warmup';
    case 'dropset':
    case 'drop':
    case '3':
      return 'drop';
    case 'failure':
    case '4':
      return 'failure';
    default:
      return 'normal';
  }
}

/**
 * Parses Hevy's workout_data.csv into workouts. Weight comes from weight_kg or weight_lbs, distance from
 * distance_km or distance_miles, whichever the export has. Throws 400 with the line number on bad data.
 */
export function parseHevyCsv(text: string, timeZone: string): HevyWorkout[] {
  const rows = parseCsv(text);
  if (rows.length === 0) throw badRequest('CSV is empty');
  const header = rows[0]!.map((h) => h.trim().toLowerCase());
  const missing = REQUIRED.filter((c) => !header.includes(c));
  if (missing.length > 0) throw badRequest('CSV is missing Hevy columns', { missing_columns: missing });
  const col = (name: string) => header.indexOf(name);
  const idx = {
    title: col('title'), start: col('start_time'), end: col('end_time'), description: col('description'),
    exercise: col('exercise_title'), superset: col('superset_id'), notes: col('exercise_notes'), setIndex: col('set_index'),
    setType: col('set_type'), kg: col('weight_kg'), lbs: col('weight_lbs'), reps: col('reps'), km: col('distance_km'),
    miles: col('distance_miles'), duration: col('duration_seconds'), rpe: col('rpe'),
  };

  const workouts = new Map<string, HevyWorkout>();
  for (let r = 1; r < rows.length; r++) {
    const row = rows[r]!;
    const line = r + 1;
    const get = (i: number) => (i >= 0 ? (row[i] ?? '').trim() : '');
    const num = (i: number, what: string): number | null => {
      const v = get(i);
      if (v === '') return null;
      const n = Number(v);
      if (!Number.isFinite(n)) throw badRequest(`Row ${line}: ${what} "${v}" is not a number`);
      return n;
    };

    const title = get(idx.title);
    const startRaw = get(idx.start);
    const start = parseHevyDate(startRaw, timeZone);
    if (!start) throw badRequest(`Row ${line}: start_time "${startRaw}" is not a date`);
    const name = get(idx.exercise);
    if (!name) throw badRequest(`Row ${line}: exercise_title is empty`);

    const key = `${title}\u0000${startRaw}`;
    let w = workouts.get(key);
    if (!w) {
      w = {
        title: title || 'Workout',
        start_time: start,
        end_time: parseHevyDate(get(idx.end), timeZone),
        description: get(idx.description) || null,
        exercises: [],
      };
      workouts.set(key, w);
    }

    const kg = num(idx.kg, 'weight_kg');
    const lbs = num(idx.lbs, 'weight_lbs');
    const km = num(idx.km, 'distance_km');
    const miles = num(idx.miles, 'distance_miles');
    const duration = num(idx.duration, 'duration_seconds');
    const reps = num(idx.reps, 'reps');
    const weight = kg ?? (lbs === null ? null : Math.round(lbs * LB_TO_KG * 100) / 100);
    const set: HevySet = {
      index: num(idx.setIndex, 'set_index') ?? 0,
      type: mapSetType(get(idx.setType)),
      weight_kg: weight !== null && weight > 0 ? weight : null,
      reps: reps !== null && reps > 0 ? Math.round(reps) : null,
      distance_m: km !== null && km > 0 ? Math.round(km * 1000 * 10) / 10 : miles !== null && miles > 0 ? Math.round(miles * MILE_TO_M * 10) / 10 : null,
      duration_s: duration !== null && duration > 0 ? duration : null,
      rpe: num(idx.rpe, 'rpe'),
    };

    const superset = get(idx.superset) || null;
    const last = w.exercises.at(-1);
    const lastSet = last?.sets.at(-1);
    if (last && last.hevy_name === name && last.superset_id === superset && lastSet && set.index > lastSet.index) {
      last.sets.push(set);
    } else {
      w.exercises.push({ hevy_name: name, superset_id: superset, notes: get(idx.notes) || null, sets: [set] });
    }
  }
  return [...workouts.values()];
}
