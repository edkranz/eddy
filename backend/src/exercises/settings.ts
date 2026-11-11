import { z } from 'zod';
import { liveRowsWhere, writeSyncedRow, type WireRow } from '../db/server-write';
import { decodeRow, SYNC_TABLES } from '../db/sync-tables';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import {
  athleteNoteIsNew, EXERCISE_MAX_TEST_INTERVAL, EXERCISE_SETTINGS_REASON_MAX, ExerciseSettingsRow, SUPPRESSIBLE_CODES,
  type ExerciseSettings, type SuppressibleCode,
} from '../shared/exercise-settings';

/**
 * Per-exercise settings (#38 - Per-exercise rules, #39 - Exercise preferences): the athlete's rules for one exercise as
 * data. Rows sync to the phone, so every write goes through `writeSyncedRow`.
 */

const TABLE = 'user_exercise_settings';

/** What the MCP tool takes: an omitted field keeps the stored value, null clears it. */
export const SetExerciseSettingsInput = z.object({
  exercise_id: z.string().min(1).max(200).describe('Catalogue exercise id, or the id of one of the athlete\'s custom exercises'),
  reps_min: z.number().int().min(1).max(100).nullable().optional().describe('Bottom of the rep range for double progression (null clears)'),
  reps_max: z.number().int().min(1).max(100).nullable().optional().describe('Top of the rep range; reps_min must not exceed it (null clears)'),
  load_increment_kg: z.number().positive().max(100).nullable().optional().describe('Smallest load step in kg for this exercise (null clears)'),
  ignore_next_target: z.boolean().optional().describe('true: the app and the engine stop showing a next target for this exercise. Needs the athlete\'s confirmation and a reason'),
  suppress_warnings: z.array(z.enum(SUPPRESSIBLE_CODES)).max(SUPPRESSIBLE_CODES.length).optional()
    .describe(`Warning codes to switch off for this exercise (replaces the stored list; [] clears). Only: ${SUPPRESSIBLE_CODES.join(', ')}. Needs the athlete's confirmation and a reason`),
  preference: z.enum(['avoid', 'prefer']).nullable().optional().describe('avoid: do not plan it (a plan that includes it gets a warning). prefer: favour it when choosing (null clears)'),
  max_test_interval_days: z.number().int().min(EXERCISE_MAX_TEST_INTERVAL.min).max(EXERCISE_MAX_TEST_INTERVAL.max).nullable().optional()
    .describe(`Days between max tests of this exercise (${EXERCISE_MAX_TEST_INTERVAL.min}-${EXERCISE_MAX_TEST_INTERVAL.max}; null = no reminder)`),
  reason: z.string().max(EXERCISE_SETTINGS_REASON_MAX).nullable().optional()
    .describe(`Why (at most ${EXERCISE_SETTINGS_REASON_MAX} characters). Required when turning on ignore_next_target or adding a suppress code (the athlete's confirmation and why); an earlier reason is not reused.`),
  acknowledge_athlete_note: z.boolean().optional().describe("true: mark the athlete's standing form note as read (it stops being reported as new until they edit it)"),
  clear_athlete_note: z.boolean().optional().describe("true: remove the athlete's standing form note, once it no longer applies (for example they now do the exercise strictly)"),
});
export type SetExerciseSettingsInput = z.infer<typeof SetExerciseSettingsInput>;

const FIELDS = [
  'reps_min', 'reps_max', 'load_increment_kg', 'ignore_next_target', 'suppress_warnings', 'preference', 'max_test_interval_days', 'reason',
] as const;

function toSettings(row: WireRow): ExerciseSettings {
  return {
    exerciseId: row.exercise_id as string,
    repsMin: (row.reps_min as number | null) ?? null,
    repsMax: (row.reps_max as number | null) ?? null,
    loadIncrementKg: (row.load_increment_kg as number | null) ?? null,
    ignoreNextTarget: row.ignore_next_target === true || row.ignore_next_target === 1,
    suppressWarnings: Array.isArray(row.suppress_warnings) ? (row.suppress_warnings as SuppressibleCode[]) : [],
    preference: (row.preference as 'avoid' | 'prefer' | null) ?? null,
    maxTestIntervalDays: (row.max_test_interval_days as number | null) ?? null,
    reason: (row.reason as string | null) ?? null,
    athleteNote: (row.athlete_note as string | null) ?? null,
    athleteNoteAt: (row.athlete_note_at as string | null) ?? null,
    athleteNoteAckAt: (row.athlete_note_ack_at as string | null) ?? null,
  };
}

/** The wire (snake_case) form of the settings, as the MCP tools return them. */
export function exerciseSettingsToWire(s: ExerciseSettings) {
  return {
    exercise_id: s.exerciseId, reps_min: s.repsMin, reps_max: s.repsMax, load_increment_kg: s.loadIncrementKg,
    ignore_next_target: s.ignoreNextTarget, suppress_warnings: s.suppressWarnings, preference: s.preference,
    max_test_interval_days: s.maxTestIntervalDays, reason: s.reason,
    athlete_note: s.athleteNote, athlete_note_at: s.athleteNoteAt, athlete_note_new: athleteNoteIsNew(s),
  };
}

