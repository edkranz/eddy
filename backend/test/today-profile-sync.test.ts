import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { applyChanges, pullChanges } from '../src/sync/service';
import { createTestUser } from './helpers';

// Relative to now: createTestUser stamps its settings row with the current time, and an older push loses last-writer-wins.
const T1 = new Date(Date.now() + 60_000).toISOString();
const T2 = new Date(Date.now() + 120_000).toISOString();

describe('user_settings.today_profile (v1.1)', () => {
  it('defaults to NULL and syncs as a JSON object', async () => {
    const { userId } = await createTestUser();
    const initial = await pullChanges(env.DB, userId, 0);
    expect(initial.changes.find((c) => c.table === 'user_settings')?.row.today_profile).toBeNull();

    const value = { date: '2026-10-05', profile_id: '0199a000-0000-7000-8000-000000000001' };
    const res = await applyChanges(env.DB, userId, [{ table: 'user_settings', row: { id: userId, updated_at: T1, today_profile: value } }]);
    expect(res).toEqual({ applied: 1, rejected: [] });
    const stored = await env.DB.prepare('SELECT today_profile FROM user_settings WHERE id = ?').bind(userId).first<{ today_profile: string }>();
    expect(JSON.parse(stored!.today_profile)).toEqual(value);
    const pulled = await pullChanges(env.DB, userId, initial.cursor);
    expect(pulled.changes.find((c) => c.table === 'user_settings')?.row.today_profile).toEqual(value);
  });

  it('is left unchanged by a push that omits it (older app builds)', async () => {
    const { userId } = await createTestUser();
    const value = { date: '2026-10-05', profile_id: '0199a000-0000-7000-8000-000000000002' };
    await applyChanges(env.DB, userId, [{ table: 'user_settings', row: { id: userId, updated_at: T1, today_profile: value } }]);
    await applyChanges(env.DB, userId, [{ table: 'user_settings', row: { id: userId, updated_at: T2, units: 'imperial' } }]);
    const stored = await env.DB.prepare('SELECT units, today_profile FROM user_settings WHERE id = ?').bind(userId).first<{ units: string; today_profile: string }>();
    expect(stored!.units).toBe('imperial');
    expect(JSON.parse(stored!.today_profile)).toEqual(value);
  });
});
