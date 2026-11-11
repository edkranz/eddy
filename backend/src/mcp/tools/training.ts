import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { listLimitations } from '../../coach/limitations';
import { getWeeklySchedule } from '../../coach/schedule';
import { listOpenCoachTasks } from '../../coach/tasks';
import { todayLocal } from '../../coach/today';
import { exerciseSettingsToWire, listExerciseSettings } from '../../exercises/settings';
import { loadEngineInput } from '../../engine/load';
import { computeTrainingState } from '../../engine/state';
import { listUpcomingPlans } from '../../plans/service';
import { TrainingState } from '../../shared/training-state';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerTrainingTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_training_state',
    {
      title: 'Get training state',
      description:
        "Call this first. Returns Eddy's training-engine output as of now: per muscle recovery_pct (0-100), ready_at (when it reaches 90%), weekly_hard_sets against target_min and target_max; per exercise last_performed_at, e1rm_trend, next_target (double progression) and deload_flag; skill progress; runs in the last 7 days; protein; grease-the-groove sets today; equipment_profile_today; max_tests: the lifts the athlete opted into max-testing (exercise setting max_test_interval_days), each with last_tested_at, the last max-test set (weight_kg is the total load moved: the logged weight, or for a bodyweight lift body weight + added − assist; reps; e1rm; and hold_s for a hold max test, which reports reps 0) and due true when the interval has passed (put a max_test set of each due one into a plan); and upcoming: every plan from today to 6 days ahead by date and start time, each with its kind (strength, run with its run description and matched activity_id, or rest with its note) and status; exercise_settings: the athlete's per-exercise rules (rep range, load step, ignore_next_target, suppressed warnings, avoid or prefer, max-test interval) and the athlete's standing form note (athlete_note, athlete_note_new; also on each exercises_next entry as athlete_note: read it before judging reps or choosing the next step, then acknowledge or clear it with set_exercise_settings); and weekly_schedule: the template week by weekday (strength, run and rest sessions with routine, run description, start_time and note), which also supplies the time for recovery checks of plans without a start_time; limitations: what the athlete is working around (active ones make a plan warn, watch ones are for your judgement; resolved ones are left out); and coach_tasks: your open tasks, each with due true when its date has come (due ones first). Use these numbers as given.",
      inputSchema: z.object({}),
      annotations: { readOnlyHint: true },
    },
    async () => run(async () => ({
      ...TrainingState.parse(computeTrainingState(await loadEngineInput(ctx.db, ctx.userId, ctx.now()))),
      upcoming: await listUpcomingPlans(ctx.db, ctx.userId, ctx.now()),
      exercise_settings: (await listExerciseSettings(ctx.db, ctx.userId)).map(exerciseSettingsToWire),
      weekly_schedule: await getWeeklySchedule(ctx.db, ctx.userId),
      limitations: await listLimitations(ctx.db, ctx.userId, { includeResolved: false }),
      coach_tasks: await listOpenCoachTasks(ctx.db, ctx.userId, await todayLocal(ctx.db, ctx.userId, ctx.now())),
    })),
  );
}
