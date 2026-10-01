import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { apiFetch } from './m4-fixtures';

const doc = {
  v: 1,
  blocks: [{ kind: 'main', items: [{ exercise_id: 'barbell-bench-press-medium-grip', sets: [{ type: 'normal', reps_min: 6, reps_max: 10, rir_target: 2 }] }] }],
};

function plannedRow(id: string, updatedAt: string, extra: Record<string, unknown> = {}) {
  return {
    id, date: '2026-10-01', name: 'Push A', status: 'planned', created_by: 'user', rationale: null,
    equipment_profile_id: null, variant_group: null, doc, engine_warnings: [],
    created_at: '2026-09-30T21:00:00.000Z', updated_at: updatedAt, deleted_at: null, ...extra,
  };
}

type SyncBody = { rejected: { reason: string }[]; changes: { table: string; row: Record<string, unknown> }[] };

async function push(token: string, row: Record<string, unknown>): Promise<SyncBody> {
  const res = await apiFetch('/v1/sync', token, {
    method: 'POST',
    body: JSON.stringify({ cursor: 0, changes: [{ table: 'planned_workouts', row }] }),
  });
  expect(res.status).toBe(200);
  return res.json<SyncBody>();
}

describe('0004_claude migration', () => {
  it('creates planned_workouts and api_keys', async () => {
    const { results } = await env.DB.prepare(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('planned_workouts', 'api_keys') ORDER BY name",
    ).all<{ name: string }>();
    expect(results.map((r) => r.name)).toEqual(['api_keys', 'planned_workouts']);
  });
});

describe('planned_workouts sync', () => {
  it('accepts a pushed plan and returns it with JSON columns decoded', async () => {
    const { accessToken } = await createTestUser(env);
    const id = '01927d6e-8f00-7000-8000-000000000001';
    const body = await push(accessToken, plannedRow(id, '2026-09-30T21:00:00.000Z'));
    expect(body.rejected).toEqual([]);
    const pulled = body.changes.find((c) => c.table === 'planned_workouts' && c.row.id === id);
    expect(pulled?.row.doc).toEqual(doc);
    expect(pulled?.row.engine_warnings).toEqual([]);
    expect(pulled?.row.status).toBe('planned');
  });

  it('applies a later status change and a tombstone', async () => {
    const { accessToken } = await createTestUser(env);
    const id = '01927d6e-8f00-7000-8000-000000000002';
    await push(accessToken, plannedRow(id, '2026-09-30T21:00:00.000Z'));
    await push(accessToken, plannedRow(id, '2026-09-30T22:00:00.000Z', { status: 'skipped' }));
    await push(accessToken, plannedRow(id, '2026-09-30T23:00:00.000Z', { status: 'skipped', deleted_at: '2026-09-30T23:00:00.000Z' }));
    const row = await env.DB.prepare('SELECT status, deleted_at, server_seq FROM planned_workouts WHERE id = ?')
      .bind(id).first<{ status: string; deleted_at: string | null; server_seq: number }>();
    expect(row?.status).toBe('skipped');
    expect(row?.deleted_at).toBe('2026-09-30T23:00:00.000Z');
    expect(row?.server_seq).toBeGreaterThan(0);
  });

  it('rejects a plan whose doc is not a TemplateDoc', async () => {
    const { accessToken } = await createTestUser(env);
    const id = '01927d6e-8f00-7000-8000-000000000003';
    const body = await push(accessToken, plannedRow(id, '2026-09-30T21:00:00.000Z', { doc: { v: 2 } }));
    expect(body.rejected.map((r) => r.reason)).toEqual(['invalid_doc']);
  });
});
