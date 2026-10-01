import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

interface Progress { skill: { id: string }; current_step_id: string | null; ready_to_advance: boolean }

async function setup() {
  const u = await createTestUser(env);
  return { ...u, client: await connectDirect(u.userId) };
}

describe('skills MCP tools', () => {
  it('lists get_skill_progress (read-only) and set_skill_goals', async () => {
    const { client } = await setup();
    const { tools } = await client.listTools();
    expect(tools.find((t) => t.name === 'get_skill_progress')?.annotations?.readOnlyHint).toBe(true);
    expect(tools.find((t) => t.name === 'set_skill_goals')).toBeDefined();
    await client.close();
  });

  it('sets a goal and reads its progress back', async () => {
    const { client } = await setup();
    const created = await callJson<{ goals: { current_step_id: string }[] }>(client, 'set_skill_goals', { goals: [{ skill_id: 'front-lever' }] });
    expect(created.goals[0]!.current_step_id).toBe('front-lever-tuck');
    const progress = await callJson<Progress>(client, 'get_skill_progress', { skill_id: 'front-lever' });
    expect(progress.current_step_id).toBe('front-lever-tuck');
    await client.close();
  });

  it('lists active goals and the catalogue when no skill id is given', async () => {
    const { client } = await setup();
    await callJson(client, 'set_skill_goals', { goals: [{ skill_id: 'toe-touch' }, { skill_id: 'planche' }] });
    const body = await callJson<{ as_of: string; goals: Progress[]; available_skills: { id: string }[] }>(client, 'get_skill_progress');
    expect(body.goals.map((g) => g.skill.id)).toEqual(['planche', 'toe-touch']);
    expect(body.available_skills).toHaveLength(25);
    expect(body.available_skills.find((s) => s.id === 'planche')).toEqual({
      id: 'planche', name: 'Planche', kind: 'strength', straight_arm: true, steps: 8,
    });
    await client.close();
  });

  it("never shows another user's goals", async () => {
    const a = await setup();
    const b = await setup();
    await callJson(a.client, 'set_skill_goals', { goals: [{ skill_id: 'planche' }] });
    const body = await callJson<{ goals: Progress[] }>(b.client, 'get_skill_progress');
    expect(body.goals).toEqual([]);
    expect((await callJson<{ goal: unknown }>(b.client, 'get_skill_progress', { skill_id: 'planche' })).goal).toBeNull();
    await a.client.close();
    await b.client.close();
  });

  it('explains an unknown skill with a suggestion', async () => {
    const { client } = await setup();
    expect(await callError(client, 'get_skill_progress', { skill_id: 'plance' })).toMatch(/^skill 'plance' not found; did you mean 'planche'/);
    await client.close();
  });

  it('explains a step that is not in the skill', async () => {
    const { client } = await setup();
    const text = await callError(client, 'set_skill_goals', { goals: [{ skill_id: 'planche', current_step_id: 'planche-flying' }] });
    expect(text).toContain("step 'planche-flying' is not part of skill 'planche'; did you mean");
    await client.close();
  });

  it('returns step-jump warnings from set_skill_goals', async () => {
    const { client } = await setup();
    await callJson(client, 'set_skill_goals', { goals: [{ skill_id: 'planche' }] });
    const body = await callJson<{ warnings: { code: string }[] }>(client, 'set_skill_goals', {
      goals: [{ skill_id: 'planche', current_step_id: 'planche-tuck' }],
    });
    expect(body.warnings.map((w) => w.code)).toEqual(['skill_step_jump']);
    await client.close();
  });
});
