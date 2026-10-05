import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import {
  CreateCustomExerciseInput, createCustomExercise, deleteCustomExercise, UpdateCustomExerciseInput, updateCustomExercise,
} from '../../exercises/custom';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerCustomExerciseTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'create_custom_exercise',
    {
      title: 'Create custom exercise',
      description:
        'Adds an exercise the catalogue lacks (search_exercises first; prefer an existing id). The muscles drive recovery and volume, ' +
        'so give accurate primary and secondary muscles. Returns the new exercise_id (a UUID) and similar existing exercises.',
      inputSchema: CreateCustomExerciseInput,
    },
    async (args) => run(() => createCustomExercise(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'update_custom_exercise',
    {
      title: 'Update custom exercise',
      description: "Changes one of the user's custom exercises (id or exact name). Only the fields you pass change; lists replace the old ones.",
      inputSchema: UpdateCustomExerciseInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updateCustomExercise(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'delete_custom_exercise',
    {
      title: 'Delete custom exercise',
      description:
        "Deletes one of the user's custom exercises (id or exact name). Logged sets keep their history; the result counts routines, " +
        'plans and GTG programs that still use it. Confirm with the user first.',
      inputSchema: z.object({ exercise: z.string().min(1).describe('Custom exercise id or exact name') }),
      annotations: { destructiveHint: true },
    },
    async ({ exercise }) => run(() => deleteCustomExercise(ctx.db, ctx.userId, exercise)),
  );
}
