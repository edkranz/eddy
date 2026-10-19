import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { ApiError } from '../../lib/errors';
import { setSkillGoals } from '../../skills/goals';
import { getSkillProgress, listAvailableSkills, listGoalProgress } from '../../skills/service';
import type { ToolContext } from '../context';
import { run } from '../result';

/** Spec §9: an unknown id answers with "did you mean" (the REST error keeps the suggestions in `details`). */
async function withSuggestions<T>(fn: () => Promise<T>): Promise<T> {
  try {
    return await fn();
  } catch (e) {
    const suggestions = e instanceof ApiError ? (e.details as { suggestions?: string[] } | undefined)?.suggestions ?? [] : [];
    if (!(e instanceof ApiError) || suggestions.length === 0) throw e;
    throw new ApiError(e.status, e.code, `${e.message}; did you mean ${suggestions.map((s) => `'${s}'`).join(' or ')}?`, e.details);
  }
}

export function registerSkillsTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_skill_progress',
    {
      title: 'Get skill progress',
      description:
        'Skill-tree progress for calisthenics and flexibility goals. With skill_id: the whole ladder (steps, unlock criteria, statuses done/current/next/locked), the current step, the best recent performance against the unlock criterion over the last 3 sessions, progress_pct, ready_to_advance (criterion met in 2 of the last 3 sessions), stalled (no improvement for 3+ weeks), trend, measurement history for flexibility skills and advances_14d. A criterion\'s RIR figure is coaching advice: a set that reaches the target counts whatever its RIR. Without skill_id: every active goal plus the catalogue of available skills. The engine never advances a step by itself: when ready_to_advance is true, program the next step and call set_skill_goals.',
      inputSchema: z.object({
        skill_id: z
          .string()
          .max(100)
          .optional()
          .describe('Skill id, e.g. "planche" or "front-splits-left". Omit to list all active goals and the skill catalogue.'),
      }),
      annotations: { readOnlyHint: true },
    },
    async ({ skill_id }) =>
      run(() =>
        withSuggestions(async () => {
          const now = ctx.now();
          if (skill_id) return getSkillProgress(ctx.db, ctx.userId, skill_id, now);
          const [goals, available] = await Promise.all([listGoalProgress(ctx.db, ctx.userId, now), listAvailableSkills(ctx.db)]);
          return { as_of: new Date(now).toISOString(), goals, available_skills: available };
        }),
      ),
  );

  server.registerTool(
    'set_skill_goals',
    {
      title: 'Set skill goals',
      description:
        'Create, update or pause skill goals, one entry per skill. Omit current_step_id to keep the current step. A new goal without one starts where the last 56 days of workouts already are: past every step whose criterion was met in a workout (sets of the step exercise or its alternates), else at the first step. active=false pauses a goal. Returns the goals and non-blocking warnings when a step moves 2+ steps at once or advances twice within 14 days (straight-arm tendons adapt slowly; hold each step about 2 weeks). The app picks the change up on its next sync.',
      inputSchema: z.object({
        goals: z
          .array(
            z.object({
              skill_id: z.string().max(100),
              current_step_id: z.string().max(100).optional(),
              active: z.boolean().optional(),
            }),
          )
          .min(1)
          .max(30),
      }),
      annotations: { idempotentHint: true },
    },
    async ({ goals }) => run(() => withSuggestions(() => setSkillGoals(ctx.db, ctx.userId, goals, ctx.now()))),
  );
}
