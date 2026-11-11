import { z } from 'zod';
import { SkillSummary } from './skills';

// Wire shape of GET /v1/training-state and recovery_snapshots.state (spec §7.6).
// Later milestones fill skills (M5), activities_7d (M6), gtg (M8), protein (M9),
// equipment_profile_today (M4). M3 returns [] / null for them.

export const DeloadReason = z.enum(['e1rm_stall', 'rir_drift', 'recovery_not_rebounding', 'no_deload_8w']);
export type DeloadReason = z.infer<typeof DeloadReason>;

export const NextTargetAction = z.enum([
  'increase_load', 'add_rep', 'add_hold', 'reduce_assist', 'repeat', 'next_progression',
]);
export type NextTargetAction = z.infer<typeof NextTargetAction>;

export const NextTarget = z.object({
  action: NextTargetAction,
  weight_kg: z.number().nullable(),           // external load (weight_reps, weighted reps_per_side)
  added_kg: z.number().nullable(),            // bodyweight exercises
  assist_kg: z.number().nullable(),           // bodyweight exercises with assistance
  reps: z.array(z.number().int()).nullable(), // one entry per working set, in order
  hold_s: z.array(z.number()).nullable(),     // one entry per working set, in order
  reps_min: z.number().int().nullable(),
  reps_max: z.number().int().nullable(),
  rir_target: z.number().int(),
  // Where reps_min/reps_max came from: the athlete's exercise setting, the newest plan or routine doc, or the engine default.
  // Holds have null reps_min/reps_max and report only 'template' (the plan's hold_s) or 'default'.
  rep_range_source: z.enum(['exercise_setting', 'template', 'default']),
});
export type NextTarget = z.infer<typeof NextTarget>;

export const MuscleState = z.object({
  id: z.string(),
  recovery_pct: z.number().min(0).max(100),
  ready_at: z.string().nullable(),            // null = already ≥ 90%
  weekly_hard_sets: z.number().min(0),
  target_min: z.number(),
  target_max: z.number(),
  stretch_min_7d: z.number().optional(),      // M7
});
export type MuscleState = z.infer<typeof MuscleState>;

export const ExerciseNext = z.object({
  exercise_id: z.string(),
  last_performed_at: z.string(),
  e1rm_trend: z.enum(['up', 'flat', 'down']).nullable(),
  next_target: NextTarget.nullable(),
  // With ignore_next_target set next_target is null and this carries the setting's reason.
  next_target_note: z.string().optional(),
  // The athlete's standing form note for this exercise (how they do it right now); new is true until the coach acknowledges it.
  athlete_note: z.object({ text: z.string(), at: z.string().nullable(), new: z.boolean() }).optional(),
  deload_flag: z.object({ reasons: z.array(DeloadReason).min(1) }).optional(),
  // Deload reasons the athlete switched off for this exercise (suppress_warnings) that would have fired, with the reason they gave.
  suppressed: z.array(z.object({ code: z.string(), reason: z.string() })).optional(),
});
export type ExerciseNext = z.infer<typeof ExerciseNext>;

/** M5: one active skill goal's summary (shared/skills.ts SkillSummary). */
export const SkillState = SkillSummary;
export type SkillState = z.infer<typeof SkillState>;
export const Activities7d = z.object({ run_km: z.number(), run_min: z.number(), last_hard_run_at: z.string().nullable() });
export type Activities7d = z.infer<typeof Activities7d>;
export const ProteinState = z.object({ today_g: z.number(), target_g: z.number().nullable(), avg_7d_g: z.number() });
export type ProteinState = z.infer<typeof ProteinState>;
/**
 * M8: one active GTG program's local-day totals and its first pre-session warning within 48 h. Spec §4 C: the sets its
 * window plans today, and how many more still fit at the current timing (a due prompt counts as answerable now).
 */
export const GtgStateEntry = z.object({
  program_id: z.string(),
  exercise_id: z.string(),
  sets_today: z.number().int(),
  reps_today: z.number().int(),
  sets_planned: z.number().int(),
  sets_still_fit: z.number().int(),
  /** Spec §6: no max test within the program's interval (active, not paused); the coach can plan one. */
  max_test_due: z.boolean(),
  /** The latest max test (the program's or a workout's), ISO, or null. */
  max_tested_at: z.string().nullable(),
  warning: z.string().nullable(),
});
export type GtgStateEntry = z.infer<typeof GtgStateEntry>;

/**
 * Spec §6: a lift the athlete opted into max-testing (exercise setting max_test_interval_days). `due` is true once
 * interval_days local days passed since last_tested_at, or when it was never tested. `last` is the newest max-test set
 * (reps is 0 for a max hold, which carries hold_s). The app shows due tests on Today and reminds on Saturday morning.
 */
export const MaxTestEntry = z.object({
  exercise_id: z.string(),
  interval_days: z.number().int(),
  last_tested_at: z.string().nullable(),
  last: z.object({
    /** The load moved: the logged weight, else the effective load of a bodyweight lift (body weight plus added, minus assist), so it matches e1rm. */
    weight_kg: z.number().nullable(),
    reps: z.number(),
    e1rm: z.number().nullable(),
    /** The tested hold time in seconds, for a max hold (reps is 0 there). */
    hold_s: z.number().nullish(),
  }).nullable(),
  due: z.boolean(),
});
export type MaxTestEntry = z.infer<typeof MaxTestEntry>;

export const TrainingState = z.object({
  as_of: z.string(),
  params_version: z.number().int(),
  muscles: z.array(MuscleState),
  exercises_next: z.array(ExerciseNext),
  skills: z.array(SkillState),
  activities_7d: Activities7d.nullable(),
  protein: ProteinState.nullable(),
  gtg: z.array(GtgStateEntry),
  equipment_profile_today: z.string().nullable(),
  /** Lifts with a max-test interval; [] when none (and for a state stored before this field existed). */
  max_tests: z.array(MaxTestEntry).default([]),
});
export type TrainingState = z.infer<typeof TrainingState>;
