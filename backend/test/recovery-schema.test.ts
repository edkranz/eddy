import { SELF, env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';

describe('0003_recovery migration', () => {
  it('creates user_muscle_overrides with the standard sync columns and index', async () => {
    const { results } = await env.DB.prepare('PRAGMA table_info(user_muscle_overrides)').all<{ name: string }>();
    expect(results.map((c) => c.name)).toEqual([
      'id', 'muscle_id', 'tau_h', 'capacity_c', 'weekly_target_min', 'weekly_target_max',
      'user_id', 'created_at', 'updated_at', 'deleted_at', 'server_seq',
    ]);
    const idx = await env.DB
      .prepare("SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'user_muscle_overrides'")
      .all<{ name: string }>();
    expect(idx.results.map((r) => r.name)).toContain('idx_user_muscle_overrides_sync');
  });

  it('recovery_snapshots ignores a second row for the same user and time', async () => {
    const { userId } = await createTestUser(env);
    const insert = (id: string) => env.DB
      .prepare(`INSERT OR IGNORE INTO recovery_snapshots (id, user_id, at, params_version, state)
                VALUES (?, ?, '2026-09-30T17:00:00.000Z', 1, '{}')`)
      .bind(id, userId).run();
    await insert(crypto.randomUUID());
    await insert(crypto.randomUUID());
    const row = await env.DB.prepare('SELECT COUNT(*) AS n FROM recovery_snapshots WHERE user_id = ?')
      .bind(userId).first<{ n: number }>();
    expect(row?.n).toBe(1);
  });
});

describe('sync: user_muscle_overrides', () => {
  it('pushes and pulls an override row, owned by the caller', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const id = crypto.randomUUID();
    const now = new Date().toISOString();
    const res = await SELF.fetch('https://api.eddy.au/v1/sync', {
      method: 'POST',
      headers: { authorization: `Bearer ${accessToken}`, 'content-type': 'application/json' },
      body: JSON.stringify({
        cursor: 0,
        changes: [{
          table: 'user_muscle_overrides',
          row: {
            id, muscle_id: 'chest', tau_h: 40, capacity_c: null, weekly_target_min: 12, weekly_target_max: 18,
            user_id: 'someone-else', created_at: now, updated_at: now, deleted_at: null,
          },
        }],
      }),
    });
    expect(res.status).toBe(200);
    const body = await res.json<{ rejected: unknown[]; changes: { table: string; row: Record<string, unknown> }[] }>();
    expect(body.rejected).toEqual([]);
    const echoed = body.changes.find((c) => c.table === 'user_muscle_overrides' && c.row.id === id);
    expect(echoed?.row).toMatchObject({
      muscle_id: 'chest', tau_h: 40, capacity_c: null, weekly_target_min: 12, weekly_target_max: 18, user_id: userId,
    });
    const stored = await env.DB.prepare('SELECT user_id, tau_h FROM user_muscle_overrides WHERE id = ?')
      .bind(id).first();
    expect(stored).toEqual({ user_id: userId, tau_h: 40 });
  });
});
