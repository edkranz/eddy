import { describe, it, expect } from 'vitest';
import { env } from 'cloudflare:test';
import { createTestUser } from './helpers';
import { api, insertGlobalFood } from './protein-helpers';
import { getProteinLog, logFood } from '../src/foods/protein-service';
import type { FoodsDeps } from '../src/foods/service';
import type { Fetcher } from '../src/foods/types';

const emptyUpstream: Fetcher = async (input) =>
  new Response(JSON.stringify(new URL(input.toString()).host === 'api.nal.usda.gov' ? { foods: [] } : { hits: [] }), { status: 200 });

async function deps(): Promise<FoodsDeps & { accessToken: string }> {
  const { userId, accessToken } = await createTestUser(env);
  return { db: env.DB, userId, fetcher: emptyUpstream, usdaApiKey: 'TEST', accessToken };
}
async function countLogs(userId: string): Promise<number> {
  return (await env.DB.prepare('SELECT COUNT(*) AS n FROM food_logs WHERE user_id = ?').bind(userId).first<{ n: number }>())!.n;
}

describe('logFood', () => {
  it('quick-adds protein and the row is pulled by sync', async () => {
    const d = await deps();
    const res = await logFood(d, { items: [{ name: 'Protein shake', protein_g: 30 }] });
    expect(res.total_protein_g).toBe(30);
    expect(res.logged[0]).toMatchObject({ name: 'Protein shake', food_id: null, grams: null, protein_g: 30, method: 'quick_add' });
    const pulled = await api(d.accessToken, 'POST', '/v1/sync', { cursor: 0, changes: [] });
    expect(pulled.body.changes.find((c: any) => c.table === 'food_logs')?.row).toMatchObject({ protein_g: 30, note: 'Protein shake' });
    // The seq was reserved with the write: a second log gets a higher seq and the cursor sees it.
    await logFood(d, { items: [{ name: 'Second shake', protein_g: 20 }, { name: 'Third', protein_g: 5 }] });
    const next = await api(d.accessToken, 'POST', '/v1/sync', { cursor: pulled.body.cursor, changes: [] });
    expect(next.body.changes.map((c: any) => c.row.note)).toEqual(['Second shake', 'Third']);
  });

  it('computes protein from food_id + grams and from the first serving', async () => {
    const d = await deps();
    await insertGlobalFood({ id: 'afcd-fsvc001', source: 'afcd', name: 'Chicken, breast, lean flesh, raw (svc)', protein: 22.5, kcal: 98.5, refVersion: 1 });
    await insertGlobalFood({ id: 'off-9300000000130', source: 'off', name: 'Svc bar', protein: 35, servings: [{ label: '1 bar', grams: 60 }] });
    const res = await logFood(d, { items: [{ name: 'chicken', food_id: 'afcd-fsvc001', grams: 200 }, { name: 'bar', food_id: 'off-9300000000130' }] });
    expect(res.logged.map((l) => [l.food_id, l.grams, l.protein_g, l.kcal])).toEqual([
      ['afcd-fsvc001', 200, 45, 197], ['off-9300000000130', 60, 21, null],
    ]);
    expect(res.logged[0]!.food_name).toBe('Chicken, breast, lean flesh, raw (svc)');
  });

  it('resolves a free-text name + grams through search', async () => {
    const d = await deps();
    await insertGlobalFood({ id: 'afcd-fglorb1', source: 'afcd', name: 'Glorbnut butter, smooth', protein: 25, refVersion: 1 });
    const res = await logFood(d, { items: [{ name: 'glorbnut butter', grams: 20 }] });
    expect(res.logged[0]).toMatchObject({ food_id: 'afcd-fglorb1', food_name: 'Glorbnut butter, smooth', protein_g: 5, method: 'search' });
  });

  it('is atomic: one unresolvable item writes nothing and explains how to fix it', async () => {
    const d = await deps();
    await expect(logFood(d, { items: [{ name: 'shake', protein_g: 30 }, { name: 'xqzvtt wobble', grams: 100 }] }))
      .rejects.toMatchObject({ status: 400, code: 'bad_request', message: expect.stringMatching(/no food matches 'xqzvtt wobble'.*protein_g/s) });
    await expect(logFood(d, { items: [{ name: 'mystery' }] })).rejects.toMatchObject({ message: expect.stringMatching(/grams .*protein_g/) });
    await expect(logFood(d, { items: [{ name: 'ghost', food_id: 'afcd-nope', grams: 10 }] })).rejects.toMatchObject({ message: expect.stringMatching(/food_id 'afcd-nope' not found/) });
    expect(await countLogs(d.userId)).toBe(0);
  });

  it('dry_run resolves without writing and honours at', async () => {
    const d = await deps();
    const res = await logFood(d, { items: [{ name: 'shake', protein_g: 25 }], dry_run: true, at: '2026-09-29T21:00:00+10:00' });
    expect(res).toMatchObject({ dry_run: true, at: '2026-09-29T11:00:00.000Z', total_protein_g: 25 });
    expect(await countLogs(d.userId)).toBe(0);
  });
});

