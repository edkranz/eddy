import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { insertActivity } from './health-helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

async function setup() {
  const u = await createTestUser(env);
  return { ...u, client: await connectDirect(u.userId) };
}

type A = { activity: { id: string; intensity_override: string | null; load_method: string; set_equivalents: number } };

describe('set_activity_intensity', () => {
  it('sets and clears the intensity override', async () => {
    const { client, userId } = await setup();
    const id = crypto.randomUUID();
    await insertActivity(userId, { id, started_at: '2026-10-03T00:00:00.000Z', ended_at: '2026-10-03T00:40:00.000Z', distance_m: 7000 });
    const hard = await callJson<A>(client, 'set_activity_intensity', { activity_id: id, intensity: 'hard' });
    expect(hard.activity).toMatchObject({ id, intensity_override: 'hard', load_method: 'override' });
    const row = await env.DB.prepare('SELECT intensity_override, server_seq, hk_uuid FROM activities WHERE id = ?').bind(id).first<{ intensity_override: string; server_seq: number; hk_uuid: string }>();
    expect(row!.intensity_override).toBe('hard');
    expect(row!.server_seq).toBeGreaterThan(0);
    expect(row!.hk_uuid).toBeTruthy();
    const light = await callJson<A>(client, 'set_activity_intensity', { activity_id: id, intensity: 'light' });
    expect(light.activity.set_equivalents).toBeLessThan(hard.activity.set_equivalents);
    const cleared = await callJson<A>(client, 'set_activity_intensity', { activity_id: id, intensity: null });
    expect(cleared.activity.intensity_override).toBeNull();
    expect(await callError(client, 'set_activity_intensity', { activity_id: id, intensity: 'brutal' })).toMatch(/Input validation error/);
    expect(await callError(client, 'set_activity_intensity', { activity_id: 'nope', intensity: 'hard' })).toMatch(/activity 'nope' not found; call get_activities/);
  });

  it("never changes another user's activity", async () => {
    const a = await setup();
    const b = await setup();
    const id = crypto.randomUUID();
    await insertActivity(a.userId, { id, started_at: '2026-10-03T00:00:00.000Z', ended_at: '2026-10-03T00:40:00.000Z' });
    expect(await callError(b.client, 'set_activity_intensity', { activity_id: id, intensity: 'hard' })).toMatch(/not found/);
    const row = await env.DB.prepare('SELECT intensity_override FROM activities WHERE id = ?').bind(id).first();
    expect(row).toEqual({ intensity_override: null });
  });
});
