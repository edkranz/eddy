import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import {
  CreatePlanInput, createPlannedWorkout, deletePlannedWorkout, listPlannedWorkouts, UpdatePlanToolInput, updatePlannedWorkout,
} from '../../plans/service';
import { LocalDate } from '../../shared/plans';
import type { ToolContext } from '../context';
import { TEMPLATE_DOC_HELP } from '../doc-help';
import { run } from '../result';

/** Notifications §6.4: when Claude should set a plan's time and reminder. */
const PLAN_TIME_HELP =
  'Set start_time (local HH:MM) when you know when the user will train (the weekly schedule, start_time_suggestion, or what they told you), and remind_before_min ' +
  'when they want a reminder. Eddy validates recovery at start_time (otherwise at the weekly schedule time for that weekday, else at preferred_training_time; each time warning says which in time_source). When a plan has no start_time and the weekly schedule has a time for it, the response gives start_time_suggestion (HH:MM); it is not applied, so pass it as start_time if it is right. Without start_time the app sends no reminder ' +
  'and does not hold GTG prompts for the plan. The response shows starts_at and remind_at so you can confirm them.';

/** Rest days and planned runs §3.4 and §4. */
const PLAN_KIND_HELP =
  'Write rest days explicitly as kind "rest"; a rest day must be the only plan on its date, so a create or update that breaks this fails with rest_conflict, ' +
  'listing the other plans: update or delete one of them. Runs (kind "run") may have start_time and a reminder, may share a date with strength sessions and other runs, ' +
  'and cannot be in a variant group; the app marks a run done when an Apple Health run on that date syncs (for a timed run, one starting within 3 h of start_time; the nearest pairs match first), so never log runs as workouts. ' +
  'A hard run (tempo, intervals, long or race) less than 24 h from a heavy leg session gets a run_leg_spacing warning, on whichever of the two you write last.';

export function registerPlanTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_planned_workouts',
    {
      title: 'Get planned workouts',
      description:
        'Planned workouts dated from `from` to `to` inclusive (local dates, at most 62 days apart). Each has kind (strength, run or rest), status (planned, started, done, skipped), created_by, rationale, variant_group, equipment_profile_id, the doc (a TemplateDoc for strength, the run description for run, {v, note} for rest), the engine_warnings stored when it was last written, start_time and remind_before_min (null when unset) and the derived starts_at and remind_at instants. ' +
        'Run plans also have activity_id (the Apple Health run matched to it, or null) and match_locked (the user linked or unlinked a run by hand, so automatic matching leaves the plan alone); a matched run has status done and actual: {activity_id, distance_km, duration_min, pace ("m:ss" per km, e.g. "5:18", the same format as the pace targets of a run plan), pace_min_per_km (decimal minutes per km, e.g. 5.3 for 5:18; prefer pace), hr_avg} from that run, to compare with the plan. ' +
        'Call this before creating a plan so you update instead of duplicating.',
      inputSchema: z.object({ from: LocalDate, to: LocalDate }),
      annotations: { readOnlyHint: true },
    },
    async ({ from, to }) => run(async () => ({ planned_workouts: await listPlannedWorkouts(ctx.db, ctx.userId, from, to, { actuals: true }) })),
  );

  server.registerTool(
    'create_planned_workout',
    {
      title: 'Create planned workout',
      description: `Creates a plan that appears on the Eddy app's Today tab: a strength session (kind "strength", the default, with doc), a run (kind "run", with a run object) or a rest day (kind "rest", optional rest.note). ${PLAN_KIND_HELP} Eddy validates a strength session against projected recovery at the plan's start_time, otherwise at the weekly schedule's time for that weekday, else the user's preferred_training_time (including earlier planned sessions), weekly volume and the equipment profile, and returns warnings. Warnings never block the plan. The response gives kind, the plan (doc, starts_at, remind_at) and the warnings, and lists other_plans_on_date: if one of them is a plan you meant to replace, update or delete it instead of keeping both. Always write a rationale. For alternative strength plans for different equipment profiles on the same day, give each one the same variant_group. ${PLAN_TIME_HELP}\n\n${TEMPLATE_DOC_HELP}`,
      inputSchema: CreatePlanInput,
    },
    async (args) => run(() => createPlannedWorkout(ctx.db, ctx.userId, args, { createdBy: 'claude', now: ctx.now() })),
  );

  server.registerTool(
    'update_planned_workout',
    {
      title: 'Update planned workout',
      description: `Changes a plan. Only the fields you pass change; a new doc or run object replaces the old one. Pass kind (with the new kind's doc or run object) to turn a plan into another kind, e.g. a strength session into a rest day. Set status to skipped to drop a plan the user will not do, or back to planned. Plans the user has finished (including runs matched to an Apple Health run) are locked. A plan the user has started keeps its status, kind, date, equipment profile, variant_group, start_time and remind_before_min, but you can still replace a strength plan's doc and change its name and rationale: the app applies the new doc to exercises with no logged sets, and exercises already started keep what was logged. Warnings are recomputed while the status is planned; on a started plan, a doc change recomputes equipment_missing, avoided_exercise and limitation and keeps the rest. ${PLAN_KIND_HELP} ${PLAN_TIME_HELP} start_time: null makes the plan untimed and also clears remind_before_min.\n\n${TEMPLATE_DOC_HELP}`,
      inputSchema: UpdatePlanToolInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updatePlannedWorkout(ctx.db, ctx.userId, args, ctx.now())),
  );

  server.registerTool(
    'delete_planned_workout',
    {
      title: 'Delete planned workout',
      description: 'Removes a planned workout that has not been started. It disappears from the app on the next sync.',
      inputSchema: z.object({ id: z.string().min(1).describe('Planned workout id from get_planned_workouts') }),
      annotations: { destructiveHint: true },
    },
    async ({ id }) => run(() => deletePlannedWorkout(ctx.db, ctx.userId, id)),
  );
}
