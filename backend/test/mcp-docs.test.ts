import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { connectDirect } from './mcp-harness';
import { setUserSettings } from './m4-fixtures';
import type { CallToolResult } from '@modelcontextprotocol/client';

async function setup() {
  const { userId } = await createTestUser(env);
  await setUserSettings(userId, { timezone: 'UTC' });
  return connectDirect(userId);
}

describe('training-science resource', () => {
  it('is listed and readable as markdown', async () => {
    const client = await setup();
    const { resources } = await client.listResources();
    expect(resources.map((r) => r.uri)).toContain('eddy://docs/training-science');
    const read = await client.readResource({ uri: 'eddy://docs/training-science' });
    const content = read.contents[0] as { text: string; mimeType: string };
    expect(content.mimeType).toBe('text/markdown');
    expect(content.text.startsWith('# Training science reference')).toBe(true);
    expect(content.text).toContain('10–20 hard sets per muscle');
  });
});

describe('morning_plan prompt', () => {
  it('builds the plan for a given date', async () => {
    const client = await setup();
    const { prompts } = await client.listPrompts();
    expect(prompts.map((p) => p.name)).toContain('morning_plan');
    const r = await client.getPrompt({ name: 'morning_plan', arguments: { date: '2027-03-01' } });
    const text = (r.messages[0]!.content as { text: string }).text;
    expect(text).toContain('Plan Eddy training for 2027-03-01');
    expect(text).toContain('get_planned_workouts with from = 2027-03-01 and to = 2027-03-07');
    expect(text).toContain('create_planned_workout');
    expect(text).toContain('"v":1');
  });

  it("defaults to today in the user's timezone and rejects bad dates", async () => {
    const client = await setup();
    const today = new Date().toISOString().slice(0, 10);
    const r = await client.getPrompt({ name: 'morning_plan', arguments: {} });
    expect((r.messages[0]!.content as { text: string }).text).toContain(`Plan Eddy training for today, ${today}`);
    await expect(client.getPrompt({ name: 'morning_plan', arguments: { date: 'tomorrow' } })).rejects.toThrow(/YYYY-MM-DD/);
  });

  it('includes the preferences the user saved', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { goals: ['front lever'], session_minutes: 45 } });
    const client = await connectDirect(userId);
    const r = await client.getPrompt({ name: 'morning_plan', arguments: { date: '2026-10-02' } });
    expect((r.messages[0]!.content as { text: string }).text).toContain('My saved preferences: {"goals":["front lever"],"session_minutes":45}');
  });

  it('get_planning_instructions returns the same text as the prompt', async () => {
    const client = await setup();
    const prompt = await client.getPrompt({ name: 'morning_plan', arguments: { date: '2026-10-02' } });
    const tool = (await client.callTool({ name: 'get_planning_instructions', arguments: { date: '2026-10-02' } })) as CallToolResult;
    // The plan text is the first block; a second block carries the coach notes check.
    expect(tool.content[0]).toEqual({ type: 'text', text: (prompt.messages[0]!.content as { text: string }).text });
    expect(tool.content).toHaveLength(2);
  });
});
