import { afterEach, describe, it, expect, vi } from 'vitest';
import { env } from 'cloudflare:test';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

afterEach(() => vi.restoreAllMocks());

describe('MCP protein tools', () => {
  it('lists both tools with Claude-facing descriptions, and the instructions mention them', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const { tools } = await client.listTools();
    const names = tools.map((t) => t.name);
    expect(names).toEqual(expect.arrayContaining(['log_food', 'get_protein_log']));
    expect(tools.find((t) => t.name === 'log_food')!.description).toMatch(/split/i);
    expect(tools.find((t) => t.name === 'get_protein_log')?.annotations?.readOnlyHint).toBe(true);
    expect(client.getInstructions() ?? '').toContain('log_food');
    await client.close();
  });

  it('log_food quick add returns totals as JSON', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const body = await callJson<{ total_protein_g: number; today: { today_g: number } }>(
      client, 'log_food', { items: [{ name: '30 g protein shake', protein_g: 30 }] });
    expect(body.total_protein_g).toBe(30);
    expect(body.today.today_g).toBeGreaterThanOrEqual(30);
    const row = await env.DB.prepare('SELECT user_id, server_seq FROM food_logs WHERE user_id = ?').bind(userId).first<{ user_id: string; server_seq: number }>();
    expect(row?.server_seq).toBeGreaterThan(0);
    await client.close();
  });

  it('log_food returns an actionable error when nothing matches', async () => {
    const { userId } = await createTestUser(env);
    vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) =>
      new Response(JSON.stringify(new URL(input.toString()).host === 'api.nal.usda.gov' ? { foods: [] } : { hits: [] })));
    const client = await connectDirect(userId);
    expect(await callError(client, 'log_food', { items: [{ name: 'xqzvtt wobble', grams: 100 }] })).toMatch(/no food matches 'xqzvtt wobble'/);
    await client.close();
  });

  it('get_protein_log returns days and rejects bad dates', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    expect((await callJson<{ days: unknown[] }>(client, 'get_protein_log', {})).days).toHaveLength(7);
    await expect(callError(client, 'get_protein_log', { from: '30/09/2026' })).resolves.toBeTruthy();
    await client.close();
  });
});
