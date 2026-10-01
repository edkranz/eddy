import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { listActivities, MAX_ACTIVITY_RANGE_DAYS } from '../../activities/service';
import { LocalDate } from '../../shared/plans';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerActivityTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_activities',
    {
      title: 'Get activities',
      description:
        `Runs, rides, walks, swims, yoga and other workouts imported from Apple Health whose local start date is between from and to (inclusive, the user's local dates, at most ${MAX_ACTIVITY_RANGE_DAYS} days). ` +
        'Each item has set_equivalents (the SE fatigue load the recovery engine applies; load_method trimp|pace|override|default), ' +
        'descent_damage_se (eccentric damage to quads and calves), hard_or_long (SE >= 3 or longer than 90 min; used by interference warnings) and affects_muscles. ' +
        'Eddy\'s own strength sessions written to Apple Health are not included (use get_workout_history).',
      inputSchema: z.object({
        from: LocalDate.describe('First local date, YYYY-MM-DD (inclusive)'),
        to: LocalDate.describe('Last local date, YYYY-MM-DD (inclusive)'),
      }),
      annotations: { readOnlyHint: true },
    },
    async ({ from, to }) =>
      run(async () => ({ from, to, activities: await listActivities(ctx.db, ctx.userId, from, to, ctx.now()) })),
  );
}
