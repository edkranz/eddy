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
        "Saves what the user tells you about how they want to train, so future plans respect it: goals, days_per_week, session_minutes, notes (the athlete's own words only: never your judgement, and anything with a structured home goes there instead), coach_notes (the coach's judgement that has no structured field and no deterministic check, up to 3000 characters; replaces the whole text, so read it via get_settings first; a longer text is rejected, and lines that look like per-exercise rules, schedule, limitations, dated tasks or equipment come back in coach_notes_warnings) and preferred_training_time (HH:MM local time, used to project recovery). Only the fields you pass change; the other fields are kept. The morning_plan prompt and get_planning_instructions include them.",
      inputSchema: SetPreferencesInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => setTrainingPreferences(ctx.db, ctx.userId, args)),
  );
}
