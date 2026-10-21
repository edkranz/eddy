import { z } from 'zod';
import { liveRowsWhere, readSyncedRow, requireLiveRow, writeSyncedRows, MAX_SYNCED_WRITES, type SyncedWrite, type WireRow } from '../db/server-write';
import { loadCatalog, type CatalogExercise } from '../exercises/catalog';
import { assertKnownExercises, requireExercise } from '../exercises/resolve';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { resolveEquipmentProfile } from '../profiles/service';

/** Workouts Claude logs are tagged so the app never treats them as its own live session or exports them to Health. */
export const CLAUDE_SOURCE = 'claude';

const MINUTE_MS = 60_000;
/** Without explicit times a logged session is assumed to take 3 minutes per set, at least 10 minutes. */
const DEFAULT_SET_MS = 3 * MINUTE_MS;
const MIN_SESSION_MS = 10 * MINUTE_MS;
/** Clock skew allowed for "now". A future session is a plan, not a log. */
const FUTURE_SLACK_MS = 5 * MINUTE_MS;

const IsoDateTime = z.string().datetime({ offset: true });

export const SetTypeInput = z.enum(['warmup', 'normal', 'drop', 'failure', 'negative']);

const setFields = {
  weight_kg: z.number().min(0).max(1000).describe('External load in kg for weight_reps lifts (optional for per-side lifts, and for hold, hold_per_side and distance_duration sets such as a weighted hold or carry)'),
  added_kg: z.number().min(0).max(500).describe('Extra load on a bodyweight exercise (weighted pull-ups, dips)'),
  assist_kg: z.number().min(0).max(500).describe('Assistance on a bodyweight exercise (band or machine)'),
  reps: z.number().int().min(0).max(1000),
  hold_s: z.number().min(0).max(36_000).describe('Hold time in seconds (per side for per-side holds)'),
  duration_s: z.number().min(0).max(86_400),
  distance_m: z.number().min(0).max(1_000_000),
  rir: z.number().int().min(0).max(10).describe('Reps in reserve (0 = failure)'),
};

export const SetInput = z.object({
  type: SetTypeInput.default('normal'),
  side: z.enum(['left', 'right', 'both']).optional()
    .describe('For per-side exercises: left, right, or both (two rows with the same values). Omitted on a per-side exercise means both.'),
  weight_kg: setFields.weight_kg.optional(),
  added_kg: setFields.added_kg.optional(),
  assist_kg: setFields.assist_kg.optional(),
  reps: setFields.reps.optional(),
  hold_s: setFields.hold_s.optional(),
  duration_s: setFields.duration_s.optional(),
  distance_m: setFields.distance_m.optional(),
  rir: setFields.rir.optional(),
  rir_estimated: z.boolean().optional().describe('true when the RIR is a guess'),
  is_max_test: z.boolean().optional().describe('true for a max-reps or max-hold test (feeds GTG and skill progress)'),
  completed_at: IsoDateTime.optional().describe('When the set was done; defaults to a time spread across the session'),
});
export type SetInput = z.infer<typeof SetInput>;

export const ExerciseInput = z.object({
  exercise_id: z.string().min(1).describe('Exercise id from search_exercises'),
  superset: z.string().max(16).optional().describe('Same letter on exercises done as a superset'),
  notes: z.string().max(2000).optional(),
  sets: z.array(SetInput).min(1).max(50),
});

export const LogWorkoutInput = z.object({
  name: z.string().trim().min(1).max(120).optional().describe('Defaults to the planned workout name, else "Workout"'),
  started_at: IsoDateTime.optional().describe('ISO-8601; defaults so the session ends at ended_at or now'),
  ended_at: IsoDateTime.optional(),
  notes: z.string().max(4000).optional(),
  planned_workout_id: z.string().min(1).optional().describe('Plan this session fulfils; it is marked done'),
  equipment_profile: z.string().min(1).optional().describe('Equipment profile id or name; defaults to the plan profile'),
  routine_id: z.string().min(1).optional().describe('Routine this session followed, from list_routines'),
  exercises: z.array(ExerciseInput).min(1).max(40),
});
export type LogWorkoutInput = z.infer<typeof LogWorkoutInput>;

