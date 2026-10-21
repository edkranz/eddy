import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import {
  AddSetsInput, addSets, deleteSet, deleteWorkout, LogWorkoutInput, logWorkout, UpdateSetInput, updateSet, UpdateWorkoutInput, updateWorkout,
} from '../../workouts/service';
import { SetTrendExclusionInput, setTrendExclusion } from '../../workouts/trends';
import { afterWorkoutLogged } from '../../strava/hooks';
import type { ToolContext } from '../context';
import { run } from '../result';

const SET_HELP =
  'Each set has type (warmup, normal, drop, failure, negative; default normal) and the values its exercise tracking_type needs ' +
  '(search_exercises shows tracking_type): weight_reps → weight_kg + reps; bodyweight_reps → reps, with added_kg (weighted) or assist_kg (band/machine), never weight_kg; ' +
  'hold → hold_s; reps_per_side / hold_per_side → reps or hold_s per side, with side left|right|both (omitted = both, which writes a left and a right row); ' +
  'duration → duration_s; distance_duration → distance_m and/or duration_s. ' +
  'A hold, hold_per_side or distance_duration set can also carry weight_kg (a weighted hold or carry): the app shows and records it. For hold and hold_per_side, next_target adds time up to a cap, then load. Optional: rir (0 = failure), rir_estimated, is_max_test (max reps or hold test), completed_at.';

export function registerWorkoutTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'log_workout',
    {
      title: 'Log workout',
      description:
        'Records a finished training session with its exercises and sets; it appears in the app history and counts in recovery, volume and progression. ' +
        'When the athlete has connected Strava in Eddy with automatic upload on, a session that ended after they connected is also posted to Strava, with its sets. ' +
        'Pass started_at/ended_at (ISO-8601) when known; otherwise the session ends now (or at ended_at) and lasts 3 min per set (at least 10). ' +
        'Pass planned_workout_id when the session fulfils a plan: the plan is marked done and its name and equipment profile are the defaults. ' +
        `Returns the workout with workout_exercise_id and set ids for later edits.\n\n${SET_HELP}`,
      inputSchema: LogWorkoutInput,
    },
    async (args) => run(async () => {
      const logged = await logWorkout(ctx.db, ctx.userId, args, ctx.now());
      // Strava: a session the athlete told Claude about goes up like one logged in the app (src/strava/hooks.ts).
      await afterWorkoutLogged(ctx.env, ctx.userId, logged.workout.id, ctx.waitUntil);
      return logged;
    }),
  );

  server.registerTool(
    'update_workout',
    {
      title: 'Update workout',
      description:
        'Changes a logged workout: name, started_at, ended_at, notes, equipment_profile (id or name; null clears) or planned_workout_id ' +
        '(the new plan is marked done; an unlinked plan is reopened when no other workout fulfils it). Only the fields you pass change. ' +
        'Edit sets with add_sets, update_set and delete_set.',
      inputSchema: UpdateWorkoutInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updateWorkout(ctx.db, ctx.userId, args, ctx.now())),
  );

  server.registerTool(
    'delete_workout',
    {
      title: 'Delete workout',
      description:
        'Deletes a logged workout with all its exercises and sets (they disappear from the app on the next sync and stop counting in recovery). ' +
        'A plan it fulfilled goes back to planned. Confirm with the user first.',
      inputSchema: z.object({ id: z.string().min(1).describe('Workout id from get_workout_history') }),
      annotations: { destructiveHint: true },
    },
    async ({ id }) => run(() => deleteWorkout(ctx.db, ctx.userId, id)),
  );

  server.registerTool(
    'add_sets',
    {
      title: 'Add sets',
      description:
        'Appends sets to a logged workout. Pass workout_exercise_id to add to that exercise entry, or exercise_id to add to the last entry of that exercise ' +
        `(a new entry is added at the end when the workout does not have it). completed_at defaults to the workout end.\n\n${SET_HELP}`,
      inputSchema: AddSetsInput,
    },
    async (args) => run(() => addSets(ctx.db, ctx.userId, args, ctx.now())),
  );

  server.registerTool(
    'update_set',
    {
      title: 'Update set',
      description:
        'Changes one logged set (id from get_workout_history with format "full", or log_workout). Only the fields you pass change; null clears a value. ' +
        'The result must still fit the exercise tracking_type.',
      inputSchema: UpdateSetInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updateSet(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'delete_set',
    {
      title: 'Delete set',
      description: 'Deletes one logged set. When it was the last set of its exercise entry, the entry is removed from the workout too.',
      inputSchema: z.object({ set_id: z.string().min(1).describe('Set id from get_workout_history (format "full")') }),
      annotations: { destructiveHint: true },
    },
    async ({ set_id }) => run(() => deleteSet(ctx.db, ctx.userId, set_id)),
  );

  server.registerTool(
    'set_trend_exclusion',
    {
      title: 'Set trend exclusion',
      description:
        'Leaves logged exercise entries out of trends, or counts them again. An excluded entry no longer feeds progress, e1RM, PRs, deload checks or next_target ' +
        '(use it for a deliberately light day, a test run, a rehab session or a mis-logged load); its sets still count toward recovery and weekly volume. ' +
        'Pass workout_exercise_ids (from get_workout_history, which shows excluded: true on flagged entries), or exercise_id with an optional from/to range of local dates ' +
        'to flag every entry of that exercise in the range. exclude false counts them again. Returns how many entries changed (entries already in that state are skipped). ' +
        "Ask the athlete before excluding entries they did not mention.",
      inputSchema: SetTrendExclusionInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => setTrendExclusion(ctx.db, ctx.userId, args, ctx.now())),
  );
}
