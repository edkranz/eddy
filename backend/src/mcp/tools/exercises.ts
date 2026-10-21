import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { loadCatalog } from '../../exercises/catalog';
import { getExerciseProgress } from '../../exercises/progress-service';
import { requireExercise } from '../../exercises/resolve';
import { searchExercises } from '../../exercises/search';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerExerciseTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'search_exercises',
    {
      title: 'Search exercises',
      description:
        'Finds exercise ids. All filters are optional and combine with AND. q is matched against names and aliases, tolerating plurals, hyphens, small typos and abbreviations (rdl, ohp, db, bb, kb, hspu); best matches come first and exercises the user has logged rank higher. muscle is a canonical muscle id: chest, front_delts, side_delts, rear_delts, serratus, lats, upper_back, traps, lower_back, neck, biceps, triceps, forearms, abs, obliques, hip_flexors, glutes, quads, hamstrings, adductors, abductors, calves. equipment is one of barbell, ez_bar, dumbbell, kettlebell, cable, machine, bands, medicine_ball, exercise_ball, foam_roller, bench, pull_up_bar, dip_bars, rings, parallettes, squat_rack, box, back_extension_bench, ghd, landmine, sled, trap_bar, suspension_trainer, other, or "bodyweight" for exercises that need none. category is strength, calisthenics, stretch, mobility or cardio. equipment_profile (an equipment profile id or name, see list_equipment_profiles) keeps only exercises doable with the equipment in that profile, counting alternative equipment sets. Exercises the athlete avoids (set_exercise_settings preference "avoid") are left out unless include_avoided is true; preferred ones lead their match tier. Returns up to limit results (default 20, max 50) with primary and secondary muscles, equipment_alternatives (other equipment sets that also work; an empty set is body weight), the preference of the athlete, and a note with the closest names when nothing matches.',
      inputSchema: z.object({
        q: z.string().max(200).optional(),
        muscle: z.string().max(64).optional(),
        equipment: z.string().max(64).optional(),
        category: z.string().max(64).optional(),
        equipment_profile: z.string().max(80).optional().describe('Equipment profile id or name; only exercises doable with it'),
        include_avoided: z.boolean().optional().describe('true: also return exercises the athlete avoids (marked preference "avoid")'),
        limit: z.number().int().min(1).max(50).optional(),
      }),
      annotations: { readOnlyHint: true },
    },
    async ({ equipment_profile, include_avoided, ...args }) =>
      run(() => searchExercises(ctx.db, ctx.userId, { ...args, equipmentProfile: equipment_profile, includeAvoided: include_avoided })),
  );

  server.registerTool(
    'get_exercise_progress',
    {
      title: 'Get exercise progress',
      description:
        "One exercise's progress: e1RM series (Epley, sets of 10 reps or fewer), best sets, personal records and weekly volume in kg. Entries the athlete excluded from trends (set_trend_exclusion) are left out. Use it to choose loads and check whether a lift is progressing.",
      inputSchema: z.object({ exercise_id: z.string().min(1).describe('Exercise id from search_exercises or get_workout_history') }),
      annotations: { readOnlyHint: true },
    },
    async ({ exercise_id }) =>
      run(async () => {
        const exercise = requireExercise(exercise_id, await loadCatalog(ctx.db, ctx.userId));
        return { name: exercise.name, ...(await getExerciseProgress(ctx.db, ctx.userId, exercise.id)) };
      }),
  );
}
