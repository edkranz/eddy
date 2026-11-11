import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import {
  CreateProfileInput, createEquipmentProfile, deleteEquipmentProfile, UpdateProfileInput, updateEquipmentProfile,
} from '../../profiles/service';
import { SetTodayProfileInput, setTodayEquipmentProfile } from '../../settings/service';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerEquipmentTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'create_equipment_profile',
    {
      title: 'Create equipment profile',
      description:
        'Adds a place the user trains with its equipment and the ISO weekdays it is the default for. Names are unique (case-insensitive). ' +
        'Common names are normalised ("Pull-up bar" → pull_up_bar, "dumbbells" → dumbbell); "bodyweight" means no equipment.',
      inputSchema: CreateProfileInput,
    },
    async (args) => run(() => createEquipmentProfile(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'update_equipment_profile',
    {
      title: 'Update equipment profile',
      description: 'Renames a profile or replaces its equipment list, default_weekdays or available_loads (the cable stacks and dumbbells that really exist; next_target and plan warnings use them). Only the fields you pass change.',
      inputSchema: UpdateProfileInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updateEquipmentProfile(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'delete_equipment_profile',
    {
      title: 'Delete equipment profile',
      description: 'Deletes an equipment profile. Logged workouts and plans keep their history. Confirm with the user first.',
      inputSchema: z.object({ profile: z.string().min(1).describe('Profile id or name from list_equipment_profiles') }),
      annotations: { destructiveHint: true },
    },
    async ({ profile }) => run(() => deleteEquipmentProfile(ctx.db, ctx.userId, profile)),
  );

  server.registerTool(
    'set_today_equipment_profile',
    {
      title: "Set today's equipment profile",
      description:
        "Picks where the user trains today (or on `date`). The pick syncs to the app's Today screen and becomes get_training_state.equipment_profile_today " +
        'for that local date; on other days the default_weekdays rule applies. profile null clears the pick.',
      inputSchema: SetTodayProfileInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => setTodayEquipmentProfile(ctx.db, ctx.userId, args, ctx.now())),
  );
}
