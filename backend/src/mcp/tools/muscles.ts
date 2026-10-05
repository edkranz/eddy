import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { getMuscleParams, resetMuscleOverride, SetMuscleOverrideInput, setMuscleOverride } from '../../settings/muscles';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerMuscleTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_muscle_params',
    {
      title: 'Get muscle parameters',
      description:
        "The recovery model's per-muscle parameters: reference values, the user's override (if any) and the effective values the engine uses " +
        '(tau_h recovery time constant, capacity_c fatigue capacity, weekly hard-set targets; tau_h_with_status applies the training status multiplier). ' +
        'Omit muscle_id for all 22 muscles.',
      inputSchema: z.object({ muscle_id: z.string().min(1).optional() }),
      annotations: { readOnlyHint: true },
    },
    async ({ muscle_id }) => run(() => getMuscleParams(ctx.db, ctx.userId, muscle_id)),
  );

  server.registerTool(
    'set_muscle_override',
    {
      title: 'Set muscle override',
      description:
        "Overrides a muscle's recovery parameters or weekly targets (e.g. a muscle that recovers slowly, or a priority muscle with higher targets). " +
        'Only the fields you pass change; null resets that field to the reference. Use sparingly and explain the change to the user.',
      inputSchema: SetMuscleOverrideInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => setMuscleOverride(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'reset_muscle_override',
    {
      title: 'Reset muscle override',
      description: 'Removes the override for a muscle (or "all" muscles) so the reference values apply again.',
      inputSchema: z.object({ muscle_id: z.string().min(1).describe('Muscle id, or "all"') }),
      annotations: { destructiveHint: true, idempotentHint: true },
    },
    async ({ muscle_id }) => run(() => resetMuscleOverride(ctx.db, ctx.userId, muscle_id)),
  );
}