export const UpdateWorkoutInput = z.object({
  id: z.string().min(1).describe('Workout id from get_workout_history or log_workout'),
  name: z.string().trim().min(1).max(120).optional(),
  started_at: IsoDateTime.optional(),
  ended_at: IsoDateTime.optional(),
  notes: z.string().max(4000).nullable().optional(),
  equipment_profile: z.string().min(1).nullable().optional().describe('Profile id or name; null clears it'),
  planned_workout_id: z.string().min(1).nullable().optional().describe('Link a plan (marked done) or null to unlink'),
});
export type UpdateWorkoutInput = z.infer<typeof UpdateWorkoutInput>;

export const AddSetsInput = z.object({
  workout_id: z.string().min(1),
  exercise_id: z.string().min(1).optional().describe('Appends to this exercise in the workout, or adds it at the end'),
  workout_exercise_id: z.string().min(1).optional().describe('Appends to exactly this exercise entry (from get_workout_history)'),
  sets: z.array(SetInput).min(1).max(50),
});
export type AddSetsInput = z.infer<typeof AddSetsInput>;

export const UpdateSetInput = z.object({
  set_id: z.string().min(1).describe('Set id from get_workout_history (format "full") or log_workout'),
  type: SetTypeInput.optional(),
  side: z.enum(['left', 'right']).nullable().optional(),
  weight_kg: setFields.weight_kg.nullable().optional(),
  added_kg: setFields.added_kg.nullable().optional(),
  assist_kg: setFields.assist_kg.nullable().optional(),
  reps: setFields.reps.nullable().optional(),
  hold_s: setFields.hold_s.nullable().optional(),
  duration_s: setFields.duration_s.nullable().optional(),
  distance_m: setFields.distance_m.nullable().optional(),
  rir: setFields.rir.nullable().optional(),
  rir_estimated: z.boolean().optional(),
  is_max_test: z.boolean().optional(),
  completed_at: IsoDateTime.optional(),
});
export type UpdateSetInput = z.infer<typeof UpdateSetInput>;

const PER_SIDE = new Set(['reps_per_side', 'hold_per_side']);
const iso = (v: string) => new Date(v).toISOString();
const bad = (message: string) => new ApiError(400, 'bad_request', message);
const workoutNotFound = (id: string) => new ApiError(404, 'not_found', `workout '${id}' not found; call get_workout_history(from, to) to list workout ids`);
const setNotFound = (id: string) => `set '${id}' not found; call get_workout_history(from, to, format "full") to list set ids`;

/** The measured values a set row carries (side and bookkeeping excluded). */
interface SetValues {
  weight_kg: number | null; added_kg: number | null; assist_kg: number | null; reps: number | null;
  hold_s: number | null; duration_s: number | null; distance_m: number | null;
}

/** null when the values fit the exercise's tracking type; otherwise how to fix them. */
export function trackingError(v: SetValues, exercise: CatalogExercise): string | null {
  const t = exercise.tracking_type;
  switch (t) {
    case 'weight_reps':
      if (v.reps === null) return `${exercise.name} is weight_reps and needs reps (and weight_kg)`;
      if (v.added_kg !== null || v.assist_kg !== null) return `${exercise.name} is weight_reps: put the load in weight_kg, not added_kg/assist_kg`;
      return null;
    case 'bodyweight_reps':
      if (v.reps === null) return `${exercise.name} is bodyweight_reps and needs reps`;
      if (v.weight_kg !== null) return `${exercise.name} is a bodyweight exercise: use added_kg for extra load or assist_kg for band/machine assistance, not weight_kg`;
      if (v.added_kg !== null && v.assist_kg !== null) return `${exercise.name}: pass added_kg or assist_kg, not both`;
      return null;
    case 'reps_per_side':
      return v.reps === null ? `${exercise.name} is reps_per_side and needs reps (per side)` : null;
    case 'hold':
    case 'hold_per_side':
      return v.hold_s === null ? `${exercise.name} is ${t} and needs hold_s` : null;
    case 'duration':
      return v.duration_s === null ? `${exercise.name} is a duration exercise and needs duration_s` : null;
    case 'distance_duration':
      return v.distance_m === null && v.duration_s === null ? `${exercise.name} is distance_duration and needs distance_m or duration_s` : null;
    default:
      return null;
  }
}

