import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { getSettings, UpdateSettingsInput, updateSettings } from '../../settings/service';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerSettingsTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_settings',
    {
      title: 'Get settings',
      description:
        "The user's Eddy settings: units, timezone, sex, birth_year, training_status, preferred_training_time, hr_rest, hr_max, protein_g_per_kg, " +
        'bar_kg, dumbbell_increment_kg (per dumbbell; dumbbell weights are logged as the total of both), plates (per side), bands, default_rest_s, preferences, today_profile (the profile picked for a date) and equipment_profile_today ' +
        '({ id, name, source: picked|weekday } or null).',
      inputSchema: z.object({}),
      annotations: { readOnlyHint: true },
    },
    async () => run(() => getSettings(ctx.db, ctx.userId, ctx.now())),
  );

  server.registerTool(
    'update_settings',
    {
      title: 'Update settings',
      description:
        'Changes Eddy settings; only the fields you pass change and the app picks them up on its next sync. timezone must be an IANA name; ' +
        'protein_g_per_kg is 1.2-2.2; dumbbell_increment_kg is kg per dumbbell (above 0, at most 10); hr_rest 30-120 and hr_max 100-230 bpm (hr_rest below hr_max); plates and bands replace their lists; ' +
        'preferences merge (null removes a key). Confirm changes with the user before making them. Change today\'s equipment profile with set_today_equipment_profile.',
      inputSchema: UpdateSettingsInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updateSettings(ctx.db, ctx.userId, args, ctx.now())),
  );
}
