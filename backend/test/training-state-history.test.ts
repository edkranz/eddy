import { SELF, env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { createTestUser } from './helpers';

const URL = 'https://api.eddy.au/v1/training-state/history';
const get = (token: string, q = '') => SELF.fetch(URL + q, { headers: { authorization: `Bearer ${token}` } });

const muscle = (id: string, pct: number) => ({ id, recovery_pct: pct, ready_at: null, weekly_hard_sets: 3, target_min: 10, target_max: 20 });

async function snap(userId: string, at: string, state: unknown): Promise<void> {
  await env.DB.prepare('INSERT INTO recovery_snapshots (id, user_id, at, params_version, state) VALUES (?, ?, ?, 1, ?)')
    .bind(uuidv7(), userId, at, typeof state === 'string' ? state : JSON.stringify(state)).run();
}

describe('GET /v1/training-state/history', () => {
  it('401 without a token', async () => {
    expect((await SELF.fetch(URL)).status).toBe(401);
  });

  it("lists the user's snapshots newest first, muscles only, and never another user's", async () => {
    const me = await createTestUser(env);
    const other = await createTestUser(env);
    await snap(me.userId, '2026-12-20T17:00:00.000Z', { muscles: [muscle('chest', 40)], exercises_next: [] });
    await snap(me.userId, '2026-12-21T17:00:00.000Z', { muscles: [muscle('chest', 70)] });
    await snap(other.userId, '2026-12-21T17:00:00.000Z', { muscles: [muscle('chest', 5)] });
    const res = await get(me.accessToken);
    expect(res.status).toBe(200);
    expect(res.headers.get('cache-control')).toBe('no-store');
    const body = await res.json() as { snapshots: { at: string; muscles: { id: string; recovery_pct: number }[] }[] };
    expect(body.snapshots.map((s) => s.at)).toEqual(['2026-12-21T17:00:00.000Z', '2026-12-20T17:00:00.000Z']);
    expect(body.snapshots[0]!.muscles[0]).toMatchObject({ id: 'chest', recovery_pct: 70 });
    expect(Object.keys(body.snapshots[1]!)).toEqual(['at', 'muscles']);
  });

  it('honours limit and skips unreadable rows', async () => {
    const me = await createTestUser(env);
    await snap(me.userId, '2026-12-19T17:00:00.000Z', { muscles: [muscle('back', 50)] });
    await snap(me.userId, '2026-12-20T17:00:00.000Z', 'not json');
    await snap(me.userId, '2026-12-21T17:00:00.000Z', { muscles: [muscle('back', 60)] });
    const all = await (await get(me.accessToken)).json() as { snapshots: unknown[] };
    expect(all.snapshots).toHaveLength(2);
    const one = await (await get(me.accessToken, '?limit=1')).json() as { snapshots: { at: string }[] };
    expect(one.snapshots.map((s) => s.at)).toEqual(['2026-12-21T17:00:00.000Z']);
  });
});
