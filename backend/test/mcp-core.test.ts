import { createExecutionContext, env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { z } from 'zod';
import { ApiError } from '../src/lib/errors';
import { mcpApiHandler } from '../src/mcp/handler';
import { run } from '../src/mcp/result';
import { createTestUser } from './helpers';
import { connectDirect } from './mcp-harness';
import { BASE } from './m4-fixtures';

describe('Eddy MCP server', () => {
  it('announces itself with instructions', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    expect(client.getServerVersion()).toMatchObject({ name: 'eddy', version: '1.0.0' });
    const instructions = client.getInstructions() ?? '';
    expect(instructions).toContain('Call get_training_state first');
    expect(instructions).toContain('max_test_due');
    expect(instructions).toContain('variant_group');
    expect(instructions).toContain('rationale');
    expect(instructions).toContain('eddy://docs/training-science');
    // Notifications §6.6: plan times and the app's GTG hold.
    expect(instructions).toContain('set start_time (local HH:MM)');
    expect(instructions).toContain('Never guess a time');
    expect(instructions).toContain('update_gtg_program(paused_until)');
    await client.close();
  });

  it('mentions the v1.1 editing tools and registers every one of them', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    expect(client.getInstructions() ?? '').toContain('log_workout records a finished session');
    const { tools } = await client.listTools();
    const names = new Set(tools.map((t) => t.name));
    const v11 = [
      'log_workout', 'update_workout', 'delete_workout', 'add_sets', 'update_set', 'delete_set',
      'get_settings', 'update_settings',
      'get_body_measurements', 'log_body_measurement', 'delete_body_measurement',
      'update_food_log', 'delete_food_log', 'create_custom_food', 'update_custom_food', 'delete_custom_food',
      'list_saved_meals', 'create_saved_meal', 'delete_saved_meal', 'log_saved_meal',
      'log_skill_measurement', 'delete_skill_goal', 'log_gtg_set',
      'create_equipment_profile', 'update_equipment_profile', 'delete_equipment_profile', 'set_today_equipment_profile',
      'get_muscle_params', 'set_muscle_override', 'reset_muscle_override',
      'delete_routine', 'create_routine_folder', 'rename_routine_folder', 'delete_routine_folder',
      'create_custom_exercise', 'update_custom_exercise', 'delete_custom_exercise',
      'set_activity_intensity',
    ];
    expect(v11.filter((n) => !names.has(n))).toEqual([]);
    for (const t of tools.filter((x) => x.name.startsWith('delete_'))) expect(t.annotations?.destructiveHint, t.name).toBe(true);
    for (const t of tools.filter((x) => /^(get|list)_/.test(x.name))) expect(t.annotations?.readOnlyHint, t.name).toBe(true);
    await client.close();
  });

  it('refuses requests that reach the handler without auth props', async () => {
    const res = await mcpApiHandler.fetch(new Request(`${BASE()}/mcp`, { method: 'POST', body: '{}' }), env, createExecutionContext());
    expect(res.status).toBe(401);
  });
});

describe('run()', () => {
  it('wraps data as JSON text', async () => {
    expect(await run(async () => ({ a: 1 }))).toEqual({ content: [{ type: 'text', text: '{"a":1}' }] });
  });
  it('turns ApiError into its actionable message', async () => {
    const r = await run(async () => { throw new ApiError(404, 'not_found', "planned workout 'x' not found; call get_planned_workouts"); });
    expect(r).toEqual({ content: [{ type: 'text', text: "planned workout 'x' not found; call get_planned_workouts" }], isError: true });
  });
  it('lists zod issues by path', async () => {
    const r = await run(async () => z.object({ date: z.string().min(10) }).parse({ date: 'x' }));
    expect(r.isError).toBe(true);
    expect((r.content[0] as { text: string }).text).toMatch(/^invalid arguments: date: /);
  });
  it('hides unexpected errors', async () => {
    const r = await run(async () => { throw new Error('D1_ERROR: secret detail'); });
    expect((r.content[0] as { text: string }).text).not.toContain('secret');
    expect(r.isError).toBe(true);
  });
});
