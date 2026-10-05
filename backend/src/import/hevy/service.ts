import { refreshDuplicatesInRange } from '../../activities/dedupe';
import { reserveSeqStatement, SEQ_FROM_COUNTER } from '../../db/seq';
import { liveRowsWhere, MAX_SYNCED_WRITES, writeSyncedRows, type SyncedWrite, type WireRow } from '../../db/server-write';
import { loadExercises, type ExerciseRow } from '../../exercises/repo';
import { gunzipBase64, gzipBase64 } from '../../lib/compress';
import { badRequest, notFoundError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { nowIso } from '../../lib/time';
import { matchHevyNames, type Suggestion } from './match';
import { parseHevyCsv, type HevyExercise, type HevySet, type HevyWorkout } from './parse';

export const JOB_TTL_MS = 24 * 3600 * 1000;
const DEFAULT_TZ = 'Australia/Sydney';
/** Max statements per D1 batch. Whole workouts are never split across batches. */
const BATCH_STATEMENTS = 200;

interface ImportPayload {
  v: 1;
  workouts: HevyWorkout[];
  /** hevy_name → exercise_id for names the matcher resolved on its own. */
  matches: Record<string, string>;
}

export interface PreviewResult {
  import_id: string;
  workouts: number;
  sets: number;
  unmatched: { hevy_name: string; suggestions: Suggestion[] }[];
}

export interface CommitResult {
  imported_workouts: number;
  /** Workouts already imported (same external_ref) whose exercise mapping was unchanged. */
  skipped_duplicates: number;
  /** Already-imported workouts whose exercises were re-mapped to the current matches. */
  updated_workouts: number;
  /** workout_exercises rows whose exercise_id changed. */
  remapped_exercises: number;
}

/** Set columns that come from the Hevy data, rewritten when a remap changes the tracking type. */
const SET_VALUE_COLUMNS = ['type', 'weight_kg', 'added_kg', 'assist_kg', 'reps', 'hold_s', 'duration_s', 'distance_m', 'rir', 'rir_estimated'] as const;

/** Dedupe key per spec §10: start time + title. */
export function externalRef(w: HevyWorkout): string {
  return `hevy:${w.start_time}|${w.title}`;
}

/** RIR = 10 − RPE, clamped to the 0–5 scale; a missing RPE means RIR 2, flagged as estimated. */
export function rirFromRpe(rpe: number | null): { rir: number; rir_estimated: 0 | 1 } {
  if (rpe === null) return { rir: 2, rir_estimated: 1 };
  return { rir: Math.min(5, Math.max(0, Math.round(10 - rpe))), rir_estimated: 0 };
}

/** Maps one Hevy set onto our set columns, using the matched exercise's tracking type. */
export function convertSet(s: HevySet, exercise: Pick<ExerciseRow, 'tracking_type'>, hevyName: string): Record<string, unknown> {
  const out: Record<string, unknown> = {
    type: s.type,
    weight_kg: null,
    added_kg: null,
    assist_kg: null,
    reps: s.reps,
    hold_s: null,
    duration_s: s.duration_s,
    distance_m: s.distance_m,
  };
  switch (exercise.tracking_type) {
    case 'bodyweight_reps':
    case 'reps_per_side':
      if (/assist/i.test(hevyName)) out.assist_kg = s.weight_kg;
      else out.added_kg = s.weight_kg;
      break;
    case 'hold':
    case 'hold_per_side':
      out.hold_s = s.duration_s;
      out.duration_s = null;
      out.added_kg = s.weight_kg;
      break;
    default:
      out.weight_kg = s.weight_kg;
  }
  if (exercise.tracking_type === 'duration' || exercise.tracking_type === 'distance_duration') {
    // Effort is not rated for cardio; RIR would be meaningless.
    out.rir = null;
    out.rir_estimated = 0;
  } else Object.assign(out, rirFromRpe(s.rpe));
  return out;
}

async function userTimezone(db: D1Database, userId: string): Promise<string> {
  const row = await db.prepare(`SELECT timezone FROM user_settings WHERE id = ?`).bind(userId).first<{ timezone: string }>();
  return row?.timezone ?? DEFAULT_TZ;
}

async function userMap(db: D1Database, userId: string): Promise<Map<string, string>> {
  const { results } = await db
    .prepare(`SELECT hevy_name, exercise_id FROM hevy_exercise_map WHERE user_id = ?`)
    .bind(userId)
    .all<{ hevy_name: string; exercise_id: string }>();
  return new Map(results.map((r) => [r.hevy_name, r.exercise_id]));
}

function distinctNames(workouts: HevyWorkout[]): string[] {
  return [...new Set(workouts.flatMap((w) => w.exercises.map((e) => e.hevy_name)))];
}

export async function previewHevyImport(db: D1Database, userId: string, csv: string): Promise<PreviewResult> {
  await db.prepare(`DELETE FROM import_jobs WHERE created_at < ?`).bind(new Date(Date.now() - JOB_TTL_MS).toISOString()).run();
  const workouts = parseHevyCsv(csv, await userTimezone(db, userId));
  if (workouts.length === 0) throw badRequest('CSV contains no workouts');

  const results = matchHevyNames(distinctNames(workouts), await loadExercises(db, userId), await userMap(db, userId));
  const matches: Record<string, string> = {};
  for (const r of results) if (r.exercise_id) matches[r.hevy_name] = r.exercise_id;

  const importId = uuidv7();
  const payload: ImportPayload = { v: 1, workouts, matches };
  await db
    .prepare(`INSERT INTO import_jobs (id, user_id, payload, created_at) VALUES (?, ?, ?, ?)`)
    .bind(importId, userId, await gzipBase64(JSON.stringify(payload)), nowIso())
    .run();

  return {
    import_id: importId,
    workouts: workouts.length,
    sets: workouts.reduce((n, w) => n + w.exercises.reduce((m, e) => m + e.sets.length, 0), 0),
    unmatched: results.filter((r) => r.exercise_id === null).map((r) => ({ hevy_name: r.hevy_name, suggestions: r.suggestions })),
  };
}

function workoutStatements(
  db: D1Database,
  userId: string,
  w: HevyWorkout,
  resolve: (e: HevyExercise) => ExerciseRow,
  now: string,
  nextSeq: () => number,
): D1PreparedStatement[] {
  // nextSeq() yields the row's distance from the end of its batch; SEQ_FROM_COUNTER turns it into server_seq.
  const stmts: D1PreparedStatement[] = [];
  const workoutId = uuidv7(Date.parse(w.start_time));
  // Hevy has no per-set times, so a missing end_time falls back to start_time. An imported workout must
  // never have ended_at = NULL: iOS would treat it as the open live workout.
  stmts.push(
    db
      .prepare(
        `INSERT INTO workouts (id, name, started_at, ended_at, source, notes, external_ref, user_id, created_at, updated_at, server_seq)
         VALUES (?, ?, ?, ?, 'hevy_import', ?, ?, ?, ?, ?, ${SEQ_FROM_COUNTER})`,
      )
      .bind(workoutId, w.title, w.start_time, w.end_time ?? w.start_time, w.description, externalRef(w), userId, now, now, userId, nextSeq()),
  );
  w.exercises.forEach((hx, i) => {
    const exercise = resolve(hx);
    const wexId = uuidv7();
    stmts.push(
      db
        .prepare(
          `INSERT INTO workout_exercises (id, workout_id, exercise_id, sort, superset, notes, user_id, created_at, updated_at, server_seq)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ${SEQ_FROM_COUNTER})`,
        )
        .bind(wexId, workoutId, exercise.id, i, hx.superset_id === null ? null : `hevy-${hx.superset_id}`, hx.notes, userId, now, now, userId, nextSeq()),
    );
    hx.sets.forEach((s, j) => {
      const v = convertSet(s, exercise, hx.hevy_name);
      stmts.push(
        db
          .prepare(
            `INSERT INTO sets (id, workout_exercise_id, sort, type, weight_kg, added_kg, assist_kg, reps, hold_s, duration_s,
                               distance_m, rir, rir_estimated, user_id, created_at, updated_at, server_seq)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ${SEQ_FROM_COUNTER})`,
          )
          .bind(
            uuidv7(), wexId, j, v.type, v.weight_kg, v.added_kg, v.assist_kg, v.reps, v.hold_s, v.duration_s,
            v.distance_m, v.rir, v.rir_estimated, userId, now, now, userId, nextSeq(),
          ),
      );
    });
  });
  return stmts;
}

export async function commitHevyImport(
  db: D1Database,
  userId: string,
  importId: string,
  mappings: Record<string, string>,
): Promise<CommitResult> {
  const job = await db
    .prepare(`SELECT payload FROM import_jobs WHERE id = ? AND user_id = ? AND created_at >= ?`)
    .bind(importId, userId, new Date(Date.now() - JOB_TTL_MS).toISOString())
    .first<{ payload: string }>();
  if (!job) throw notFoundError(`Import '${importId}' not found or expired`);
  const payload = JSON.parse(await gunzipBase64(job.payload)) as ImportPayload;

  const exercises = new Map((await loadExercises(db, userId)).map((e) => [e.id, e]));
  const unknown = Object.values(mappings).filter((id) => !exercises.has(id));
  if (unknown.length > 0) throw badRequest('Mappings reference unknown exercises', { unknown_exercise_ids: [...new Set(unknown)] });
  const resolved: Record<string, string> = { ...payload.matches, ...mappings };
  const missing = distinctNames(payload.workouts).filter((n) => !resolved[n] || !exercises.has(resolved[n]!));
  if (missing.length > 0) throw badRequest('Some Hevy exercises are not mapped', { missing });

  const mapEntries = Object.entries(mappings);
  if (mapEntries.length > 0) {
    await db.batch(
      mapEntries.map(([name, id]) =>
        db.prepare(`INSERT OR REPLACE INTO hevy_exercise_map (user_id, hevy_name, exercise_id) VALUES (?, ?, ?)`).bind(userId, name, id),
      ),
    );
  }

  const { results } = await db
    .prepare(`SELECT id, external_ref, deleted_at FROM workouts WHERE user_id = ? AND external_ref LIKE 'hevy:%'`)
    .bind(userId)
    .all<{ id: string; external_ref: string; deleted_at: string | null }>();
  const existing = new Map(results.map((r) => [r.external_ref, r]));
  const seen = new Set<string>();
  const fresh: HevyWorkout[] = [];
  const reimported: { workout: HevyWorkout; id: string }[] = [];
  let duplicates = 0;
  for (const w of payload.workouts) {
    const ref = externalRef(w);
    const row = existing.get(ref);
    if (seen.has(ref)) duplicates++;
    else if (row) {
      duplicates++;
      if (!row.deleted_at) reimported.push({ workout: w, id: row.id });
    } else fresh.push(w);
    seen.add(ref);
  }
  const remap = await remapImported(db, userId, reimported, resolved, exercises);

  if (fresh.length > 0) {
    const now = nowIso();
    const resolve = (e: HevyExercise) => exercises.get(resolved[e.hevy_name]!)!;
    const rowsIn = (w: HevyWorkout) => 1 + w.exercises.reduce((m, e) => m + 1 + e.sets.length, 0);
    // Group whole workouts into batches, then reserve each batch's seqs inside that batch's transaction
    // (see db/seq.ts) so a concurrent pull can never skip rows from a batch that commits later.
    const groups: HevyWorkout[][] = [];
    let group: HevyWorkout[] = [];
    let groupRows = 0;
    for (const w of fresh) {
      const rows = rowsIn(w);
      if (group.length > 0 && groupRows + rows > BATCH_STATEMENTS) {
        groups.push(group);
        group = [];
        groupRows = 0;
      }
      group.push(w);
      groupRows += rows;
    }
    groups.push(group);
    for (const g of groups) {
      const n = g.reduce((sum, w) => sum + rowsIn(w), 0);
      let i = 0;
      const nextSeq = () => n - 1 - i++;
      const writes = g.flatMap((w) => workoutStatements(db, userId, w, resolve, now, nextSeq));
      await db.batch([reserveSeqStatement(db, userId, n), ...writes]);
    }
    // v1.1 §2: Hevy also writes its sessions to Apple Health; hide those copies now that the sessions are logged.
    const starts = fresh.map((w) => Date.parse(w.start_time)).filter(Number.isFinite);
    const ends = fresh.map((w) => Date.parse(w.end_time ?? w.start_time)).filter(Number.isFinite);
    if (starts.length > 0) await refreshDuplicatesInRange(db, userId, Math.min(...starts), Math.max(...ends, ...starts));
  }

  await db.prepare(`DELETE FROM import_jobs WHERE id = ?`).bind(importId).run();
  return {
    imported_workouts: fresh.length,
    skipped_duplicates: duplicates - remap.updatedWorkouts,
    updated_workouts: remap.updatedWorkouts,
    remapped_exercises: remap.remappedExercises,
  };
}

/**
 * Re-import of workouts that already exist: point each workout_exercise at the exercise the current mapping
 * resolves to, through the synced-write path so the app pulls the change. Hevy exercise i was imported at sort i,
 * so a workout is only touched while its live exercises are still exactly sorts 0..n-1 (not edited in the app).
 * When the tracking type changes (e.g. a dip machine → bodyweight dip), the Hevy sets are converted again.
 */
async function remapImported(
  db: D1Database,
  userId: string,
  reimported: { workout: HevyWorkout; id: string }[],
  resolved: Record<string, string>,
  exercises: Map<string, ExerciseRow>,
): Promise<{ updatedWorkouts: number; remappedExercises: number }> {
  if (reimported.length === 0) return { updatedWorkouts: 0, remappedExercises: 0 };
  const wexRows = await liveRowsWhere(db, userId, 'workout_exercises', 'workout_id', reimported.map((r) => r.id));
  const byWorkout = new Map<string, WireRow[]>();
  for (const row of wexRows) {
    const list = byWorkout.get(row.workout_id as string) ?? [];
    list.push(row);
    byWorkout.set(row.workout_id as string, list);
  }

  const writes: SyncedWrite[] = [];
  const retracked: { wexId: string; hevy: HevyExercise; exercise: ExerciseRow }[] = [];
  let updatedWorkouts = 0;
  for (const { workout, id } of reimported) {
    const rows = (byWorkout.get(id) ?? []).sort((a, b) => (a.sort as number) - (b.sort as number));
    if (rows.length !== workout.exercises.length || rows.some((r, i) => r.sort !== i)) continue;
    let changed = false;
    workout.exercises.forEach((hx, i) => {
      const row = rows[i]!;
      const target = exercises.get(resolved[hx.hevy_name]!)!;
      if (row.exercise_id === target.id) return;
      changed = true;
      writes.push({ table: 'workout_exercises', row: { ...row, exercise_id: target.id } });
      if (exercises.get(row.exercise_id as string)?.tracking_type !== target.tracking_type) {
        retracked.push({ wexId: row.id as string, hevy: hx, exercise: target });
      }
    });
    if (changed) updatedWorkouts++;
  }
  const remappedExercises = writes.length;

  if (retracked.length > 0) {
    const sets = await liveRowsWhere(db, userId, 'sets', 'workout_exercise_id', retracked.map((r) => r.wexId));
    for (const { wexId, hevy, exercise } of retracked) {
      for (const set of sets.filter((s) => s.workout_exercise_id === wexId)) {
        const source = hevy.sets[set.sort as number];
        if (!source) continue;
        const v = convertSet(source, exercise, hevy.hevy_name);
        // Wire rows carry rir_estimated as a boolean.
        const want = (c: (typeof SET_VALUE_COLUMNS)[number]) => (c === 'rir_estimated' ? Boolean(v[c]) : (v[c] ?? null));
        if (SET_VALUE_COLUMNS.every((c) => (set[c] ?? null) === want(c))) continue;
        const row: WireRow = { ...set };
        for (const c of SET_VALUE_COLUMNS) row[c] = want(c);
        writes.push({ table: 'sets', row });
      }
    }
  }
  for (let i = 0; i < writes.length; i += MAX_SYNCED_WRITES) await writeSyncedRows(db, userId, writes.slice(i, i + MAX_SYNCED_WRITES));
  return { updatedWorkouts, remappedExercises };
}