function valuesOf(s: Partial<Record<keyof SetValues, number | null | undefined>>): SetValues {
  return {
    weight_kg: s.weight_kg ?? null, added_kg: s.added_kg ?? null, assist_kg: s.assist_kg ?? null, reps: s.reps ?? null,
    hold_s: s.hold_s ?? null, duration_s: s.duration_s ?? null, distance_m: s.distance_m ?? null,
  };
}

/** One input set → one or two rows (per-side "both"). Without explicit completed_at the caller fills it in. */
function expandSet(s: SetInput, exercise: CatalogExercise): Omit<WireRow, 'id' | 'workout_exercise_id' | 'sort'>[] {
  const sides: (string | null)[] = s.side === 'both' || (s.side === undefined && PER_SIDE.has(exercise.tracking_type))
    ? ['left', 'right']
    : [s.side ?? null];
  return sides.map((side) => ({
    type: s.type, side, ...valuesOf(s), rir: s.rir ?? null, rir_estimated: s.rir_estimated ?? false,
    completed_at: s.completed_at ? iso(s.completed_at) : null, is_max_test: s.is_max_test ?? false,
  }));
}

function checkSets(path: string, sets: SetInput[], exercise: CatalogExercise, errors: string[]): void {
  sets.forEach((s, j) => {
    const err = trackingError(valuesOf(s), exercise);
    if (err) errors.push(`${path}.sets[${j}]: ${err}`);
  });
}

async function requirePlan(db: D1Database, userId: string, id: string): Promise<WireRow> {
  const plan = await requireLiveRow(db, userId, 'planned_workouts', id, `planned workout '${id}' not found; call get_planned_workouts(from, to) to list plan ids`);
  const kind = (plan.kind as string | null) ?? 'strength';
  if (kind !== 'strength') {
    throw new ApiError(400, 'bad_request', kind === 'run'
      ? `planned workout '${id}' is a run: runs are not logged as workouts. It is marked done when the user's Apple Health run on that date syncs, or by the user in the app. Omit planned_workout_id.`
      : `planned workout '${id}' is a rest day; omit planned_workout_id`);
  }
  return plan;
}

async function requireRoutine(db: D1Database, userId: string, id: string): Promise<void> {
  await requireLiveRow(db, userId, 'routines', id, `routine '${id}' not found; call list_routines to see routine ids, or omit routine_id`);
}

/** The plan row with status done, or a 409 when it is already done. */
function markPlanDone(plan: WireRow): WireRow {
  if (plan.status === 'done') {
    throw new ApiError(409, 'conflict', `planned workout '${plan.id as string}' is already done; omit planned_workout_id or pick another plan from get_planned_workouts`);
  }
  return { ...plan, status: 'done' };
}

/** Reopens a done plan (status planned) when no live workout other than `exceptWorkoutId` still fulfils it. */
async function reopenPlanWrite(db: D1Database, userId: string, planId: string | null, exceptWorkoutId: string): Promise<SyncedWrite | null> {
  if (!planId) return null;
  const plan = await readSyncedRow(db, userId, 'planned_workouts', planId);
  if (!plan || plan.deleted_at || plan.status !== 'done') return null;
  const others = (await liveRowsWhere(db, userId, 'workouts', 'planned_workout_id', [planId])).filter((w) => w.id !== exceptWorkoutId);
  return others.length > 0 ? null : { table: 'planned_workouts', row: { ...plan, status: 'planned' } };
}

