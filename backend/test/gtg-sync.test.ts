import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { PROGRAM_ID, SET_ID, syncRows, wireGtgSet, wireProgram } from './gtg-helpers';

describe('gtg sync', () => {
  it('round-trips gtg_programs and gtg_sets with wire types', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const res = await syncRows(accessToken, [
      { table: 'gtg_programs', row: wireProgram() },
      { table: 'gtg_sets', row: wireGtgSet() },
    ]);
    expect(res.rejected).toEqual([]);

    const program = res.changes.find((c) => c.table === 'gtg_programs')?.row;
    expect(program).toMatchObject({ ...wireProgram(), user_id: userId });
    expect(program?.server_seq).toBeGreaterThan(0);

    const set = res.changes.find((c) => c.table === 'gtg_sets')?.row;
    expect(set).toMatchObject({ ...wireGtgSet(), user_id: userId });

    const raw = await env.DB.prepare('SELECT active, weekdays FROM gtg_programs WHERE id = ?1')
      .bind(PROGRAM_ID).first<{ active: number; weekdays: string }>();
    expect(raw).toEqual({ active: 1, weekdays: '[1,2,3,4,5]' });
  });

  it('syncs a tombstone for a GTG set', async () => {
    const { accessToken } = await createTestUser(env);
    const first = await syncRows(accessToken, [{ table: 'gtg_sets', row: wireGtgSet() }]);
    const later = '2026-10-02T01:00:00.000Z';
    const second = await syncRows(
      accessToken,
      [{ table: 'gtg_sets', row: wireGtgSet({ deleted_at: later, updated_at: later }) }],
      first.cursor,
    );
    const row = second.changes.find((c) => c.table === 'gtg_sets' && c.row.id === SET_ID)?.row;
    expect(row?.deleted_at).toBe(later);
  });

  it('syncs max_test_interval_days: 14 by default, 7..60, an omitted column keeps the stored value', async () => {
    const { accessToken } = await createTestUser(env);
    const first = await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram() }]);
    expect(first.changes.find((c) => c.table === 'gtg_programs')?.row).toMatchObject({ max_test_interval_days: 14 });
    expect((await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ max_test_interval_days: 30, updated_at: '2026-10-02T01:00:00.000Z' }) }])).rejected).toEqual([]);
    await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ reps_per_set: 6, updated_at: '2026-10-02T02:00:00.000Z' }) }]); // an older build: no column
    expect(await env.DB.prepare('SELECT max_test_interval_days FROM gtg_programs WHERE id = ?').bind(PROGRAM_ID).first()).toEqual({ max_test_interval_days: 30 });
    for (const bad of [6, 61, 14.5, null, '14']) {
      const res = await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ max_test_interval_days: bad, updated_at: '2026-10-02T03:00:00.000Z' }) }]);
      expect(res.rejected.map((r) => r.reason)).toEqual(['invalid_max_test_interval']);
    }
  });
});
