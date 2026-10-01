import type { McpServer } from '@modelcontextprotocol/server';
import { setTrainingPreferences, SetPreferencesInput } from '../../settings/preferences';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerPreferenceTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'set_training_preferences',
    {
      title: 'Set training preferences',
      description:
        "Saves what the user tells you about how they want to train, so future plans respect it: goals, days_per_week, session_minutes, free-text notes and preferred_training_time (HH:MM local time, used to project recovery). Only the fields you pass change; the other fields are kept. get_training_state and the morning plan read these preferences.",
      inputSchema: SetPreferencesInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => setTrainingPreferences(ctx.db, ctx.userId, args)),
  );
}