function assertTimes(startedAt: string, endedAt: string, now: number): void {
  if (Date.parse(endedAt) < Date.parse(startedAt)) throw bad(`ended_at (${endedAt}) is before started_at (${startedAt})`);
  if (Date.parse(startedAt) > now + FUTURE_SLACK_MS) {
    throw bad(`started_at (${startedAt}) is in the future; log_workout records sessions already done. Plan future sessions with create_planned_workout`);
  }
}

function assertWithinBatch(rows: number): void {
  if (rows > MAX_SYNCED_WRITES) throw bad(`too many rows in one call (${rows}); log at most ${MAX_SYNCED_WRITES - 10} sets per call and add the rest with add_sets`);
}

// ---------- reads ----------

export interface WorkoutSetView {
  id: string; sort: number; type: string; side: string | null; weight_kg: number | null; added_kg: number | null; assist_kg: number | null;
  reps: number | null; hold_s: number | null; duration_s: number | null; distance_m: number | null; rir: number | null;
  rir_estimated: boolean; is_max_test: boolean; completed_at: string | null;
}
export interface WorkoutView {
  id: string; name: string; started_at: string; ended_at: string | null; source: string; notes: string | null;
  routine_id: string | null; planned_workout_id: string | null; equipment_profile_id: string | null;
  exercises: { workout_exercise_id: string; exercise_id: string; name: string; sort: number; superset: string | null; notes: string | null; sets: WorkoutSetView[] }[];
}

const bySort = (a: WireRow, b: WireRow) => Number(a.sort) - Number(b.sort) || String(a.created_at).localeCompare(String(b.created_at));

function setView(s: WireRow): WorkoutSetView {
  return {
    id: s.id as string, sort: Number(s.sort), type: s.type as string, side: (s.side as string | null) ?? null,
    weight_kg: (s.weight_kg as number | null) ?? null, added_kg: (s.added_kg as number | null) ?? null, assist_kg: (s.assist_kg as number | null) ?? null,
    reps: (s.reps as number | null) ?? null, hold_s: (s.hold_s as number | null) ?? null, duration_s: (s.duration_s as number | null) ?? null,
    distance_m: (s.distance_m as number | null) ?? null, rir: (s.rir as number | null) ?? null, rir_estimated: s.rir_estimated === true,
    is_max_test: s.is_max_test === true, completed_at: (s.completed_at as string | null) ?? null,
  };
}

export async function getWorkoutView(db: D1Database, userId: string, id: string): Promise<WorkoutView> {
  const w = await readSyncedRow(db, userId, 'workouts', id);
  if (!w || w.deleted_at) throw workoutNotFound(id);
  const wexes = (await liveRowsWhere(db, userId, 'workout_exercises', 'workout_id', [id])).sort(bySort);
  const sets = await liveRowsWhere(db, userId, 'sets', 'workout_exercise_id', wexes.map((x) => x.id as string));
  const catalog = await loadCatalog(db, userId);
  return {
    id, name: w.name as string, started_at: w.started_at as string, ended_at: (w.ended_at as string | null) ?? null,
    source: w.source as string, notes: (w.notes as string | null) ?? null, routine_id: (w.routine_id as string | null) ?? null,
    planned_workout_id: (w.planned_workout_id as string | null) ?? null, equipment_profile_id: (w.equipment_profile_id as string | null) ?? null,
    exercises: wexes.map((x) => ({
      workout_exercise_id: x.id as string, exercise_id: x.exercise_id as string,
      name: catalog.get(x.exercise_id as string)?.name ?? (x.exercise_id as string), sort: Number(x.sort),
      superset: (x.superset as string | null) ?? null, notes: (x.notes as string | null) ?? null,
      sets: sets.filter((s) => s.workout_exercise_id === x.id).sort(bySort).map(setView),
    })),
  };
}

