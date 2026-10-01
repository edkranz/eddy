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
    expect(instructions).toContain('variant_group');
    expect(instructions).toContain('rationale');
    expect(instructions).toContain('eddy://docs/training-science');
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
