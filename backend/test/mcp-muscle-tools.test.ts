import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertOverride } from './recovery-fixtures';

async function setup() {
  const u = await createTestUser(env);
  return { ...u, client: await connectDirect(u.userId) };
}

type Params = { training_status: string; muscles: { id: string; reference: Record<string, number>; override: Record<string, unknown> | null; effective: Record<string, number> }[] };

describe('muscle parameter tools', () => {
  it('reads reference and effective parameters', async () => {
    const { client } = await setup();
    const all = await callJson<Params>(client, 'get_muscle_params');
    expect(all.muscles).toHaveLength(22);
    const one = await callJson<Params>(client, 'get_muscle_params', { muscle_id: 'chest' });
    const chest = one.muscles[0]!;
    expect(chest.override).toBeNull();
    expect(chest.effective).toMatchObject({ tau_h: chest.reference.tau_h, weekly_target_min: chest.reference.weekly_target_min });
    expect(chest.effective.tau_h_with_status).toBeCloseTo(chest.reference.tau_h! * 0.85, 1);
  });

  it('sets, merges and resets overrides that the engine uses', async () => {
    const { client, userId } = await setup();
    const set = await callJson<Params>(client, 'set_muscle_override', { muscle_id: 'quads', tau_h: 60, weekly_target_max: 25 });
    expect(set.muscles[0]!.override).toMatchObject({ tau_h: 60, weekly_target_max: 25, capacity_c: null });
    expect(set.muscles[0]!.effective).toMatchObject({ tau_h: 60, weekly_target_max: 25 });
    const merged = await callJson<Params>(client, 'set_muscle_override', { muscle_id: 'quads', capacity_c: 12, tau_h: null });
    expect(merged.muscles[0]!.override).toMatchObject({ tau_h: null, capacity_c: 12, weekly_target_max: 25 });
    const rows = await env.DB.prepare('SELECT COUNT(*) AS n FROM user_muscle_overrides WHERE user_id = ? AND deleted_at IS NULL').bind(userId).first<{ n: number }>();
    expect(rows?.n).toBe(1);
    const state = await callJson<{ muscles: { id: string; target_max: number }[] }>(client, 'get_training_state');
    expect(state.muscles.find((m) => m.id === 'quads')!.target_max).toBe(25);

    const reset = await callJson<{ reset: string[] }>(client, 'reset_muscle_override', { muscle_id: 'quads' });
    expect(reset.reset).toEqual(['quads']);
    expect((await callJson<Params>(client, 'get_muscle_params', { muscle_id: 'quads' })).muscles[0]!.override).toBeNull();
  });

  it('collapses duplicate override rows and resets all', async () => {
    const { client, userId } = await setup();
    await insertOverride(userId, 'chest', { tau_h: 40 }, '2026-10-01T00:00:00.000Z');
    await insertOverride(userId, 'chest', { tau_h: 45 }, '2026-10-02T00:00:00.000Z');
    await insertOverride(userId, 'lats', { capacity_c: 10 });
    const res = await callJson<Params>(client, 'set_muscle_override', { muscle_id: 'chest', weekly_target_min: 12 });
    expect(res.muscles[0]!.override).toMatchObject({ tau_h: 45, weekly_target_min: 12 });
    const live = await env.DB.prepare("SELECT COUNT(*) AS n FROM user_muscle_overrides WHERE user_id = ? AND muscle_id = 'chest' AND deleted_at IS NULL").bind(userId).first<{ n: number }>();
    expect(live?.n).toBe(1);
    expect((await callJson<{ reset: string[] }>(client, 'reset_muscle_override', { muscle_id: 'all' })).reset).toEqual(['chest', 'lats']);
  });

  it('validates muscles, bounds and min/max', async () => {
    const { client } = await setup();
    expect(await callError(client, 'set_muscle_override', { muscle_id: 'quad', tau_h: 50 })).toMatch(/muscle 'quad' not found; did you mean 'quads'/);
    expect(await callError(client, 'set_muscle_override', { muscle_id: 'quads', tau_h: 500 })).toMatch(/Input validation error/);
    expect(await callError(client, 'set_muscle_override', { muscle_id: 'quads', weekly_target_min: 30, weekly_target_max: 10 })).toMatch(/below weekly_target_min/);
    expect(await callError(client, 'set_muscle_override', { muscle_id: 'quads' })).toMatch(/pass at least one/);
  });

  it("never reads or resets another user's overrides", async () => {
    const a = await setup();
    const b = await setup();
    await callJson(a.client, 'set_muscle_override', { muscle_id: 'quads', tau_h: 60 });
    expect((await callJson<Params>(b.client, 'get_muscle_params', { muscle_id: 'quads' })).muscles[0]!.override).toBeNull();
    expect((await callJson<{ reset: string[] }>(b.client, 'reset_muscle_override', { muscle_id: 'all' })).reset).toEqual([]);
    expect((await callJson<Params>(a.client, 'get_muscle_params', { muscle_id: 'quads' })).muscles[0]!.override).toMatchObject({ tau_h: 60 });
  });
});