// ---------- writes ----------

export async function logWorkout(db: D1Database, userId: string, input: LogWorkoutInput, now: number) {
  const catalog = await loadCatalog(db, userId);
  assertKnownExercises(input.exercises.map((e) => e.exercise_id), catalog);
  const errors: string[] = [];
  input.exercises.forEach((e, i) => checkSets(`exercises[${i}]`, e.sets, catalog.get(e.exercise_id)!, errors));
  if (errors.length > 0) throw bad(errors.join('; '));

  const plan = input.planned_workout_id ? markPlanDone(await requirePlan(db, userId, input.planned_workout_id)) : null;
  const profileId = input.equipment_profile
    ? (await resolveEquipmentProfile(db, userId, input.equipment_profile)).id
    : ((plan?.equipment_profile_id as string | null | undefined) ?? null);
  if (input.routine_id) await requireRoutine(db, userId, input.routine_id);

  const expanded = input.exercises.map((e) => e.sets.flatMap((s) => expandSet(s, catalog.get(e.exercise_id)!)));
  const setCount = expanded.reduce((n, sets) => n + sets.length, 0);
  assertWithinBatch(1 + input.exercises.length + setCount + (plan ? 1 : 0));

  const span = Math.max(MIN_SESSION_MS, setCount * DEFAULT_SET_MS);
  const endedMs = input.ended_at
    ? Date.parse(input.ended_at)
    : input.started_at ? Math.max(Date.parse(input.started_at), Math.min(Date.parse(input.started_at) + span, now)) : now;
  const startedMs = input.started_at ? Date.parse(input.started_at) : endedMs - span;
  const startedAt = new Date(startedMs).toISOString();
  const endedAt = new Date(endedMs).toISOString();
  assertTimes(startedAt, endedAt, now);

  const workoutId = uuidv7(startedMs);
  const writes: SyncedWrite[] = [{
    table: 'workouts',
    row: {
      id: workoutId, name: input.name ?? (plan?.name as string | undefined) ?? 'Workout', started_at: startedAt, ended_at: endedAt,
      routine_id: input.routine_id ?? null, planned_workout_id: plan?.id ?? null, equipment_profile_id: profileId,
      source: CLAUDE_SOURCE, notes: input.notes ?? null, external_ref: null,
    },
  }];
  let k = 0;
  input.exercises.forEach((e, i) => {
    const wexId = uuidv7();
    writes.push({ table: 'workout_exercises', row: { id: wexId, workout_id: workoutId, exercise_id: e.exercise_id, sort: i, superset: e.superset ?? null, notes: e.notes ?? null } });
    expanded[i]!.forEach((s, j) => {
      k++;
      // Spread default completion times evenly through the session, in logged order.
      const completedAt = (s.completed_at as string | null) ?? new Date(startedMs + Math.round(((endedMs - startedMs) * k) / setCount)).toISOString();
      writes.push({ table: 'sets', row: { ...s, id: uuidv7(), workout_exercise_id: wexId, sort: j, completed_at: completedAt } });
    });
  });
  if (plan) writes.push({ table: 'planned_workouts', row: plan });
  await writeSyncedRows(db, userId, writes);

  return {
    workout: await getWorkoutView(db, userId, workoutId),
    ...(plan ? { planned_workout: { id: plan.id, status: 'done' } } : {}),
  };
}

