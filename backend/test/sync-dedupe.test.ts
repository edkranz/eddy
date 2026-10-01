import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { SYNC_TABLES } from '../src/db/sync-tables';
import { findNaturalKeyConflict } from '../src/sync/dedupe';
import { createTestUser } from './helpers';
import { insertActivity, syncAs } from './health-helpers';

const HK = '6f9619ff-8b86-d011-b42d-00c04fc964ff';

function row(id: string, updated = '2026-09-29T21:00:00.000Z') {
  return {
    id, hk_uuid: HK, type: 'run', started_at: '2026-09-29T20:00:00.000Z', ended_at: '2026-09-29T20:50:00.000Z',
    distance_m: 10000, hr_avg: null, hr_max: null, ascent_m: null, descent_m: null, intensity_override: null,
    created_at: updated, updated_at: updated, deleted_at: null,
  };
}

describe('findNaturalKeyConflict', () => {
  it('finds another row of the same user with the same hk_uuid', async () => {
    const { userId } = await createTestUser(env);
    await insertActivity(userId, { id: 'a-1', hk_uuid: HK, started_at: '2026-09-29T20:00:00.000Z', ended_at: '2026-09-29T20:50:00.000Z' });
    const def = SYNC_TABLES.activities!;
    expect(await findNaturalKeyConflict(env.DB, 'activities', def, userId, { id: 'a-2', hk_uuid: HK })).toBe('a-1');
    expect(await findNaturalKeyConflict(env.DB, 'activities', def, userId, { id: 'a-1', hk_uuid: HK })).toBeNull();
    expect(await findNaturalKeyConflict(env.DB, 'activities', def, 'someone-else', { id: 'a-2', hk_uuid: HK })).toBeNull();
  });

  it('returns null for tables without a natural key', async () => {
    const def = { columns: ['id'], json: [], bool: [] } as const;
    expect(await findNaturalKeyConflict(env.DB, 'routines', def, 'u', { id: 'x' })).toBeNull();
  });
});

describe('sync with duplicate hk_uuid', () => {
  it('rejects a second row for the same hk_uuid and keeps the batch going', async () => {
    const { accessToken } = await createTestUser(env);
    await syncAs(accessToken, { cursor: 0, changes: [{ table: 'activities', row: row('0192f000-0000-7000-8000-00000000000a') }] });
    const res = await syncAs(accessToken, {
      cursor: 0,
      changes: [
        { table: 'activities', row: row('0192f000-0000-7000-8000-00000000000b', '2026-09-30T00:00:00.000Z') },
        { table: 'activities', row: { ...row('0192f000-0000-7000-8000-00000000000c'), hk_uuid: 'other-hk' } },
      ],
    });
    expect(res.status).toBe(200);
    expect(res.json.rejected).toHaveLength(1);
    expect(res.json.rejected[0]).toMatchObject({ table: 'activities', id: '0192f000-0000-7000-8000-00000000000b' });
    expect(res.json.rejected[0].reason).toMatch(/^duplicate: hk_uuid already used by 0192f000-0000-7000-8000-00000000000a$/);
    const ids = res.json.changes.filter((c: { table: string }) => c.table === 'activities').map((c: { row: { id: string } }) => c.row.id);
    expect(ids).toContain('0192f000-0000-7000-8000-00000000000c');
    expect(ids).not.toContain('0192f000-0000-7000-8000-00000000000b');
  });

  it('rejects the second of two new rows with the same hk_uuid in one push', async () => {
    const { accessToken } = await createTestUser(env);
    const res = await syncAs(accessToken, {
      cursor: 0,
      changes: [
        { table: 'activities', row: row('0192f000-0000-7000-8000-00000000000d') },
        { table: 'activities', row: row('0192f000-0000-7000-8000-00000000000e') },
      ],
    });
    expect(res.status).toBe(200);
    expect(res.json.rejected).toEqual([
      { table: 'activities', id: '0192f000-0000-7000-8000-00000000000e', reason: 'duplicate: hk_uuid already used by 0192f000-0000-7000-8000-00000000000d' },
    ]);
  });
});
