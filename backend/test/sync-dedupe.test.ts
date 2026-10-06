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

  it('keeps a deleted activity holding its hk_uuid, so a re-import under a new id stays out', async () => {
    const { accessToken } = await createTestUser(env);
    const a = '0192f000-0000-7000-8000-0000000000a1';
    await syncAs(accessToken, { cursor: 0, changes: [{ table: 'activities', row: row(a) }] });
    await syncAs(accessToken, { cursor: 0, changes: [{ table: 'activities', row: { ...row(a, '2026-09-30T00:00:00.000Z'), deleted_at: '2026-09-30T00:00:00.000Z' } }] });
    const res = await syncAs(accessToken, { cursor: 0, changes: [{ table: 'activities', row: row('0192f000-0000-7000-8000-0000000000a2', '2026-09-30T01:00:00.000Z') }] });
    expect(res.json.rejected.map((r: { reason: string }) => r.reason)).toEqual([`duplicate: hk_uuid already used by ${a}`]);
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

describe('natural-key lookups are batched', () => {
  /** Counts the statements a push prepares (D1 limits queries per Worker invocation). */
  function countingDb(db: D1Database): { db: D1Database; prepared: () => number } {
    let n = 0;
    const proxy = new Proxy(db, {
      get(target, prop, receiver) {
        if (prop === 'prepare') return (sql: string) => { n++; return target.prepare(sql); };
        const v = Reflect.get(target, prop, receiver);
        return typeof v === 'function' ? v.bind(target) : v;
      },
    });
    return { db: proxy, prepared: () => n };
  }

  it('a 200-row first import of activities uses a handful of lookups, not one per row', async () => {
    const { userId } = await createTestUser(env);
    const { applyChanges } = await import('../src/sync/service');
    const rows = Array.from({ length: 200 }, (_, i) => ({
      table: 'activities',
      row: { ...row(`0192f000-0000-7000-8000-${String(i).padStart(12, '0')}`), hk_uuid: `hk-${i}` },
    }));
    rows.push({ table: 'activities', row: { ...row('0192f000-0000-7000-8000-00000000ffff'), hk_uuid: 'hk-7' } });
    const counted = countingDb(env.DB);
    const result = await applyChanges(counted.db, userId, rows);
    expect(result.applied).toBe(200);
    expect(result.rejected).toEqual([
      { table: 'activities', id: '0192f000-0000-7000-8000-00000000ffff', reason: 'duplicate: hk_uuid already used by 0192f000-0000-7000-8000-000000000007' },
    ]);
    // loadExisting (3 chunks) + natural keys (3 chunks) + seq + 200 writes are prepared; per-row lookups would add ~200.
    expect(counted.prepared()).toBeLessThan(220);
  });
});
