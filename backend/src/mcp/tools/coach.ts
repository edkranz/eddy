import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { deleteLimitation, upsertLimitation } from '../../coach/limitations';
import { setWeeklySchedule } from '../../coach/schedule';
import { deleteCoachTask, upsertCoachTask } from '../../coach/tasks';
import { COACH_LIMITS, LIMITATION_STATUSES, TASK_STATUSES, WeeklyScheduleShape } from '../../shared/coach';
import type { ToolContext } from '../context';
import { run } from '../result';

/** The coach's server-only records (contracts §21): the weekly schedule here, limitations and coach tasks (#40 - Limitations and coach tasks). */
export function registerCoachTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'set_weekly_schedule',
    {
      title: 'Set weekly schedule',
      description:
        "Sets the athlete's template week and replaces the whole week, so send every weekday you want kept (an empty days list clears it). " +
        'days is [{ weekday (1 = Monday to 7 = Sunday, once each), sessions: [...] }], and a weekday may hold up to four sessions: ' +
        'a strength session { kind: "strength", routine_id (optional, from list_routines), start_time (optional HH:MM), note }, ' +
        'a run { kind: "run", run: { type: easy|recovery|tempo|intervals|long|race, distance_km, duration_min or description, pace or hr_zone, notes }, start_time, note } ' +
        'or { kind: "rest", note }. A rest session must be the only session on its weekday (rest_conflict otherwise). ' +
        `note is at most ${COACH_LIMITS.slotNote} characters. Equipment is not stored here: an equipment profile's default_weekdays say where. ` +
        "Use this instead of writing the week into coach_notes. A session's start_time is the time recovery checks use for a plan on that weekday without its own start_time " +
        "(the first strength or run session with a time; otherwise preferred_training_time), and create_planned_workout suggests it as start_time_suggestion. " +
        'Confirm the week with the athlete before changing it. get_training_state and get_settings return it as weekly_schedule.',
      inputSchema: WeeklyScheduleShape,
      annotations: { idempotentHint: true },
    },
    async (args) => run(async () => ({ weekly_schedule: await setWeeklySchedule(ctx.db, ctx.userId, args, ctx.now()) })),
  );

  server.registerTool(
    'upsert_limitation',
    {
      title: 'Save a limitation',
      description:
        'Records something the athlete is working around (an injury, a niggle, a restriction) instead of writing it into coach_notes. Without id it creates one (area, status and rule are needed); with id it changes that limitation and only the fields you pass change. ' +
        'status "active" makes create_planned_workout and update_planned_workout warn (code limitation, never suppressible) for every exercise listed in exercise_ids and every exercise whose primary muscle is in muscle_ids (stretch and mobility items only match when listed in exercise_ids); ' +
        '"watch" only shows in get_training_state, for your judgement; "resolved" retires it (resolved_on defaults to today and cannot be before started_on). ' +
        `area is at most ${COACH_LIMITS.limitationArea} characters and rule at most ${COACH_LIMITS.limitationRule}: the rule is what to do or avoid, in the athlete's terms. ` +
        'started_on defaults to today. Use get_muscle_params for muscle ids and search_exercises for exercise ids. get_training_state returns the limitations that are not resolved.',
      inputSchema: z.object({
        id: z.string().min(1).optional().describe('The limitation to change; omit to create one'),
        area: z.string().optional().describe('The body area or issue, e.g. "Lower back"'),
        muscle_ids: z.array(z.string()).optional().describe('Muscles this covers (replaces the list); a plan warns for an exercise whose primary muscle is listed'),
        exercise_ids: z.array(z.string()).optional().describe('Exercises this covers (replaces the list); a plan warns for each'),
        status: z.enum(LIMITATION_STATUSES).optional(),
        rule: z.string().optional().describe('What to do or avoid'),
        started_on: z.string().optional().describe('YYYY-MM-DD; defaults to today'),
        resolved_on: z.string().nullable().optional().describe('YYYY-MM-DD; for status resolved'),
      }),
      annotations: { idempotentHint: true },
    },
    async (args) => run(async () => ({ limitation: await upsertLimitation(ctx.db, ctx.userId, args, ctx.now()) })),
  );

  server.registerTool(
    'delete_limitation',
    {
      title: 'Delete a limitation',
      description: 'Deletes a limitation for good. To retire one and keep the record, set its status to resolved with upsert_limitation instead.',
      inputSchema: z.object({ id: z.string().min(1) }),
      annotations: { destructiveHint: true },
    },
    async ({ id }) => run(async () => {
      await deleteLimitation(ctx.db, ctx.userId, id);
      return { deleted: true, id };
    }),
  );

  server.registerTool(
    'upsert_coach_task',
    {
      title: 'Save a coach task',
      description:
        'Records something you must do later, instead of writing it into coach_notes: on a date (due_on), when a condition holds (condition), or both; one of the two is required. ' +
        'Without id it creates an open task (title needed); with id it changes that task and only the fields you pass change (null clears due_on, condition or outcome). ' +
        `Close a task with status "done" (and an outcome of at most ${COACH_LIMITS.taskOutcome} characters saying what happened) or "dropped". ` +
        `title is at most ${COACH_LIMITS.taskTitle} characters, condition at most ${COACH_LIMITS.taskCondition}. ` +
        'get_training_state lists the open tasks as coach_tasks, due first; due is true once due_on is today or past. ' +
        'A proposal is an open task with condition "athlete confirms", never carried out unconfirmed; close it with the outcome when the athlete answers.',
      inputSchema: z.object({
        id: z.string().min(1).optional().describe('The task to change; omit to create one'),
        title: z.string().optional(),
        due_on: z.string().nullable().optional().describe('YYYY-MM-DD, the athlete\'s local date'),
        condition: z.string().nullable().optional().describe('When this should happen, e.g. "after two weeks pain-free"'),
        status: z.enum(TASK_STATUSES).optional(),
        outcome: z.string().nullable().optional().describe('What came of it, when closing the task'),
      }),
      annotations: { idempotentHint: true },
    },
    async (args) => run(async () => ({ coach_task: await upsertCoachTask(ctx.db, ctx.userId, args, ctx.now()) })),
  );

  server.registerTool(
    'delete_coach_task',
    {
      title: 'Delete a coach task',
      description: 'Deletes a coach task for good. To close one and keep the record, set its status to done or dropped with upsert_coach_task instead.',
      inputSchema: z.object({ id: z.string().min(1) }),
      annotations: { destructiveHint: true },
    },
    async ({ id }) => run(async () => {
      await deleteCoachTask(ctx.db, ctx.userId, id);
      return { deleted: true, id };
    }),
  );
}
