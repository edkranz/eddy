import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { createTestUser } from './helpers';
import { api } from './http';

interface SyncBody {
  cursor: number;
  has_more: boolean;
  changes: { table: string; row: Record<string, unknown> }[];
  rejected: { table: string; id: string; reason: string }[];
}

const T = '2026-09-30T20:00:00.000Z';

describe('M2 sync tables', () => {
  it('round-trips a body measurement through /v1/sync', async () => {
    const { accessToken } = await createTestUser(env);
    const row = {
      id: uuidv7(), kind: 'waist', value: 82.5, unit: 'cm', source: 'manual', at: T,
      created_at: T, updated_at: T, deleted_at: null,
    };
    const res = await api(accessToken, '/v1/sync', {
      method: 'POST',
      json: { cursor: 0, changes: [{ table: 'body_measurements', row }] },
    });
    expect(res.status).toBe(200);
    const body = await res.json<SyncBody>();
    expect(body.rejected).toEqual([]);
    const pulled = body.changes.find((c) => c.table === 'body_measurements' && c.row.id === row.id);
    expect(pulled?.row).toMatchObject({ kind: 'waist', value: 82.5, unit: 'cm', source: 'manual', at: T });
  });

  it('round-trips a progress photo row through /v1/sync', async () => {
    const { accessToken, userId } = await createTestUser(env);
    const id = uuidv7();
    const row = {
      id, r2_key: `photos/${userId}/${id}.jpg`, pose: 'front', at: T,
      created_at: T, updated_at: T, deleted_at: null,
    };
    const res = await api(accessToken, '/v1/sync', {
      method: 'POST',
      json: { cursor: 0, changes: [{ table: 'progress_photos', row }] },
    });
    expect(res.status).toBe(200);
    const body = await res.json<SyncBody>();
    expect(body.rejected).toEqual([]);
    expect(body.changes.find((c) => c.table === 'progress_photos')?.row).toMatchObject({ id, pose: 'front' });
  });

  it('binds the MEDIA R2 bucket', async () => {
    await env.MEDIA.put('probe', 'ok');
    const obj = await env.MEDIA.get('probe');
    expect(await obj?.text()).toBe('ok');
  });
});
