import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { CreateRoutineInput, createRoutine, listRoutines, UpdateRoutineInput, updateRoutine } from '../../routines/service';
import type { ToolContext } from '../context';
import { TEMPLATE_DOC_HELP } from '../doc-help';
import { run } from '../result';

export function registerRoutineTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'list_routines',
    {
      title: 'List routines',
      description: "The user's saved routines (reusable workout templates) with their folders and TemplateDocs. Reuse or adapt them when planning.",
      inputSchema: z.object({}),
      annotations: { readOnlyHint: true },
    },
    async () => run(() => listRoutines(ctx.db, ctx.userId)),
  );

  server.registerTool(
    'create_routine',
    {
      title: 'Create routine',
      description: `Saves a reusable routine that the user can start from the Train tab. Use it for programs the user will repeat. For a one-day plan, use create_planned_workout.\n\n${TEMPLATE_DOC_HELP}`,
      inputSchema: CreateRoutineInput,
    },
    async (args) => run(() => createRoutine(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'update_routine',
    {
      title: 'Update routine',
      description: `Changes a routine. Only the fields you pass change. A new doc replaces the old one completely.\n\n${TEMPLATE_DOC_HELP}`,
      inputSchema: UpdateRoutineInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updateRoutine(ctx.db, ctx.userId, args)),
  );
}
