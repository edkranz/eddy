import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import {
  CreatePlanInput, createPlannedWorkout, deletePlannedWorkout, listPlannedWorkouts, UpdatePlanToolInput, updatePlannedWorkout,
} from '../../plans/service';
import { LocalDate } from '../../shared/plans';
import type { ToolContext } from '../context';
import { TEMPLATE_DOC_HELP } from '../doc-help';
import { run } from '../result';

export function registerPlanTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_planned_workouts',
    {
      title: 'Get planned workouts',
      description:
        'Planned workouts dated from `from` to `to` inclusive (local dates, at most 62 days apart). Each has status (planned, started, done, skipped), created_by, rationale, variant_group, equipment_profile_id, the TemplateDoc, and the engine_warnings stored when it was last written. Call this before creating a plan so you update instead of duplicating.',
      inputSchema: z.object({ from: LocalDate, to: LocalDate }),
      annotations: { readOnlyHint: true },
    },
    async ({ from, to }) => run(async () => ({ planned_workouts: await listPlannedWorkouts(ctx.db, ctx.userId, from, to) })),
  );

  server.registerTool(
    'create_planned_workout',
    {
      title: 'Create planned workout',
      description: `Creates a planned workout that appears on the Eddy app's Today tab. Eddy validates it against projected recovery at the user's preferred training time (including earlier planned sessions), weekly volume and the equipment profile, and returns warnings. Warnings never block the plan. The response also lists other_plans_on_date: if one of them is a plan you meant to replace, update or delete it instead of keeping both. Always write a rationale. For alternative plans for different equipment profiles on the same day, give each one the same variant_group.\n\n${TEMPLATE_DOC_HELP}`,
      inputSchema: CreatePlanInput,
    },
    async (args) => run(() => createPlannedWorkout(ctx.db, ctx.userId, args, { createdBy: 'claude', now: ctx.now() })),
  );

  server.registerTool(
    'update_planned_workout',
    {
      title: 'Update planned workout',
      description: `Changes a planned workout. Only the fields you pass change; a new doc replaces the old one. Set status to skipped to drop a plan the user will not do, or back to planned. Plans the user has started or finished are locked: their status, date, doc and equipment profile cannot change. Warnings are recomputed while the status is planned.\n\n${TEMPLATE_DOC_HELP}`,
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
