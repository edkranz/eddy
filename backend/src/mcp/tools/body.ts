import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { deleteBodyMeasurement, GetMeasurementsInput, getBodyMeasurements, LogMeasurementInput, logBodyMeasurement } from '../../workouts/body';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerBodyTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_body_measurements',
    {
      title: 'Get body measurements',
      description:
        'Body weight, body fat and circumferences (waist, chest, hips, neck, arm, thigh, calf), newest first, with the latest value per kind. ' +
        "Filter by kind and by local dates (user's timezone). Values are kg, % or cm.",
      inputSchema: GetMeasurementsInput,
      annotations: { readOnlyHint: true },
    },
    async (args) => run(() => getBodyMeasurements(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'log_body_measurement',
    {
      title: 'Log body measurement',
      description:
        'Records one measurement. weight sets the protein target (protein_g_per_kg × latest weight). lb and in are converted to kg and cm. ' +
        'Ranges: weight 20-400 kg, body_fat 2-70 %, circumferences 10-300 cm.',
      inputSchema: LogMeasurementInput,
    },
    async (args) => run(() => logBodyMeasurement(ctx.db, ctx.userId, args, ctx.now())),
  );

  server.registerTool(
    'delete_body_measurement',
    {
      title: 'Delete body measurement',
      description: 'Deletes one measurement (id from get_body_measurements).',
      inputSchema: z.object({ id: z.string().min(1) }),
      annotations: { destructiveHint: true },
    },
    async ({ id }) => run(() => deleteBodyMeasurement(ctx.db, ctx.userId, id)),
  );
}
