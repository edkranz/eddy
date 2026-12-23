import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { applyChanges, pullChanges } from '../src/sync/service';
import { createTestUser } from './helpers';

const T1 = '2026-09-30T10:00:00.000Z';
const T2 = '2026-09-30T11:00:00.000Z';
const T0 = '2026-09-30T09:00:00.000Z';

function folder(id: string, name: string, updated_at: string, extra: Record<string, unknown> = {}) {
  return { table: 'routine_folders', row: { id, name, sort: 0, created_at: T0, updated_at, ...extra } };
}

async function getFolder(id: string) {
  return env.DB.prepare(`SELECT * FROM routine_folders WHERE id = ?`).bind(id).first<Record<string, unknown>>();
}

describe('applyChanges', () => {
  it('inserts a new row, forcing user_id and assigning server_seq', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    const res = await applyChanges(env.DB, userId, [folder(id, 'Push', T1, { user_id: 'someone-else', server_seq: 999 })]);
    expect(res).toEqual({ applied: 1, rejected: [] });
    const row = await getFolder(id);
    expect(row).toMatchObject({ name: 'Push', user_id: userId, created_at: T0, updated_at: T1, deleted_at: null });
    expect(row!.server_seq).toBe(2); // seq 1 went to the default user_settings row
  });

  it('last writer wins: newer and equal updated_at apply, older is skipped without rejection', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    await applyChanges(env.DB, userId, [folder(id, 'A', T1)]);
    expect(await applyChanges(env.DB, userId, [folder(id, 'older', T0)])).toEqual({ applied: 0, rejected: [] });
    expect((await getFolder(id))!.name).toBe('A');
    await applyChanges(env.DB, userId, [folder(id, 'same-time', T1)]);
    expect((await getFolder(id))!.name).toBe('same-time');
    await applyChanges(env.DB, userId, [folder(id, 'newer', T2)]);
    expect(await getFolder(id)).toMatchObject({ name: 'newer', updated_at: T2, created_at: T0 });
  });

  it('is idempotent on retry: same row twice leaves one row with the same content', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    await applyChanges(env.DB, userId, [folder(id, 'Legs', T1)]);
    await applyChanges(env.DB, userId, [folder(id, 'Legs', T1)]);
    const { results } = await env.DB.prepare(`SELECT name FROM routine_folders WHERE id = ?`).bind(id).all();
    expect(results).toEqual([{ name: 'Legs' }]);
  });

  it('rejects another user row as forbidden and leaves it untouched', async () => {
    const a = await createTestUser();
    const b = await createTestUser();
    const id = uuidv7();
    await applyChanges(env.DB, a.userId, [folder(id, 'Mine', T1)]);
    const res = await applyChanges(env.DB, b.userId, [folder(id, 'Stolen', T2)]);
    expect(res.rejected).toEqual([{ table: 'routine_folders', id, reason: 'forbidden' }]);
    expect(await getFolder(id)).toMatchObject({ name: 'Mine', user_id: a.userId });
  });

  it('rejects writes to global reference exercises', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    await env.DB.prepare(
      `INSERT INTO exercises (id, user_id, name, source, category, equipment, instructions, tracking_type, muscles, media, aliases, created_at, updated_at)
       VALUES (?, NULL, 'Ref', 'curated', 'strength', '[]', '[]', 'weight_reps', '[]', '[]', '[]', ?, ?)`,
    ).bind(id, T0, T0).run();
    const res = await applyChanges(env.DB, userId, [{ table: 'exercises', row: { id, name: 'Mine now', updated_at: T2 } }]);
    expect(res.rejected[0]).toMatchObject({ id, reason: 'forbidden' });
  });

  it('rejects unknown tables, bad ids, bad timestamps and bad values', async () => {
    const { userId } = await createTestUser();
    const res = await applyChanges(env.DB, userId, [
      { table: 'users', row: { id: uuidv7(), updated_at: T1 } },
      { table: 'routine_folders', row: { id: 'not-a-uuid', name: 'x', updated_at: T1 } },
      { table: 'routine_folders', row: { id: uuidv7(), name: 'x', updated_at: 'yesterday' } },
      { table: 'routine_folders', row: { id: uuidv7(), name: { nested: true }, updated_at: T1 } },
      { table: 'sets', row: { id: uuidv7(), is_max_test: 'yes', updated_at: T1 } },
      { table: 'user_settings', row: { id: uuidv7(), updated_at: T1, plates: [], bands: [], preferences: {} } },
    ]);
    expect(res.applied).toBe(0);
    expect(res.rejected.map((r) => r.reason)).toEqual([
      'unknown_table',
      'invalid_id',
      'invalid_updated_at',
      'invalid_value:name',
      'invalid_value:is_max_test',
      'forbidden',
    ]);
  });

  it('collapses the same row pushed twice in one request to the newest version', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    const res = await applyChanges(env.DB, userId, [folder(id, 'newest', T2), folder(id, 'stale', T1)]);
    expect(res).toEqual({ applied: 1, rejected: [] });
    expect((await getFolder(id))!.name).toBe('newest');
  });

  it('ignores unknown columns', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    const res = await applyChanges(env.DB, userId, [folder(id, 'F', T1, { colour: 'red', 'x; DROP TABLE users': 1 })]);
    expect(res).toEqual({ applied: 1, rejected: [] });
  });

  it('stores json and bool columns and returns them as real values', async () => {
    const { userId } = await createTestUser();
    const profileId = uuidv7();
    const setId = uuidv7();
    await applyChanges(env.DB, userId, [
      { table: 'equipment_profiles', row: { id: profileId, name: 'Home', equipment: ['dumbbell', 'pull_up_bar'], default_weekdays: [6, 7], updated_at: T1 } },
      { table: 'sets', row: { id: setId, workout_exercise_id: uuidv7(), sort: 0, type: 'normal', reps: 8, rir: 2, rir_estimated: true, is_max_test: false, updated_at: T1 } },
    ]);
    const raw = await env.DB.prepare(`SELECT equipment FROM equipment_profiles WHERE id = ?`).bind(profileId).first<{ equipment: string }>();
    expect(raw!.equipment).toBe('["dumbbell","pull_up_bar"]');
    const pulled = await pullChanges(env.DB, userId, 1);
    expect(pulled.changes.map((c) => c.table)).toEqual(['equipment_profiles', 'sets']);
    expect(pulled.changes[0]!.row).toMatchObject({ equipment: ['dumbbell', 'pull_up_bar'], default_weekdays: [6, 7] });
    expect(pulled.changes[1]!.row).toMatchObject({ rir_estimated: true, is_max_test: false, reps: 8 });
  });

  it('keeps the good rows when one row violates a constraint', async () => {
    const { userId } = await createTestUser();
    const good = uuidv7();
    const bad = uuidv7();
    const res = await applyChanges(env.DB, userId, [
      folder(good, 'Good', T1),
      { table: 'routine_folders', row: { id: bad, updated_at: T1 } }, // name is NOT NULL
    ]);
    expect(res.applied).toBe(1);
    expect(res.rejected).toHaveLength(1);
    expect(res.rejected[0]).toMatchObject({ id: bad });
    expect(res.rejected[0]!.reason).toMatch(/^constraint: .*NOT NULL/);
    expect(await getFolder(good)).not.toBeNull();
  });

  it('syncs tombstones like any other row', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    await applyChanges(env.DB, userId, [folder(id, 'Old', T1)]);
    await applyChanges(env.DB, userId, [folder(id, 'Old', T2, { deleted_at: T2 })]);
    expect((await getFolder(id))!.deleted_at).toBe(T2);
    const pulled = await pullChanges(env.DB, userId, 0);
    expect(pulled.changes.find((c) => c.row.id === id)!.row.deleted_at).toBe(T2);
  });

  it('validates routine docs', async () => {
    const { userId } = await createTestUser();
    const good = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'pullups', sets: [{ type: 'normal', reps_min: 5, reps_max: 8 }] }] }] };
    const res = await applyChanges(env.DB, userId, [
      { table: 'routines', row: { id: uuidv7(), name: 'Pull', doc: good, updated_at: T1 } },
      { table: 'routines', row: { id: uuidv7(), name: 'Bad', doc: { v: 2 }, updated_at: T1 } },
    ]);
    expect(res.applied).toBe(1);
    expect(res.rejected.map((r) => r.reason)).toEqual(['invalid_doc']);
  });

  it('keeps a partial update from wiping columns it did not send', async () => {
    const { userId } = await createTestUser();
    // The default settings row was stamped with the real clock at sign-up, so use a later time.
    const later = new Date(Date.now() + 60_000).toISOString();
    await applyChanges(env.DB, userId, [{ table: 'user_settings', row: { id: userId, timezone: 'Europe/London', updated_at: later } }]);
    const s = await env.DB.prepare(`SELECT timezone, units, bands FROM user_settings WHERE id = ?`).bind(userId).first<Record<string, string>>();
    expect(s!.timezone).toBe('Europe/London');
    expect(s!.units).toBe('metric');
    expect(JSON.parse(s!.bands!)).toHaveLength(6);
  });
});

