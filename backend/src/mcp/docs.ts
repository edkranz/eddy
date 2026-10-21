import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { ApiError } from '../lib/errors';
import { localDate } from '../lib/time';
import { addDays, isLocalDate } from '../lib/zoned';
import { loadPlanSettings } from '../plans/settings';
import { lintCoachNotes } from '../settings/coach-notes-lint';
import { loadPreferences } from '../settings/preferences';
import type { ToolContext } from './context';
import { TRAINING_SCIENCE_MD } from './generated/training-science';
import { buildMorningPlanPrompt } from './morning-plan';
import { toolError } from './result';

export const TRAINING_SCIENCE_URI = 'eddy://docs/training-science';

/** The plan text, plus the size and lint result of the stored coach notes (notes over the cap still read). */
export async function morningPlan(ctx: ToolContext, date?: string): Promise<{ text: string; coach_notes_length: number; coach_notes_warnings: ReturnType<typeof lintCoachNotes> }> {
  const { timezone } = await loadPlanSettings(ctx.db, ctx.userId);
  const preferences = await loadPreferences(ctx.db, ctx.userId);
  const notes = typeof preferences.coach_notes === 'string' ? preferences.coach_notes : '';
  const today = localDate(new Date(ctx.now()).toISOString(), timezone);
  const target = date === undefined || date === '' ? today : date;
  if (!isLocalDate(target)) throw new ApiError(400, 'bad_request', `date '${date}' must be a local date in YYYY-MM-DD form`);
  return {
    text: buildMorningPlanPrompt(target, addDays(target, 6), target === today, preferences),
    coach_notes_length: notes.length,
    coach_notes_warnings: lintCoachNotes(notes),
  };
}

export async function morningPlanText(ctx: ToolContext, date?: string): Promise<string> {
  return (await morningPlan(ctx, date)).text;
}

const DateArg = z.string().optional().describe('Local date YYYY-MM-DD; defaults to today in the user timezone');

export function registerDocsAndPrompts(server: McpServer, ctx: ToolContext): void {
  server.registerResource(
    'training-science',
    TRAINING_SCIENCE_URI,
    {
      title: 'Eddy training science rules',
      description: 'Evidence-based rules that Eddy and Claude follow: recovery, weekly volume, progression, deloads, grease-the-groove, protein, cardio interference and stretching.',
      mimeType: 'text/markdown',
    },
    async (uri) => ({ contents: [{ uri: uri.href, mimeType: 'text/markdown', text: TRAINING_SCIENCE_MD }] }),
  );

  server.registerPrompt(
    'morning_plan',
    {
      title: 'Morning plan',
      description: "Plan the day's workout in Eddy: read training state, history and preferences, then write a planned workout with a rationale.",
      argsSchema: z.object({ date: DateArg }),
    },
    async ({ date }) => ({ messages: [{ role: 'user', content: { type: 'text', text: await morningPlanText(ctx, date) } }] }),
  );

  server.registerTool(
    'get_planning_instructions',
    {
      title: 'Get planning instructions',
      description: 'Returns the step-by-step planning procedure (the same text as the morning_plan prompt) for a date. Scheduled routines call this, then follow the steps. A second block gives coach_notes_length and coach_notes_warnings (lines of the coach notes that belong in a structured field).',
      inputSchema: z.object({ date: DateArg }),
      annotations: { readOnlyHint: true },
    },
    async ({ date }) => {
      try {
        const { text, ...notes } = await morningPlan(ctx, date);
        // The plan text stays the first block; the second says how long the coach notes are and which lines belong elsewhere.
        return { content: [{ type: 'text', text }, { type: 'text', text: JSON.stringify(notes) }] };
      } catch (e) {
        if (e instanceof ApiError) return toolError(e.message);
        throw e;
      }
    },
  );
}
