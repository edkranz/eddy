import { z } from 'zod';
import { isHhMm, isLocalDate } from '../lib/zoned';
import { RunInput } from './plan-docs';

/**
 * The coach's server-only records (contracts §21): the weekly schedule, limitations and coach tasks. The MCP tools
 * validate their input with these; the account import validates a row with them.
 */

/** Length limits, in characters. */
export const COACH_LIMITS = {
  limitationArea: 80,
  limitationRule: 300,
  taskTitle: 200,
  taskCondition: 300,
  taskOutcome: 300,
  slotNote: 200,
  /** coach_notes on write (settings/preferences); stored notes already over it still read. */
  coachNotes: 3000,
} as const;

export const SLOT_KINDS = ['strength', 'run', 'rest'] as const;
export const LIMITATION_STATUSES = ['watch', 'active', 'resolved'] as const;
export const TASK_STATUSES = ['open', 'done', 'dropped'] as const;

const IsoDate = z.string().refine(isLocalDate, 'a date as YYYY-MM-DD');
const HhMm = z.string().refine(isHhMm, 'a local time as HH:MM');
const Weekday = z.number().int().min(1).max(7);

/**
 * One session of a weekday. A strength slot may name a routine, a run slot carries the RunDoc fields (`v` optional),
 * a rest slot carries neither.
 */
export const WeeklySlot = z
  .object({
    kind: z.enum(SLOT_KINDS),
    routine_id: z.string().min(1).max(100).nullish(),
    run: RunInput.nullish(),
    start_time: HhMm.nullish(),
    note: z.string().max(COACH_LIMITS.slotNote).nullish(),
  })
  .superRefine((slot, ctx) => {
    if (slot.kind !== 'strength' && slot.routine_id) {
      ctx.addIssue({ code: 'custom', path: ['routine_id'], message: 'routine_id is only for a strength slot' });
    }
    if (slot.kind !== 'run' && slot.run) {
      ctx.addIssue({ code: 'custom', path: ['run'], message: 'run is only for a run slot' });
    }
    if (slot.kind === 'run' && !slot.run) {
      ctx.addIssue({ code: 'custom', path: ['run'], message: 'a run slot needs a run' });
    }
    if (slot.kind === 'rest' && slot.start_time) {
      ctx.addIssue({ code: 'custom', path: ['start_time'], message: 'a rest slot has no start_time' });
    }
  });
export type WeeklySlot = z.infer<typeof WeeklySlot>;

/**
 * The whole week's shape: a weekday appears once, with one to four sessions. `WeeklySchedule` adds the cross-day rules;
 * set_weekly_schedule takes this shape and the service checks them, so a rest day with another session fails as
 * `rest_conflict` rather than as an invalid-arguments error.
 */
export const WeeklyScheduleShape = z.object({
  days: z
    .array(z.object({ weekday: Weekday, sessions: z.array(WeeklySlot).min(1).max(4) }))
    .max(7),
});

/**
 * The whole week. A weekday appears once; it can hold several sessions, but a rest slot must be alone on its weekday.
 */
export const WeeklySchedule = WeeklyScheduleShape.superRefine((schedule, ctx) => {
  const seen = new Set<number>();
  schedule.days.forEach((day, i) => {
    if (seen.has(day.weekday)) {
      ctx.addIssue({ code: 'custom', path: ['days', i, 'weekday'], message: `weekday ${day.weekday} appears twice` });
    }
    seen.add(day.weekday);
    if (day.sessions.some((s) => s.kind === 'rest') && day.sessions.length > 1) {
      ctx.addIssue({ code: 'custom', path: ['days', i, 'sessions'], message: 'rest must be the only session on its weekday' });
    }
  });
});
export type WeeklySchedule = z.infer<typeof WeeklySchedule>;

/** A limitation as upsert_limitation takes it (without id on create). */
export const Limitation = z.object({
  area: z.string().trim().min(1).max(COACH_LIMITS.limitationArea),
  muscle_ids: z.array(z.string().min(1).max(100)).max(30).default([]),
  exercise_ids: z.array(z.string().min(1).max(200)).max(100).default([]),
  status: z.enum(LIMITATION_STATUSES),
  rule: z.string().trim().min(1).max(COACH_LIMITS.limitationRule),
  started_on: IsoDate,
  resolved_on: IsoDate.nullish(),
});
export type Limitation = z.infer<typeof Limitation>;

/** A coach task as upsert_coach_task takes it (without id on create): at least one of due_on and condition. */
export const CoachTask = z
  .object({
    title: z.string().trim().min(1).max(COACH_LIMITS.taskTitle),
    due_on: IsoDate.nullish(),
    condition: z.string().trim().min(1).max(COACH_LIMITS.taskCondition).nullish(),
    status: z.enum(TASK_STATUSES).default('open'),
    outcome: z.string().max(COACH_LIMITS.taskOutcome).nullish(),
  })
  .superRefine((task, ctx) => {
    if (!task.due_on && !task.condition) {
      ctx.addIssue({ code: 'custom', path: ['due_on'], message: 'a task needs due_on, a condition, or both' });
    }
  });
export type CoachTask = z.infer<typeof CoachTask>;

/** A stored limitation as the tools, GET /v1/coach and the plan rule see it. */
export interface StoredLimitation {
  id: string;
  area: string;
  muscle_ids: string[];
  exercise_ids: string[];
  status: (typeof LIMITATION_STATUSES)[number];
  rule: string;
  started_on: string;
  resolved_on: string | null;
}

/** A stored coach task. `due` is added when the open tasks are listed. */
export interface StoredCoachTask {
  id: string;
  title: string;
  due_on: string | null;
  condition: string | null;
  status: (typeof TASK_STATUSES)[number];
  outcome: string | null;
  done_at: string | null;
}
