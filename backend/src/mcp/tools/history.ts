import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { LocalDate } from '../../shared/plans';
import { getWorkoutHistoryView } from '../../workouts/history';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerHistoryTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_workout_history',
    {
      title: 'Get workout history',
      description:
        "Logged workouts whose start falls between from and to inclusive (the user's local dates, at most 92 days). Pass exercise_id to keep only that exercise. Use about 14 days of history (28 on Mondays) to see recent exercise choices and loads. " +
        'format "summary" (the default) gives per workout {id, date, name, source, notes?} and per exercise {workout_exercise_id, exercise_id, name, sets, notes?, excluded?, warmups?}. ' +
        'sets is one string, e.g. "3×30x10 @2, 30x9 @1": weight x reps (30x10), bodyweight reps (10), added load (+10x5), assistance (-20x5), a hold (45s), a loaded hold (16kg 40s), per side (L 10 / R 9), distance and time (400m 2:30); @n is RIR; identical consecutive sets are compressed (3×). ' +
        'A set that is not a normal one gets its type appended after the RIR (drop, failure, negative), e.g. 30x10 @0 failure. Warm-ups are left out and counted in warmups. excluded: true means the entry is left out of trends (see set_trend_exclusion). notes are the athlete\'s own; the plan\'s cues are not echoed. ' +
        'format "full" gives every set (id, type, side, weight_kg, added_kg, assist_kg, reps, hold_s, duration_s, distance_m, rir, rir_estimated, completed_at) and plan_notes, with null fields left out. Use it to get set ids for update_set or delete_set.',
      inputSchema: z.object({
        from: LocalDate,
        to: LocalDate,
        exercise_id: z.string().min(1).optional().describe('Only include this exercise'),
        format: z.enum(['summary', 'full']).optional().describe('summary (default): one line of sets per exercise. full: every field of every set.'),
      }),
      annotations: { readOnlyHint: true },
    },
    async ({ from, to, exercise_id, format }) => run(() => getWorkoutHistoryView(ctx.db, ctx.userId, { from, to, exerciseId: exercise_id, format })),
  );
}
