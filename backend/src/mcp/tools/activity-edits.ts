import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { listActivities } from '../../activities/service';
import { requireLiveRow, writeSyncedRow } from '../../db/server-write';
import { localDate } from '../../lib/time';
import { loadPlanSettings } from '../../plans/settings';
import type { ToolContext } from '../context';
import { run } from '../result';

const SetIntensityInput = z.object({
  activity_id: z.string().min(1).describe('Activity id from get_activities'),
  intensity: z.enum(['light', 'moderate', 'hard']).nullable().describe('null removes the override so heart rate or pace decide again'),
});

async function setActivityIntensity(ctx: ToolContext, input: z.infer<typeof SetIntensityInput>) {
  const row = await requireLiveRow(ctx.db, ctx.userId, 'activities', input.activity_id,
    `activity '${input.activity_id}' not found; call get_activities(from, to) to list activity ids`);
  await writeSyncedRow(ctx.db, ctx.userId, 'activities', { ...row, intensity_override: input.intensity });
  const { timezone } = await loadPlanSettings(ctx.db, ctx.userId);
  const day = localDate(row.started_at as string, timezone);
  const activity = (await listActivities(ctx.db, ctx.userId, day, day, ctx.now())).find((a) => a.id === input.activity_id) ?? null;
  return { activity };
}

export function registerActivityEditTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'set_activity_intensity',
    {
      title: 'Set activity intensity',
      description:
        'Overrides how hard an imported activity was (light, moderate or hard), for example when heart rate was missing or wrong. ' +
        'The override replaces the computed intensity in recovery load (load_method becomes override). null removes it. Returns the activity with its new set_equivalents.',
      inputSchema: SetIntensityInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => setActivityIntensity(ctx, args)),
  );
}
