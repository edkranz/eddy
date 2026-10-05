import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { syncAs } from './health-helpers';

function activityRow(overrides: Record<string, unknown> = {}) {
  return {
    id: '0192f000-0000-7000-8000-000000000001',
    hk_uuid: '6f9619ff-8b86-d011-b42d-00c04fc964ff',
    type: 'run',
    started_at: '2026-09-29T20:00:00.000Z',
    ended_at: '2026-09-29T20:50:00.000Z',
    distance_m: 10000,
    hr_avg: 165,
    hr_max: 182,
    ascent_m: 120,
    descent_m: null,
    intensity_override: null,
    created_at: '2026-09-29T21:00:00.000Z',
    updated_at: '2026-09-29T21:00:00.000Z',
    deleted_at: null,
    ...overrides,
  };
}

describe('activities sync', () => {
  it('round-trips an activity row', async () => {
    const { accessToken } = await createTestUser(env);
    const res = await syncAs(accessToken, { cursor: 0, changes: [{ table: 'activities', row: activityRow() }] });
    expect(res.status).toBe(200);
    expect(res.json.rejected).toEqual([]);
    const pulled = res.json.changes.find((c: { table: string }) => c.table === 'activities');
    expect(pulled.row).toMatchObject({
      id: '0192f000-0000-7000-8000-000000000001',
      hk_uuid: '6f9619ff-8b86-d011-b42d-00c04fc964ff',
      type: 'run',
      distance_m: 10000,
      hr_avg: 165,
      ascent_m: 120,
      descent_m: null,
      intensity_override: null,
    });
  });

  it('applies a newer intensity_override (last write wins)', async () => {
    const { accessToken } = await createTestUser(env);
    await syncAs(accessToken, { cursor: 0, changes: [{ table: 'activities', row: activityRow() }] });
    const res = await syncAs(accessToken, {
      cursor: 0,
      changes: [{ table: 'activities', row: activityRow({ intensity_override: 'hard', updated_at: '2026-09-30T01:00:00.000Z' }) }],
    });
    const rows = res.json.changes.filter((c: { table: string }) => c.table === 'activities');
    expect(rows.at(-1).row.intensity_override).toBe('hard');
  });

  it('round-trips meta as JSON (HealthKit source and device, used by the duplicate rule)', async () => {
    const { accessToken } = await createTestUser(env);
    const meta = { source_bundle_id: 'com.apple.health.1234', source_name: 'Workout', device_name: 'Apple Watch', device_model: 'Watch' };
    const res = await syncAs(accessToken, { cursor: 0, changes: [{ table: 'activities', row: activityRow({ meta }) }] });
    expect(res.json.rejected).toEqual([]);
    const pulled = res.json.changes.find((c: { table: string }) => c.table === 'activities');
    expect(pulled.row.meta).toEqual(meta);
    expect(pulled.row.duplicate_of).toBeNull();
  });

  it('never lets a client set duplicate_of (server-owned)', async () => {
    const { accessToken } = await createTestUser(env);
    const res = await syncAs(accessToken, {
      cursor: 0,
      changes: [{ table: 'activities', row: activityRow({ duplicate_of: '0192f000-0000-7000-8000-0000000000ff' }) }],
    });
    expect(res.json.rejected).toEqual([]);
    const pulled = res.json.changes.find((c: { table: string }) => c.table === 'activities');
    expect(pulled.row.duplicate_of).toBeNull();
  });

  it('lets two users hold the same hk_uuid', async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    await syncAs(a.accessToken, { cursor: 0, changes: [{ table: 'activities', row: activityRow() }] });
    const res = await syncAs(b.accessToken, {
      cursor: 0,
      changes: [{ table: 'activities', row: activityRow({ id: '0192f000-0000-7000-8000-000000000002' }) }],
    });
    expect(res.status).toBe(200);
    expect(res.json.rejected).toEqual([]);
  });
});
