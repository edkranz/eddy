import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

async function setup() {
  const u = await createTestUser(env);
  return { ...u, client: await connectDirect(u.userId) };
}

type M = { id: string; kind: string; value: number; unit: string; source: string; at: string };

describe('body measurement tools', () => {
  it('logs, converts, lists and deletes measurements', async () => {
    const { client, userId } = await setup();
    const w1 = await callJson<{ measurement: M }>(client, 'log_body_measurement', { kind: 'weight', value: 80.4, at: '2026-10-01T07:00:00Z' });
    expect(w1.measurement).toMatchObject({ kind: 'weight', value: 80.4, unit: 'kg', source: 'claude', at: '2026-10-01T07:00:00.000Z' });
    const w2 = await callJson<{ measurement: M }>(client, 'log_body_measurement', { kind: 'weight', value: 176, unit: 'lb', at: '2026-10-03T07:00:00Z' });
    expect(w2.measurement.value).toBeCloseTo(79.83, 2);
    const waist = await callJson<{ measurement: M }>(client, 'log_body_measurement', { kind: 'waist', value: 32, unit: 'in', at: '2026-10-02T07:00:00Z' });
    expect(waist.measurement).toMatchObject({ unit: 'cm', value: 81.3 });
    await callJson(client, 'log_body_measurement', { kind: 'body_fat', value: 15, at: '2026-10-02T06:00:00Z' });

    const all = await callJson<{ measurements: M[]; latest: Record<string, M> }>(client, 'get_body_measurements', {});
    expect(all.measurements.map((m) => m.kind)).toEqual(['weight', 'waist', 'body_fat', 'weight']);
    expect(all.latest.weight!.id).toBe(w2.measurement.id);
    expect(Object.keys(all.latest).sort()).toEqual(['body_fat', 'waist', 'weight']);

    const weights = await callJson<{ measurements: M[] }>(client, 'get_body_measurements', { kind: 'weight', from: '2026-10-01', to: '2026-10-01' });
    expect(weights.measurements.map((m) => m.id)).toEqual([w1.measurement.id]);

    // The engine uses the latest weight for the protein target.
    const state = await callJson<{ protein: { target_g: number | null } }>(client, 'get_training_state');
    expect(state.protein.target_g).toBeCloseTo(1.6 * w2.measurement.value, 0);

    await callJson(client, 'delete_body_measurement', { id: w2.measurement.id });
    const row = await env.DB.prepare('SELECT deleted_at FROM body_measurements WHERE id = ? AND user_id = ?').bind(w2.measurement.id, userId).first<{ deleted_at: string | null }>();
    expect(row?.deleted_at).not.toBeNull();
    expect((await callJson<{ latest: Record<string, M> }>(client, 'get_body_measurements', {})).latest.weight!.id).toBe(w1.measurement.id);
  });

  it('validates kind, unit and range', async () => {
    const { client } = await setup();
    expect(await callError(client, 'log_body_measurement', { kind: 'wieght', value: 80 })).toMatch(/Input validation error/);
    expect(await callError(client, 'log_body_measurement', { kind: 'weight', value: 80, unit: 'cm' })).toMatch(/weight is measured in kg or lb/);
    expect(await callError(client, 'log_body_measurement', { kind: 'weight', value: 900 })).toMatch(/weight .* between 20 and 400 kg/);
    expect(await callError(client, 'log_body_measurement', { kind: 'body_fat', value: 90 })).toMatch(/body_fat .* between 2 and 70 %/);
    expect(await callError(client, 'delete_body_measurement', { id: 'nope' })).toMatch(/measurement 'nope' not found; call get_body_measurements/);
  });

  it("never reads or deletes another user's measurements", async () => {
    const a = await setup();
    const b = await setup();
    const m = await callJson<{ measurement: M }>(a.client, 'log_body_measurement', { kind: 'weight', value: 80 });
    expect((await callJson<{ measurements: M[] }>(b.client, 'get_body_measurements', {})).measurements).toEqual([]);
    expect(await callError(b.client, 'delete_body_measurement', { id: m.measurement.id })).toMatch(/not found/);
    const row = await env.DB.prepare('SELECT deleted_at FROM body_measurements WHERE id = ?').bind(m.measurement.id).first();
    expect(row).toEqual({ deleted_at: null });
  });
});