/** True when nothing but defaults is left, so the row carries no rule. `reason` alone is not a rule. */
function isDefault(row: WireRow): boolean {
  return row.reps_min == null && row.reps_max == null && row.load_increment_kg == null && row.preference == null
    && row.max_test_interval_days == null && row.ignore_next_target !== true
    && (!Array.isArray(row.suppress_warnings) || row.suppress_warnings.length === 0) && !row.athlete_note;
}

async function liveRows(db: D1Database, userId: string, exerciseId?: string): Promise<WireRow[]> {
  if (exerciseId !== undefined) return liveRowsWhere(db, userId, TABLE, 'exercise_id', [exerciseId]);
  const { results } = await db
    .prepare(`SELECT * FROM ${TABLE} WHERE user_id = ? AND deleted_at IS NULL ORDER BY exercise_id ASC`)
    .bind(userId).all<Record<string, unknown>>();
  return results.map((r) => decodeRow(SYNC_TABLES[TABLE]!, r));
}

/** The user's live settings rows, optionally for one exercise. */
export async function listExerciseSettings(db: D1Database, userId: string, exerciseId?: string): Promise<ExerciseSettings[]> {
  return (await liveRows(db, userId, exerciseId)).map(toSettings);
}

/** One query for the engine loader: the user's live settings keyed by exercise id. */
export async function loadExerciseSettingsMap(db: D1Database, userId: string): Promise<Map<string, ExerciseSettings>> {
  return new Map((await listExerciseSettings(db, userId)).map((s) => [s.exerciseId, s]));
}

/**
 * Upserts the settings of one exercise. An omitted field keeps its stored value and null clears it. The merged row
 * must pass the sync validator (reason rule, rep range). A row left with only defaults is soft-deleted and the result
 * is null. The unique index covers live rows only, so this selects the live row first instead of using ON CONFLICT.
 */
export async function setExerciseSettings(
  db: D1Database, userId: string, input: SetExerciseSettingsInput, now: number,
): Promise<ExerciseSettings | null> {
  if (FIELDS.every((f) => input[f] === undefined) && !input.acknowledge_athlete_note && !input.clear_athlete_note) {
    throw new ApiError(400, 'bad_request', `pass at least one of ${FIELDS.join(', ')}, acknowledge_athlete_note or clear_athlete_note (null clears a field)`);
  }
  const current = (await liveRows(db, userId, input.exercise_id))
    .sort((a, b) => String(a.updated_at).localeCompare(String(b.updated_at)) || String(a.id).localeCompare(String(b.id)))
    .at(-1);
  const next: WireRow = current
    ? { ...current }
    : { id: uuidv7(now), exercise_id: input.exercise_id, ignore_next_target: false, suppress_warnings: [] };
  for (const f of FIELDS) {
    const v = input[f];
    if (v === undefined) continue;
    next[f] = v;
  }
  if (next.ignore_next_target == null) next.ignore_next_target = false;
  if (next.suppress_warnings == null) next.suppress_warnings = [];
  next.suppress_warnings = [...new Set(next.suppress_warnings as SuppressibleCode[])];
  if (typeof input.reason === 'string') next.reason = input.reason.trim() || null;

  const before = current ? toSettings(current) : null;
  const switchedOn = next.ignore_next_target === true || (next.suppress_warnings as string[]).length > 0;
  if (!switchedOn && input.reason === undefined) next.reason = null; // nothing left to explain
  // A switch turned on, or a code added, is a new decision: it needs the athlete's confirmation and its own reason.
  const turnedOn = next.ignore_next_target === true && !before?.ignoreNextTarget;
  const added = (next.suppress_warnings as SuppressibleCode[]).some((c) => !before?.suppressWarnings.includes(c));
  if ((turnedOn || added) && (typeof input.reason !== 'string' || input.reason.trim().length === 0)) {
    throw new ApiError(400, 'bad_request',
      "reason is required in this call: turning on ignore_next_target or adding to suppress_warnings needs the athlete's confirmation and a reason naming why");
  }

  // The athlete writes the note; the coach can only acknowledge or clear it.
  if (input.clear_athlete_note) {
    next.athlete_note = null; next.athlete_note_at = null; next.athlete_note_ack_at = null;
  } else if (input.acknowledge_athlete_note && next.athlete_note) {
    next.athlete_note_ack_at = new Date(now).toISOString();
  }

  const checked = ExerciseSettingsRow.safeParse(next);
  if (!checked.success) {
    throw new ApiError(400, 'bad_request', checked.error.issues.map((i) => i.message).join('; '));
  }
  if (isDefault(next)) {
    if (!current) return null;
    await writeSyncedRow(db, userId, TABLE, { ...next, deleted_at: new Date(now).toISOString() });
    return null;
  }
  return toSettings(await writeSyncedRow(db, userId, TABLE, next));
}