describe('getProteinLog', () => {
  it('groups by local date in the user time zone and skips tombstones', async () => {
    const d = await deps();
    const now = new Date().toISOString();
    await env.DB.prepare(
      `INSERT INTO user_settings (id, user_id, plates, bands, preferences, timezone, created_at, updated_at) VALUES (?, ?, '[]', '[]', '{}', 'Australia/Perth', ?, ?)
       ON CONFLICT(id) DO UPDATE SET timezone = 'Australia/Perth'`,
    ).bind(d.userId, d.userId, now, now).run();
    const insert = env.DB.prepare(
      `INSERT INTO food_logs (id, user_id, at, food_id, grams, protein_g, kcal, note, created_at, updated_at, deleted_at, server_seq)
       VALUES (?, ?, ?, NULL, NULL, ?, NULL, ?, ?, ?, ?, 1)`,
    );
    await env.DB.batch([
      insert.bind('00000000-0000-7000-8000-00000000a001', d.userId, '2026-09-29T17:00:00.000Z', 30, 'Late shake', now, now, null), // 01:00 on 30 Sep Perth
      insert.bind('00000000-0000-7000-8000-00000000a002', d.userId, '2026-09-29T15:00:00.000Z', 20, 'Supper', now, now, null), // 23:00 on 29 Sep Perth
      insert.bind('00000000-0000-7000-8000-00000000a003', d.userId, '2026-09-30T02:00:00.000Z', 99, 'Deleted', now, now, now),
    ]);
    const res = await getProteinLog(d, { from: '2026-09-29', to: '2026-09-30' });
    expect(res.timezone).toBe('Australia/Perth');
    expect(res.days).toEqual([
      { date: '2026-09-29', total_g: 20, entries: [expect.objectContaining({ name: 'Supper', protein_g: 20 })] },
      { date: '2026-09-30', total_g: 30, entries: [expect.objectContaining({ name: 'Late shake', protein_g: 30 })] },
    ]);
    expect(res.avg_g).toBe(25);
  });

  it("never shows another user's custom food name for a log without a note", async () => {
    const d = await deps();
    const other = await createTestUser(env);
    const now = new Date().toISOString();
    await env.DB.prepare(
      `INSERT INTO foods (id, user_id, source, name, protein_per_100g, servings, created_at, updated_at, server_seq)
       VALUES ('00000000-0000-7000-8000-00000000b001', ?, 'custom', 'Secret recipe', 10, '[]', ?, ?, 1)`,
    ).bind(other.userId, now, now).run();
    await env.DB.prepare(
      `INSERT INTO food_logs (id, user_id, at, food_id, grams, protein_g, kcal, note, created_at, updated_at, server_seq)
       VALUES ('00000000-0000-7000-8000-00000000b002', ?, '2026-09-30T02:00:00.000Z', '00000000-0000-7000-8000-00000000b001', 100, 10, NULL, NULL, ?, ?, 1)`,
    ).bind(d.userId, now, now).run();
    const res = await getProteinLog(d, { from: '2026-09-30', to: '2026-09-30' });
    expect(res.days[0]!.entries[0]!.name).toBe('Quick add');
  });

  it('validates the range', async () => {
    const d = await deps();
    await expect(getProteinLog(d, { from: '2026-09-30', to: '2026-09-01' })).rejects.toMatchObject({ status: 400 });
    await expect(getProteinLog(d, { from: '2026-01-01', to: '2026-09-30' })).rejects.toMatchObject({ status: 400 });
  });
});
