import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import {
  CreateRoutineInput, createRoutine, createRoutineFolder, deleteRoutine, deleteRoutineFolder, listRoutines, renameRoutineFolder,
  UpdateRoutineInput, updateRoutine,
} from '../../routines/service';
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

  server.registerTool(
    'delete_routine',
    {
      title: 'Delete routine',
      description: 'Deletes a saved routine (id or exact name from list_routines). Logged workouts keep their history. Confirm with the user first.',
      inputSchema: z.object({ routine: z.string().min(1).describe('Routine id or name') }),
      annotations: { destructiveHint: true },
    },
    async ({ routine }) => run(() => deleteRoutine(ctx.db, ctx.userId, routine)),
  );

  const FolderName = z.string().trim().min(1).max(80);

  server.registerTool(
    'create_routine_folder',
    {
      title: 'Create routine folder',
      description: 'Adds a folder for routines (names are unique). Put routines in it with create_routine or update_routine(folder_id).',
      inputSchema: z.object({ name: FolderName }),
    },
    async ({ name }) => run(() => createRoutineFolder(ctx.db, ctx.userId, name)),
  );

  server.registerTool(
    'rename_routine_folder',
    {
      title: 'Rename routine folder',
      description: 'Renames a routine folder (id or exact name from list_routines).',
      inputSchema: z.object({ folder: z.string().min(1).describe('Folder id or name'), name: FolderName }),
      annotations: { idempotentHint: true },
    },
    async ({ folder, name }) => run(() => renameRoutineFolder(ctx.db, ctx.userId, folder, name)),
  );

  server.registerTool(
    'delete_routine_folder',
    {
      title: 'Delete routine folder',
      description:
        'Deletes a routine folder. Its routines move out of the folder, or are deleted too with delete_routines=true. Confirm with the user first.',
      inputSchema: z.object({ folder: z.string().min(1).describe('Folder id or name'), delete_routines: z.boolean().default(false) }),
      annotations: { destructiveHint: true },
    },
    async ({ folder, delete_routines }) => run(() => deleteRoutineFolder(ctx.db, ctx.userId, folder, delete_routines)),
  );
}
