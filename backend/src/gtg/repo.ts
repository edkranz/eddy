// M8: D1 reads for grease-the-groove programs and sets, and the engine's GTG inputs.
import { loadSlotTimes, NO_SLOT_TIMES, slotTimeFor } from '../coach/schedule';
import type { GtgScheduleMode } from '../engine/gtg-schedule';
import type { EngineGtgProgram, EngineGtgSet, EnginePlannedSession } from '../engine/types';
import { parseJsonColumn } from '../lib/json';
import { addDays, isHhMm, localDateOf, planStartEpoch } from '../lib/zoned';
import { TemplateDoc } from '../shared/template-doc';

export interface GtgProgramRow {
  id: string; exercise_id: string; reps_per_set: number; window_start: string; window_end: string;
  interval_min: number; weekdays: number[]; active: boolean; current_max: number | null;
  max_tested_at: string | null;
  /** Notifications §9.4: ISO instant a manual pause ends; prompts before it are skipped. */
  paused_until: string | null;
  /** Notifications §9.8: 'rest' (next prompt one interval after the last answer) or 'fit_window'. */
  schedule_mode: GtgScheduleMode;
  /** fit_window never spaces prompts closer than this many minutes (or the interval, if shorter). */
  min_spacing_min: number;
  /** Days between max tests, 7..60 (spec §6). */
  max_test_interval_days: number;
  created_at: string; updated_at: string; deleted_at: string | null;
}
export interface GtgSetRow {
  id: string; program_id: string; exercise_id: string; reps: number; status: 'done' | 'skipped'; at: string;
}
export interface MaxTestRow { exercise_id: string; reps: number; at: string }

interface RawProgram extends Omit<GtgProgramRow, 'weekdays' | 'active' | 'schedule_mode'> { weekdays: string; active: number; schedule_mode: string }

const PROGRAM_COLUMNS = `id, exercise_id, reps_per_set, window_start, window_end, interval_min, weekdays, active,
  current_max, max_tested_at, paused_until, schedule_mode, min_spacing_min, max_test_interval_days, created_at, updated_at,
  deleted_at`;
const DAY_MS = 86_400_000;

/** A malformed weekdays column reads as "no days" (the program then never prompts) instead of failing the request. */
function parseWeekdays(raw: string): number[] {
  try {
    const v = parseJsonColumn<unknown>(raw);
    return Array.isArray(v) ? v.filter((d): d is number => Number.isInteger(d) && d >= 1 && d <= 7) : [];
  } catch {
    return [];
  }
}

function toProgramRow(r: RawProgram): GtgProgramRow {
  return {
    ...r, weekdays: parseWeekdays(r.weekdays), active: r.active === 1,
    schedule_mode: r.schedule_mode === 'fit_window' ? 'fit_window' : 'rest',
  };
}

export function toEngineProgram(r: GtgProgramRow): EngineGtgProgram {
  const pausedUntil = r.paused_until ? Date.parse(r.paused_until) : NaN;
  const maxTestedAt = r.max_tested_at ? Date.parse(r.max_tested_at) : NaN;
  return {
    id: r.id, exerciseId: r.exercise_id, repsPerSet: r.reps_per_set, windowStart: r.window_start,
    windowEnd: r.window_end, intervalMin: r.interval_min, weekdays: r.weekdays, active: r.active,
    pausedUntil: Number.isFinite(pausedUntil) ? pausedUntil : null,
    scheduleMode: r.schedule_mode, minSpacingMin: r.min_spacing_min,
    currentMax: r.current_max, maxTestedAt: Number.isFinite(maxTestedAt) ? maxTestedAt : null,
    maxTestIntervalDays: r.max_test_interval_days,
  };
}

/** null for a row whose `at` does not parse (a bad row must not break the engine). */
export function toEngineGtgSet(r: GtgSetRow): EngineGtgSet | null {
  const at = Date.parse(r.at);
  if (!Number.isFinite(at)) return null;
  return {
    id: r.id, at, programId: r.program_id, exerciseId: r.exercise_id, reps: r.reps,
    status: r.status === 'done' ? 'done' : 'skipped',
  };
}

/** Non-deleted programs (active or paused), oldest first. */
export async function listGtgPrograms(db: D1Database, userId: string): Promise<GtgProgramRow[]> {
  const { results } = await db
    .prepare(`SELECT ${PROGRAM_COLUMNS} FROM gtg_programs WHERE user_id = ?1 AND deleted_at IS NULL ORDER BY created_at, id`)
    .bind(userId).all<RawProgram>();
  return results.map(toProgramRow);
}

