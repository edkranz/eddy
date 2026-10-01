import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { listEquipmentProfiles } from '../../profiles/service';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerProfileTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'list_equipment_profiles',
    {
      title: 'List equipment profiles',
      description:
        'The places the user trains (for example Gym, Home, Nothing), each with its equipment list and default_weekdays (ISO weekdays, 1 = Monday). Pass a profile id or name as equipment_profile when you create a plan. Eddy then warns about exercises that need equipment the profile lacks.',
      inputSchema: z.object({}),
      annotations: { readOnlyHint: true },
    },
    async () => run(async () => ({ equipment_profiles: await listEquipmentProfiles(ctx.db, ctx.userId) })),
  );
}
