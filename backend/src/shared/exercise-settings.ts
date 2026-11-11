import { z } from 'zod';

/**
 * Per-exercise settings (user_exercise_settings, contracts §21): the athlete's rules for one exercise, kept as data
 * instead of coach_notes prose. Shared by the sync validator, the MCP tools and the engine.
 */

/**
 * The warning codes a coach may switch off for one exercise. Safety codes (`under_recovered`, `limitation`,
 * `rest_conflict`, ...) are not here, so the sync validator and the MCP tool refuse them.
 */
export const SUPPRESSIBLE_CODES = ['equipment_missing', 'e1rm_stall', 'rir_drift', 'no_deload_8w'] as const;
export type SuppressibleCode = (typeof SUPPRESSIBLE_CODES)[number];

/** Days between max tests of one exercise (null = no reminder). */
export const EXERCISE_MAX_TEST_INTERVAL = { min: 7, max: 56 } as const;

/** Longest `reason` text. */
export const EXERCISE_SETTINGS_REASON_MAX = 300;

/** Longest athlete form note. */
export const ATHLETE_NOTE_MAX = 1000;

/** A flag column on the wire: sync sends true/false, a hand-made row may send 0/1. */
const Flag = z.union([z.boolean(), z.literal(0), z.literal(1)]);

const RepBound = z.number().int().min(1).max(100);

/**
 * One user_exercise_settings row as sync pushes it (wire form: JSON columns as values, flags as booleans). Only
 * `exercise_id` is required: a column the row leaves out keeps its stored value. Rules the whole row decides:
 * - `reason` is required (non-empty) whenever `ignore_next_target` is true or `suppress_warnings` is not empty;
 * - `reps_min` ≤ `reps_max` when both are sent;
 * - `max_test_interval_days` is a whole number in 7..56.
 */
export const ExerciseSettingsRow = z
  .looseObject({
    exercise_id: z.string().min(1).max(200),
    reps_min: RepBound.nullish(),
    reps_max: RepBound.nullish(),
    load_increment_kg: z.number().positive().max(100).nullish(),
    ignore_next_target: Flag.nullish(),
    suppress_warnings: z.array(z.enum(SUPPRESSIBLE_CODES)).max(SUPPRESSIBLE_CODES.length * 2).nullish(),
    preference: z.enum(['avoid', 'prefer']).nullish(),
    max_test_interval_days: z.number().int().min(EXERCISE_MAX_TEST_INTERVAL.min).max(EXERCISE_MAX_TEST_INTERVAL.max).nullish(),
    reason: z.string().max(EXERCISE_SETTINGS_REASON_MAX).nullish(),
    athlete_note: z.string().max(ATHLETE_NOTE_MAX).nullish(),
    athlete_note_at: z.string().max(40).nullish(),
    athlete_note_ack_at: z.string().max(40).nullish(),
  })
  .superRefine((row, ctx) => {
    const switchedOn = row.ignore_next_target === true || row.ignore_next_target === 1 || (row.suppress_warnings?.length ?? 0) > 0;
    if (switchedOn && (row.reason ?? '').trim().length === 0) {
      ctx.addIssue({ code: 'custom', path: ['reason'], message: 'reason is required when ignore_next_target or suppress_warnings is set' });
    }
    if (typeof row.reps_min === 'number' && typeof row.reps_max === 'number' && row.reps_min > row.reps_max) {
      ctx.addIssue({ code: 'custom', path: ['reps_min'], message: 'reps_min must not exceed reps_max' });
    }
  });
export type ExerciseSettingsRow = z.infer<typeof ExerciseSettingsRow>;

/** The settings of one exercise as the engine and training state read them. */
export type ExerciseSettings = {
  exerciseId: string;
  repsMin: number | null;
  repsMax: number | null;
  loadIncrementKg: number | null;
  ignoreNextTarget: boolean;
  suppressWarnings: SuppressibleCode[];
  preference: 'avoid' | 'prefer' | null;
  maxTestIntervalDays: number | null;
  reason: string | null;
  /** The athlete's standing form note (how they do it right now), when it was written and when the coach acknowledged it. */
  athleteNote?: string | null;
  athleteNoteAt?: string | null;
  athleteNoteAckAt?: string | null;
};

/** True while the athlete's note has not been acknowledged since it was last written. */
export function athleteNoteIsNew(s: Pick<ExerciseSettings, 'athleteNote' | 'athleteNoteAt' | 'athleteNoteAckAt'>): boolean {
  if (!s.athleteNote) return false;
  if (!s.athleteNoteAckAt) return true;
  return !!s.athleteNoteAt && s.athleteNoteAt > s.athleteNoteAckAt;
}