describe('pullChanges', () => {
  it('pages by server_seq with has_more', async () => {
    const { userId } = await createTestUser();
    const changes = Array.from({ length: 5 }, (_, i) => folder(uuidv7(), `F${i}`, T1));
    await applyChanges(env.DB, userId, changes);
    const p1 = await pullChanges(env.DB, userId, 0, 3);
    expect(p1.has_more).toBe(true);
    expect(p1.changes).toHaveLength(3);
    expect(p1.changes[0]!.table).toBe('user_settings');
    const p2 = await pullChanges(env.DB, userId, p1.cursor, 3);
    expect(p2.has_more).toBe(false);
    expect(p2.changes.map((c) => c.row.name)).toEqual(['F2', 'F3', 'F4']);
    expect(p2.cursor).toBe(6);
    const p3 = await pullChanges(env.DB, userId, p2.cursor, 3);
    expect(p3).toEqual({ cursor: 6, has_more: false, changes: [] });
  });

  // Reading a row costs CPU even when the page leaves it out, so a table is only read up to where the page already ends.
  it('does not read later rows of other tables once the page is full', async () => {
    const { userId } = await createTestUser();
    const early = Array.from({ length: 6 }, (_, i) => folder(uuidv7(), `F${i}`, T1));
    await applyChanges(env.DB, userId, early);
    await applyChanges(env.DB, userId, Array.from({ length: 6 }, () => ({
      table: 'body_measurements',
      row: { id: uuidv7(), kind: 'weight', value: 80, unit: 'kg', source: 'manual', at: T1, updated_at: T1 },
    })));
    const read: Record<string, number> = {};
    const counting = {
      prepare: (sql: string) => ({
        bind: (...params: unknown[]) => ({
          all: async () => {
            const res = await env.DB.prepare(sql).bind(...params).all();
            read[/FROM (\w+)/.exec(sql)![1]!] = res.results.length;
            return res;
          },
        }),
      }),
    } as unknown as D1Database;
    const page = await pullChanges(counting, userId, 0, 3);
    expect(page.changes.map((c) => c.row.name)).toEqual([undefined, 'F0', 'F1']);
    expect(page.has_more).toBe(true);
    expect(read.body_measurements).toBe(0);
  });

  it('never returns another user rows or global exercises', async () => {
    const a = await createTestUser();
    const b = await createTestUser();
    await applyChanges(env.DB, a.userId, [folder(uuidv7(), 'A only', T1)]);
    const pulled = await pullChanges(env.DB, b.userId, 0);
    expect(pulled.changes.every((c) => c.row.user_id === b.userId)).toBe(true);
    expect(pulled.changes.some((c) => c.table === 'exercises')).toBe(false);
  });
});
