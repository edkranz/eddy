import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { writeSyncedRow } from '../../db/server-write';
import { loadCatalog } from '../../exercises/catalog';
import { requireExercise } from '../../exercises/resolve';
import { getGtgProgram, listGtgPrograms, listGtgSets } from '../../gtg/repo';
import { ApiError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { localDate } from '../../lib/time';
import { loadPlanSettings } from '../../plans/settings';
import { deleteSkillGoal, LogSkillMeasurementInput, logSkillMeasurement } from '../../skills/manage';
import type { ToolContext } from '../context';
import { run } from '../result';

const LogGtgSetInput = z.object({
  program_id: z.string().min(1).optional().describe('GTG program id from get_gtg_summary'),
  exercise_id: z.string().min(1).optional().describe("Instead of program_id: the exercise of one of the user's GTG programs"),
  reps: z.number().int().min(0).max(100).optional().describe('Reps done; defaults to the program reps_per_set. 0 logs a skipped prompt'),
  skipped: z.boolean().optional().describe('true to log a skipped prompt (reps 0)'),
  at: z.string().datetime({ offset: true }).optional().describe('When; defaults to now'),
});
type LogGtgSetInput = z.infer<typeof LogGtgSetInput>;

async function logGtgSet(ctx: ToolContext, input: LogGtgSetInput) {
  let program;
  if (input.program_id) {
    program = await getGtgProgram(ctx.db, ctx.userId, input.program_id);
    if (!program) throw new ApiError(404, 'not_found', `GTG program '${input.program_id}' not found; call get_gtg_summary to list program ids`);
  } else if (input.exercise_id) {
    const exercise = requireExercise(input.exercise_id, await loadCatalog(ctx.db, ctx.userId));
    const programs = (await listGtgPrograms(ctx.db, ctx.userId)).filter((p) => p.exercise_id === exercise.id);
    program = programs.find((p) => p.active) ?? programs[0];
    if (!program) throw new ApiError(404, 'not_found', `there is no GTG program for '${exercise.id}'; create one with create_gtg_program or pass program_id`);
  } else {
    throw new ApiError(400, 'bad_request', 'pass program_id (from get_gtg_summary) or exercise_id');
  }
  const skipped = input.skipped === true || input.reps === 0;
  const reps = skipped ? 0 : (input.reps ?? program.reps_per_set);
  const at = input.at ? new Date(input.at).toISOString() : new Date(ctx.now()).toISOString();
  const row = await writeSyncedRow(ctx.db, ctx.userId, 'gtg_sets', {
    id: uuidv7(), program_id: program.id, exercise_id: program.exercise_id, reps, status: skipped ? 'skipped' : 'done', at,
  });
  const { timezone } = await loadPlanSettings(ctx.db, ctx.userId);
  const day = localDate(at, timezone);
  const sameDay = (await listGtgSets(ctx.db, ctx.userId, new Date(Date.parse(at) - 2 * 86_400_000).toISOString()))
    .filter((s) => s.program_id === program.id && s.status === 'done' && localDate(s.at, timezone) === day);
  return {
    set: { id: row.id, program_id: program.id, exercise_id: program.exercise_id, reps, status: row.status, at },
    day: { date: day, sets: sameDay.length, reps: sameDay.reduce((n, s) => n + s.reps, 0) },
  };
}

export function registerSkillLoggingTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'log_skill_measurement',
    {
      title: 'Log skill measurement',
      description:
        'Records a flexibility measurement (e.g. knee_to_wall 9 cm, hip-to-floor, hold time) for a skill goal. metric, unit and step default to ' +
        "the goal's current step criterion. Returns progress_pct and ready_to_advance; the engine never advances a step by itself.",
      inputSchema: LogSkillMeasurementInput,
    },
    async (args) => run(() => logSkillMeasurement(ctx.db, ctx.userId, args, ctx.now())),
  );

  server.registerTool(
    'delete_skill_goal',
    {
      title: 'Delete skill goal',
      description: 'Removes the goal for a skill (logged sets and measurements stay). To pause a goal instead, use set_skill_goals with active=false.',
      inputSchema: z.object({ skill_id: z.string().min(1).max(100) }),
      annotations: { destructiveHint: true },
    },
    async ({ skill_id }) => run(() => deleteSkillGoal(ctx.db, ctx.userId, skill_id)),
  );

  server.registerTool(
    'log_gtg_set',
    {
      title: 'Log grease-the-groove set',
      description:
        'Logs one GTG set the user did (or skipped) outside the app prompt. Pass program_id or exercise_id; reps default to the program reps_per_set. ' +
        'Returns the done sets and reps for that local day.',
      inputSchema: LogGtgSetInput,
    },
    async (args) => run(() => logGtgSet(ctx, args)),
  );
}
