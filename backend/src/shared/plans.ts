import { z } from 'zod';
import { isHhMm, isLocalDate } from '../lib/zoned';
import type { PlanDoc, PlanKind } from './plan-docs';
import { TemplateDoc } from './template-doc';

export const WarningCode = z.enum([
  'under_recovered', 'over_weekly_max', 'equipment_missing', 'straight_arm_spacing', 'skill_step_jump', 'interference',
  'gtg_fatigue', 'run_leg_spacing', 'avoided_exercise', 'limitation',
  'load_unavailable',
]);
/**
 * Which time a time-based check used for a plan (#34 - Training time per weekday): the plan's own start_time, else the
 * weekly schedule's time for that weekday and kind, else preferred_training_time.
 */
export const TIME_SOURCES = ['start_time', 'weekly_schedule', 'preferred_training_time'] as const;
export type TimeSource = (typeof TIME_SOURCES)[number];

export const Warning = z.object({
  code: WarningCode,
  muscle_id: z.string().optional(),
  exercise_id: z.string().optional(),
  message: z.string(),
  /** under_recovered, run_leg_spacing and gtg_fatigue: the local time (HH:MM) the check projected the session at. */
  projected_at: z.string().optional(),
  /** Which time that was: one of TIME_SOURCES (a string, so an older app build still decodes a newer value). */
  time_source: z.string().optional(),
});
export type Warning = z.infer<typeof Warning>;

export const PlannedStatus = z.enum(['planned', 'started', 'done', 'skipped']);
export type PlannedStatus = z.infer<typeof PlannedStatus>;

export const LocalDate = z
  .string()
  .refine(isLocalDate, { message: 'must be a real local date in YYYY-MM-DD form' })
  .describe('Local date in the user timezone, YYYY-MM-DD');

/** Notifications §6.3: a plan's local start time. */
export const START_TIME_MESSAGE = "start_time must be a 24-hour local time HH:MM, e.g. 17:30 (in the user's timezone from get_settings)";
export const REMINDER_MESSAGE = 'remind_before_min must be 0-1440 minutes before start_time';
export const REMINDER_NEEDS_START_MESSAGE = 'remind_before_min needs start_time; set start_time too, or pass remind_before_min: null';
export const StartTime = z.string().refine(isHhMm, { message: START_TIME_MESSAGE });
export const RemindBeforeMin = z.number({ error: REMINDER_MESSAGE }).int(REMINDER_MESSAGE).min(0, REMINDER_MESSAGE).max(1440, REMINDER_MESSAGE);

export const ValidatePlanRequest = z.object({
  date: LocalDate,
  doc: TemplateDoc,
  equipment_profile_id: z.string().min(1).optional(),
  /** Notifications §6.4: validate at this local time instead of preferred_training_time (null or omitted: untimed). */
  start_time: StartTime.nullable().optional(),
});

/** Rest days and planned runs §4: what a matched run plan's activity actually did. */
export interface RunActual {
  activity_id: string;
  distance_km: number | null;
  duration_min: number;
  /** Average pace as "m:ss" per km, e.g. "5:18"; null without a distance. */
  pace: string | null;
  /** The same pace in decimal minutes per km (5.3 = 5:18), kept for older callers. */
  pace_min_per_km: number | null;
  hr_avg: number | null;
}

export interface PlannedWorkoutDto {
  id: string;
  date: string;
  /** strength (doc is a TemplateDoc), run (RunDoc) or rest (RestDoc). */
  kind: PlanKind;
  name: string;
  status: PlannedStatus;
  created_by: 'claude' | 'user';
  rationale: string | null;
  equipment_profile_id: string | null;
  variant_group: string | null;
  doc: PlanDoc;
  /** Counts the coach's changes to doc (0 = never changed). Sync keeps the higher-numbered doc, so a stale push cannot undo a coach edit. */
  doc_rev: number;
  engine_warnings: Warning[];
  /** Run plans: the matched (or hand-linked) activity, else null. */
  activity_id: string | null;
  /** True when the user linked, unlinked or marked the run done by hand: auto-matching leaves it alone. */
  match_locked: boolean;
  /** get_planned_workouts only, for a run plan whose activity_id is a live activity. */
  actual?: RunActual;
  /** Notifications §6.1: local 'HH:MM' in user_settings.timezone, or null (untimed: no reminder, no GTG hold). */
  start_time: string | null;
  /** Minutes before start_time for the app's reminder (0..1440), or null; requires start_time. */
  remind_before_min: number | null;
  /** Derived on each response, never stored: the start as an ISO instant, or null. */
  starts_at: string | null;
  /** Derived: when the app's reminder fires (starts_at minus remind_before_min), or null. */
  remind_at: string | null;
  created_at: string;
  updated_at: string;
}