export async function getGtgProgram(db: D1Database, userId: string, id: string): Promise<GtgProgramRow | null> {
  const row = await db
    .prepare(`SELECT ${PROGRAM_COLUMNS} FROM gtg_programs WHERE user_id = ?1 AND id = ?2 AND deleted_at IS NULL`)
    .bind(userId, id).first<RawProgram>();
  return row ? toProgramRow(row) : null;
}

export async function listGtgSets(db: D1Database, userId: string, sinceIso: string): Promise<GtgSetRow[]> {
  const { results } = await db
    .prepare(`SELECT id, program_id, exercise_id, reps, status, at FROM gtg_sets
              WHERE user_id = ?1 AND deleted_at IS NULL AND at >= ?2 ORDER BY at`)
    .bind(userId, sinceIso).all<GtgSetRow>();
  return results;
}

/** Sets logged with is_max_test in any non-deleted workout, newest first. */
export async function listMaxTests(db: D1Database, userId: string): Promise<MaxTestRow[]> {
  const { results } = await db
    .prepare(`SELECT we.exercise_id AS exercise_id, s.reps AS reps, COALESCE(s.completed_at, w.started_at) AS at
              FROM sets s
              JOIN workout_exercises we ON we.id = s.workout_exercise_id AND we.user_id = s.user_id
              JOIN workouts w ON w.id = we.workout_id AND w.user_id = s.user_id
              WHERE s.user_id = ?1 AND s.is_max_test = 1 AND s.reps IS NOT NULL
                AND s.deleted_at IS NULL AND we.deleted_at IS NULL AND w.deleted_at IS NULL
              ORDER BY at DESC`)
    .bind(userId).all<MaxTestRow>();
  return results;
}

/**
 * Planned strength sessions (runs never hold GTG prompts) in the next 2 local days, each at its own start_time (notifications §6.5),
 * else at the weekly schedule's strength time for its weekday (#34 - Training time per weekday), else at `preferredTime`.
 * The schedule is only read when a session has no start_time.
 */
async function listUpcomingPlannedSessions(
  db: D1Database, userId: string, now: number, tz: string, preferredTime: string,
): Promise<EnginePlannedSession[]> {
  const today = localDateOf(now, tz);
  const { results } = await db
    .prepare(`SELECT id, date, start_time, doc FROM planned_workouts
              WHERE user_id = ?1 AND deleted_at IS NULL AND status = 'planned' AND kind = 'strength' AND date >= ?2 AND date <= ?3`)
    .bind(userId, today, addDays(today, 2)).all<{ id: string; date: string; start_time: string | null; doc: string }>();
  const needsFallback = results.some((r) => !(r.start_time && isHhMm(r.start_time)));
  const slots = needsFallback ? await loadSlotTimes(db, userId) : NO_SLOT_TIMES;
  const out: EnginePlannedSession[] = [];
  for (const r of results) {
    let raw: unknown = null;
    try {
      raw = parseJsonColumn<unknown>(r.doc);
    } catch {
      continue;
    }
    const parsed = TemplateDoc.safeParse(raw);
    if (!parsed.success) continue;
    const at = planStartEpoch(r.date, r.start_time && isHhMm(r.start_time) ? r.start_time : (slotTimeFor(slots, r.date, 'strength') ?? preferredTime), tz);
    const mainExerciseIds = parsed.data.blocks
      .filter((b) => b.kind === 'main')
      .flatMap((b) => b.items.filter((i) => i.sets.some((s) => s.type !== 'warmup')).map((i) => i.exercise_id));
    out.push({ id: r.id, at, mainExerciseIds });
  }
  return out;
}

/**
 * Everything the engine needs for GTG: programs (with current_max for the RIR estimate), 22 days of sets, and planned
 * sessions in the next 2 local days. 22 days covers the 21-day recovery window plus, for sets in the 7-day volume
 * window, the 14-day max look-back (engine/gtg.ts GTG_MAX_WINDOW_MS); widen both together.
 */
export async function loadGtgEngineData(
  db: D1Database, userId: string, now: number, tz: string, preferredTime: string,
): Promise<{ programs: EngineGtgProgram[]; sets: EngineGtgSet[]; plannedSessions: EnginePlannedSession[] }> {
  const [programs, sets, plannedSessions] = await Promise.all([
    listGtgPrograms(db, userId),
    listGtgSets(db, userId, new Date(now - 22 * DAY_MS).toISOString()),
    listUpcomingPlannedSessions(db, userId, now, tz, preferredTime),
  ]);
  return {
    programs: programs.map(toEngineProgram),
    sets: sets.map(toEngineGtgSet).filter((s): s is EngineGtgSet => s !== null),
    plannedSessions,
  };
}
