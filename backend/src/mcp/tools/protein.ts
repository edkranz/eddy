import type { McpServer } from '@modelcontextprotocol/server';
import { foodsDepsFrom } from '../../foods/routes';
import { GetProteinLogInput, LogFoodInput, getProteinLog, logFood } from '../../foods/protein-service';
import type { FoodsDeps } from '../../foods/service';
import type { ToolContext } from '../context';
import { run } from '../result';

const LOG_FOOD_DESCRIPTION = [
  "Log food for protein tracking. You do the parsing: split the user's description into items.",
  'For each item give `name` (specific: "chicken breast, grilled", "Greek yoghurt, plain") and `grams` (convert',
  'household measures yourself: 1 large egg ~ 50 g, 1 cup cooked rice ~ 160 g, 1 scoop whey ~ 30 g).',
  'If the user states the protein directly ("a 30 g protein shake"), pass `protein_g` instead: that is a quick add.',
  'Pass `food_id` from an earlier result to reuse the exact food. Foods are matched against Eddy\'s food database',
  '(Australian Food Composition Database when installed, the user\'s custom foods), then Open Food Facts, then USDA;',
  'the response echoes the matched `food_name` and `food_source`: tell the user what was matched. Only confident',
  'matches are logged (every word of the name found, not a mixed dish, plausible nutrients); otherwise the error',
  'lists candidates with food_id and why each is doubtful, so pick one, rephrase, or use create_custom_food.',
  'Use `dry_run: true` to preview matches when unsure. If any item cannot be resolved, nothing is saved and the',
  'error says how to fix it.',
  '`at` defaults to now. Eddy tracks protein only, never calories.',
].join(' ');

const GET_PROTEIN_LOG_DESCRIPTION =
  'Protein eaten per local day (user time zone) with entries, the daily target (g/kg x latest body weight; null ' +
  'without a weight) and the average over logged days. Defaults to the last 7 days including today; max 92 days.';

function deps(ctx: ToolContext): FoodsDeps {
  return { ...foodsDepsFrom(ctx.env, ctx.userId), db: ctx.db, now: () => new Date(ctx.now()).toISOString() };
}

export function registerProteinTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'log_food',
    { title: 'Log food (protein)', description: LOG_FOOD_DESCRIPTION, inputSchema: LogFoodInput },
    async (args) => run(() => logFood(deps(ctx), args)),
  );
  server.registerTool(
    'get_protein_log',
    {
      title: 'Protein log',
      description: GET_PROTEIN_LOG_DESCRIPTION,
      inputSchema: GetProteinLogInput,
      annotations: { readOnlyHint: true },
    },
    async (args) => run(() => getProteinLog(deps(ctx), args)),
  );
}
