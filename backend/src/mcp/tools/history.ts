import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { LocalDate } from '../../shared/plans';
import { getWorkoutHistory } from '../../workouts/history';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerHistoryTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_workout_history',
    {
      title: 'Get workout history',
      description:
        "Logged workouts whose start falls between from and to inclusive (the user's local dates, at most 92 days). Each workout lists its exercises (workout_exercise_id, exercise_id, name and excluded: true when the entry is left out of trends, see set_trend_exclusion) and sets (id, type, side, weight_kg, added_kg, assist_kg, reps, hold_s, duration_s, distance_m, rir, rir_estimated). Pass exercise_id to keep only that exercise. Use about 14 days of history to see recent exercise choices and loads.",
      inputSchema: z.object({
        from: LocalDate,
        to: LocalDate,
        exercise_id: z.string().min(1).optional().describe('Only include this exercise'),
      }),
      annotations: { readOnlyHint: true },
    },
    async ({ from, to, exercise_id }) => run(() => getWorkoutHistory(ctx.db, ctx.userId, { from, to, exerciseId: exercise_id })),
  );
}
