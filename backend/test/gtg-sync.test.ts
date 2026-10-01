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
});