export async function updateWorkout(db: D1Database, userId: string, input: UpdateWorkoutInput, now: number) {
  const current = await readSyncedRow(db, userId, 'workouts', input.id);
  if (!current || current.deleted_at) throw workoutNotFound(input.id);
  const startedAt = input.started_at ? iso(input.started_at) : (current.started_at as string);
  const endedAt = input.ended_at ? iso(input.ended_at) : ((current.ended_at as string | null) ?? null);
  if (endedAt !== null) assertTimes(startedAt, endedAt, now);

  let profileId = (current.equipment_profile_id as string | null) ?? null;
  if (input.equipment_profile === null) profileId = null;
  else if (input.equipment_profile !== undefined) profileId = (await resolveEquipmentProfile(db, userId, input.equipment_profile)).id;

  const writes: SyncedWrite[] = [];
  const oldPlanId = (current.planned_workout_id as string | null) ?? null;
  let planId = oldPlanId;
  if (input.planned_workout_id !== undefined && input.planned_workout_id !== oldPlanId) {
    planId = input.planned_workout_id;
    if (planId !== null) writes.push({ table: 'planned_workouts', row: markPlanDone(await requirePlan(db, userId, planId)) });
    const reopen = await reopenPlanWrite(db, userId, oldPlanId, input.id);
    if (reopen) writes.push(reopen);
  }
  writes.unshift({
    table: 'workouts',
    row: {
      ...current, name: input.name ?? current.name, started_at: startedAt, ended_at: endedAt,
      notes: input.notes === undefined ? current.notes : input.notes, equipment_profile_id: profileId, planned_workout_id: planId,
    },
  });
  await writeSyncedRows(db, userId, writes);
  return { workout: await getWorkoutView(db, userId, input.id) };
}

export async function deleteWorkout(db: D1Database, userId: string, id: string) {
  const current = await readSyncedRow(db, userId, 'workouts', id);
  if (!current || current.deleted_at) throw workoutNotFound(id);
  const wexes = await liveRowsWhere(db, userId, 'workout_exercises', 'workout_id', [id]);
  const sets = await liveRowsWhere(db, userId, 'sets', 'workout_exercise_id', wexes.map((x) => x.id as string));
  const at = new Date().toISOString();
  const planId = (current.planned_workout_id as string | null) ?? null;
  const reopen = await reopenPlanWrite(db, userId, planId, id);
  const writes: SyncedWrite[] = [
    ...sets.map((row) => ({ table: 'sets', row: { ...row, deleted_at: at } })),
    ...wexes.map((row) => ({ table: 'workout_exercises', row: { ...row, deleted_at: at } })),
    { table: 'workouts', row: { ...current, deleted_at: at } },
    ...(reopen ? [reopen] : []),
  ];
  // Large workouts are tombstoned children-first over several batches; the workout row goes last.
  for (let i = 0; i < writes.length; i += MAX_SYNCED_WRITES) await writeSyncedRows(db, userId, writes.slice(i, i + MAX_SYNCED_WRITES));
  return { deleted: { workouts: 1, workout_exercises: wexes.length, sets: sets.length }, planned_workout_reopened: reopen ? planId : null };
}

