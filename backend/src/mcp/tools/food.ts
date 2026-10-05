import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import {
  CreateCustomFoodInput, createCustomFood, CreateSavedMealInput, createSavedMeal, deleteCustomFood, deleteFoodLog, deleteSavedMeal,
  listSavedMeals, LogSavedMealInput, logSavedMeal, UpdateCustomFoodInput, updateCustomFood, UpdateFoodLogInput, updateFoodLog,
} from '../../foods/manage-service';
import { foodsDepsFrom } from '../../foods/routes';
import type { FoodsDeps } from '../../foods/service';
import type { ToolContext } from '../context';
import { run } from '../result';

function deps(ctx: ToolContext): FoodsDeps {
  return { ...foodsDepsFrom(ctx.env, ctx.userId), db: ctx.db, now: () => new Date(ctx.now()).toISOString() };
}

export function registerFoodTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'update_food_log',
    {
      title: 'Update food log entry',
      description:
        'Corrects one protein log entry (id from get_protein_log). Changing grams recomputes protein_g and kcal from the food (or scales a quick add) ' +
        'unless you pass them. Returns the entry and today\'s protein.',
      inputSchema: UpdateFoodLogInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updateFoodLog(deps(ctx), args, ctx.now())),
  );

  server.registerTool(
    'delete_food_log',
    {
      title: 'Delete food log entry',
      description: 'Deletes one protein log entry (id from get_protein_log). Returns today\'s protein.',
      inputSchema: z.object({ id: z.string().min(1) }),
      annotations: { destructiveHint: true },
    },
    async ({ id }) => run(() => deleteFoodLog(deps(ctx), id, ctx.now())),
  );

  server.registerTool(
    'create_custom_food',
    {
      title: 'Create custom food',
      description:
        'Adds a food to the user\'s own food list (synced to the app; log_food finds it by name). Values per 100 g; servings are named portions.',
      inputSchema: CreateCustomFoodInput,
    },
    async (args) => run(() => createCustomFood(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'update_custom_food',
    {
      title: 'Update custom food',
      description: 'Changes one of the user\'s custom foods (id or exact name). Only the fields you pass change; null clears brand, barcode or kcal.',
      inputSchema: UpdateCustomFoodInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updateCustomFood(ctx.db, ctx.userId, args)),
  );

  server.registerTool(
    'delete_custom_food',
    {
      title: 'Delete custom food',
      description: 'Deletes one of the user\'s custom foods (id or exact name). Past log entries keep their protein.',
      inputSchema: z.object({ food: z.string().min(1).describe('Custom food id or exact name') }),
      annotations: { destructiveHint: true },
    },
    async ({ food }) => run(() => deleteCustomFood(ctx.db, ctx.userId, food)),
  );

  server.registerTool(
    'list_saved_meals',
    {
      title: 'List saved meals',
      description: 'The user\'s saved meals with their items and total protein. Log one with log_saved_meal.',
      inputSchema: z.object({}),
      annotations: { readOnlyHint: true },
    },
    async () => run(() => listSavedMeals(ctx.db, ctx.userId)),
  );

  server.registerTool(
    'create_saved_meal',
    {
      title: 'Create saved meal',
      description:
        'Saves a meal the user eats often. Items are resolved like log_food (name + grams, food_id, or protein_g quick add) and stored with their protein; ' +
        'the response says which food each item matched. Nothing is logged.',
      inputSchema: CreateSavedMealInput,
    },
    async (args) => run(() => createSavedMeal(deps(ctx), args)),
  );

  server.registerTool(
    'delete_saved_meal',
    {
      title: 'Delete saved meal',
      description: 'Deletes a saved meal (id or name). Entries already logged from it stay.',
      inputSchema: z.object({ meal: z.string().min(1).describe('Saved meal id or name') }),
      annotations: { destructiveHint: true },
    },
    async ({ meal }) => run(() => deleteSavedMeal(ctx.db, ctx.userId, meal)),
  );

  server.registerTool(
    'log_saved_meal',
    {
      title: 'Log saved meal',
      description: 'Logs every item of a saved meal (id or name) as protein log entries, scaled by servings (default 1). Returns today\'s protein.',
      inputSchema: LogSavedMealInput,
    },
    async (args) => run(() => logSavedMeal(deps(ctx), args, ctx.now())),
  );
}
