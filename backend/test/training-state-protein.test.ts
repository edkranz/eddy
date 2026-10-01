import { describe, it, expect } from 'vitest';
import { env } from 'cloudflare:test';
import { createTestUser } from './helpers';
import { api } from './protein-helpers';
import { uuidv7 } from '../src/lib/ids';
import { loadProteinContext } from '../src/engine/load';

async function setSettings(userId: string, gPerKg: number, tz: string) {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO user_settings (id, user_id, plates, bands, preferences, protein_g_per_kg, timezone, created_at, updated_at)
     VALUES (?, ?, '[]', '[]', '{}', ?, ?, ?, ?)
     ON CONFLICT(id) DO UPDATE SET protein_g_per_kg = excluded.protein_g_per_kg, timezone = excluded.timezone`,
  ).bind(userId, userId, gPerKg, tz, now, now).run();
}

describe('GET /v1/training-state protein', () => {
  it('reports today, target and 7-day average from synced food logs', async () => {
    const { userId, accessToken } = await createTestUser(env);
    await setSettings(userId, 1.8, 'Australia/Sydney');
    const nowMs = Date.now();
    const now = new Date(nowMs).toISOString();
    const threeDaysAgo = new Date(nowMs - 3.5 * 86_400_000).toISOString();
    const sc = { created_at: now, updated_at: now };
    const log = (protein_g: number, atIso: string, deleted = false) => ({
      table: 'food_logs',
      row: { id: uuidv7(), at: atIso, food_id: null, grams: null, protein_g, kcal: null, note: 'Quick add', ...sc, deleted_at: deleted ? now : null },
    });
    await api(accessToken, 'POST', '/v1/sync', {
      cursor: 0,
      changes: [
        { table: 'body_measurements', row: { id: uuidv7(), kind: 'weight', value: 80, unit: 'kg', source: 'manual', at: now, ...sc, deleted_at: null } },
        log(20, now), log(10, now), log(50, now, true), log(40, threeDaysAgo),
      ],
    });
    const res = await api(accessToken, 'GET', '/v1/training-state');
    expect(res.status).toBe(200);
    expect(res.body.protein).toEqual({ today_g: 30, target_g: 144, avg_7d_g: 40 });
  });

  it('falls back to Sydney when the stored timezone is invalid', async () => {
    const { userId } = await createTestUser(env);
    await setSettings(userId, 1.6, 'Not/AZone');
    expect((await loadProteinContext(env.DB, userId)).timezone).toBe('Australia/Sydney');
  });

  it('loads the protein context with defaults when no weight exists', async () => {
    const { userId } = await createTestUser(env);
    await setSettings(userId, 2.0, 'Australia/Perth');
    expect(await loadProteinContext(env.DB, userId)).toEqual({ timezone: 'Australia/Perth', proteinGPerKg: 2, bodyweightKg: null });
  });
});
