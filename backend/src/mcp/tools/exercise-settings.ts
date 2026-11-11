import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { loadCatalog } from '../../exercises/catalog';
import { assertKnownExercises } from '../../exercises/resolve';
import {
  exerciseSettingsToWire, listExerciseSettings, SetExerciseSettingsInput, setExerciseSettings,
} from '../../exercises/settings';
import { SUPPRESSIBLE_CODES } from '../../shared/exercise-settings';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerExerciseSettingsTools(server: McpServer, ctx: ToolContext): void {
  const assertKnown = async (id: string) => assertKnownExercises([id], await loadCatalog(ctx.db, ctx.userId));

  server.registerTool(
    'get_exercise_settings',
    {
      title: 'Get exercise settings',
      description:
        "The athlete's per-exercise rules: rep range, load step, ignore_next_target, suppressed warnings, avoid or prefer, the max-test interval and the reason. " +
        'Omit exercise_id for every exercise that has a rule (get_training_state also lists them as exercise_settings). Respect these when you plan.',
      inputSchema: z.object({ exercise_id: z.string().min(1).optional().describe('One exercise id; omit for all') }),
      annotations: { readOnlyHint: true },
    },
    async ({ exercise_id }) => run(async () => {
      if (exercise_id !== undefined) await assertKnown(exercise_id);
      return { exercise_settings: (await listExerciseSettings(ctx.db, ctx.userId, exercise_id)).map(exerciseSettingsToWire) };
    }),
  );

  server.registerTool(
    'set_exercise_settings',
    {
      title: 'Set exercise settings',
      description:
        'Sets rules for one exercise (catalogue id or a custom exercise id) instead of writing them into coach_notes. Only the fields you pass change; null clears a field. ' +
        'reps_min and reps_max set the rep range for double progression; load_increment_kg the smallest load step; preference "avoid" or "prefer" steers planning; ' +
        'max_test_interval_days (7-56) asks the app to remind the athlete to max-test it. ' +
        "ignore_next_target (stop showing a next target) and suppress_warnings (switch off a warning for this exercise) need the athlete's confirmation and a reason naming why: " +
        'ask first, then pass reason (at most 300 characters) in the same call that turns ignore_next_target on or adds a suppressed code (an earlier reason is not reused), for example "Athlete confirmed: returning from a layoff, loads are deliberately light". ' +
        `Only these codes can be suppressed: ${SUPPRESSIBLE_CODES.join(', ')}. Safety warnings such as under_recovered and limitation cannot be suppressed. ` +
        "The athlete's own standing form note for the exercise (athlete_note: how they do it right now) is theirs to write: read it, then pass acknowledge_athlete_note true once you have taken it into account, or clear_athlete_note true when it no longer applies. " +
        'When every field is cleared the rule is removed. The result is the stored settings, or null with deleted true when the rule was removed.',
      inputSchema: SetExerciseSettingsInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(async () => {
      await assertKnown(args.exercise_id);
      const settings = await setExerciseSettings(ctx.db, ctx.userId, args, ctx.now());
      return settings ? { settings: exerciseSettingsToWire(settings) } : { settings: null, deleted: true };
    }),
  );
}