export async function addSets(db: D1Database, userId: string, input: AddSetsInput, now: number) {
  const workout = await readSyncedRow(db, userId, 'workouts', input.workout_id);
  if (!workout || workout.deleted_at) throw workoutNotFound(input.workout_id);
  if (!input.exercise_id && !input.workout_exercise_id) throw bad('pass exercise_id or workout_exercise_id');
  const catalog = await loadCatalog(db, userId);
  const wexes = (await liveRowsWhere(db, userId, 'workout_exercises', 'workout_id', [input.workout_id])).sort(bySort);

  const writes: SyncedWrite[] = [];
  let wex: WireRow | undefined;
  if (input.workout_exercise_id) {
    wex = wexes.find((x) => x.id === input.workout_exercise_id);
    if (!wex) {
      throw new ApiError(404, 'not_found', `workout exercise '${input.workout_exercise_id}' is not in workout '${input.workout_id}'; call get_workout_history for its workout_exercise_id values, or pass exercise_id`);
    }
  } else {
    const exercise = requireExercise(input.exercise_id!, catalog);
    wex = wexes.filter((x) => x.exercise_id === exercise.id).at(-1);
    if (!wex) {
      wex = { id: uuidv7(), workout_id: input.workout_id, exercise_id: exercise.id, sort: wexes.length ? Number(wexes.at(-1)!.sort) + 1 : 0, superset: null, notes: null };
      writes.push({ table: 'workout_exercises', row: wex });
    }
  }
  const exercise = catalog.get(wex.exercise_id as string);
  if (!exercise) throw bad(`exercise '${wex.exercise_id as string}' of this workout no longer exists; add the sets to another exercise`);
  const errors: string[] = [];
  checkSets('input', input.sets, exercise, errors);
  if (errors.length > 0) throw bad(errors.join('; '));

  const existing = await liveRowsWhere(db, userId, 'sets', 'workout_exercise_id', [wex.id as string]);
  let sort = existing.reduce((m, s) => Math.max(m, Number(s.sort)), -1) + 1;
  const defaultAt = (workout.ended_at as string | null) ?? new Date(now).toISOString();
  const rows = input.sets.flatMap((s) => expandSet(s, exercise));
  assertWithinBatch(rows.length + writes.length);
  const ids: string[] = [];
  for (const s of rows) {
    const id = uuidv7();
    ids.push(id);
    writes.push({ table: 'sets', row: { ...s, id, workout_exercise_id: wex.id, sort: sort++, completed_at: (s.completed_at as string | null) ?? defaultAt } });
  }
  await writeSyncedRows(db, userId, writes);
  return { workout: await getWorkoutView(db, userId, input.workout_id), added_set_ids: ids };
}

/** The set, its workout exercise and its workout, all live and owned by the user. */
async function requireSetChain(db: D1Database, userId: string, setId: string) {
  const set = await requireLiveRow(db, userId, 'sets', setId, setNotFound(setId));
  const wex = await readSyncedRow(db, userId, 'workout_exercises', set.workout_exercise_id as string);
  const workout = wex && !wex.deleted_at ? await readSyncedRow(db, userId, 'workouts', wex.workout_id as string) : null;
  if (!wex || wex.deleted_at || !workout || workout.deleted_at) throw new ApiError(404, 'not_found', setNotFound(setId));
  return { set, wex, workout };
}

export async function updateSet(db: D1Database, userId: string, input: UpdateSetInput) {
  const { set, wex } = await requireSetChain(db, userId, input.set_id);
  const { set_id: _id, completed_at, ...changes } = input;
  const next: WireRow = { ...set };
  for (const [k, v] of Object.entries(changes)) if (v !== undefined) next[k] = v;
  if (completed_at) next.completed_at = iso(completed_at);
  const exercise = (await loadCatalog(db, userId)).get(wex.exercise_id as string);
  if (exercise) {
    const err = trackingError(valuesOf(next as Partial<SetValues>), exercise);
    if (err) throw bad(err);
  }
  const [written] = await writeSyncedRows(db, userId, [{ table: 'sets', row: next }]);
  return { set: setView(written!), workout_id: wex.workout_id };
}

export async function deleteSet(db: D1Database, userId: string, setId: string) {
  const { set, wex } = await requireSetChain(db, userId, setId);
  const at = new Date().toISOString();
  const remaining = (await liveRowsWhere(db, userId, 'sets', 'workout_exercise_id', [wex.id as string])).filter((s) => s.id !== setId);
  const writes: SyncedWrite[] = [{ table: 'sets', row: { ...set, deleted_at: at } }];
  if (remaining.length === 0) writes.push({ table: 'workout_exercises', row: { ...wex, deleted_at: at } });
  await writeSyncedRows(db, userId, writes);
  return { deleted: setId, workout_id: wex.workout_id, workout_exercise_deleted: remaining.length === 0 };
}
