import type { McpServer } from '@modelcontextprotocol/server';
import { setWeeklySchedule } from '../../coach/schedule';
import { COACH_LIMITS, WeeklyScheduleShape } from '../../shared/coach';
import type { ToolContext } from '../context';
import { run } from '../result';

/** The coach's server-only records (contracts §21): the weekly schedule here, limitations and coach tasks added by #40. */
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
}
