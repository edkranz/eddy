import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { liveRowsWhere, readSyncedRow, requireLiveRow, writeSyncedRow, writeSyncedRows } from '../src/db/server-write';
import { resolveNamed } from '../src/lib/resolve-named';
import { createTestUser } from './helpers';

const doc = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'x', sets: [{ type: 'normal', reps_max: 8 }] }] }] };
const row = (id: string, extra: Record<string, unknown> = {}) => ({
  id, date: '2026-10-01', name: 'Legs', status: 'planned', created_by: 'claude', rationale: 'because',
  equipment_profile_id: null, variant_group: null, doc, engine_warnings: [{ code: 'under_recovered', message: 'm' }], ...extra,
});

describe('writeSyncedRow', () => {
  it('inserts, then updates with a new server_seq and the original created_at', async () => {
    const { userId } = await createTestUser(env);
    const id = crypto.randomUUID();
    const first = await writeSyncedRow(env.DB, userId, 'planned_workouts', row(id));
    const second = await writeSyncedRow(env.DB, userId, 'planned_workouts', row(id, { name: 'Legs B' }));
    expect(second.server_seq).toBeGreaterThan(first.server_seq as number);
    const stored = await readSyncedRow(env.DB, userId, 'planned_workouts', id);
    expect(stored?.name).toBe('Legs B');
    expect(stored?.doc).toEqual(doc);
    expect(stored?.engine_warnings).toEqual([{ code: 'under_recovered', message: 'm' }]);
    expect(stored?.created_at).toBe(first.created_at);
    expect(stored?.deleted_at).toBeNull();
  });

  it('writes a tombstone when deleted_at is given', async () => {
    const { userId } = await createTestUser(env);
    const id = crypto.randomUUID();
    await writeSyncedRow(env.DB, userId, 'planned_workouts', row(id));
    await writeSyncedRow(env.DB, userId, 'planned_workouts', row(id, { deleted_at: '2026-10-01T00:00:00.000Z' }));
    expect((await readSyncedRow(env.DB, userId, 'planned_workouts', id))?.deleted_at).toBe('2026-10-01T00:00:00.000Z');
  });

  it("refuses to overwrite another user's row and never reads it", async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    const id = crypto.randomUUID();
    await writeSyncedRow(env.DB, a.userId, 'planned_workouts', row(id));
    await expect(writeSyncedRow(env.DB, b.userId, 'planned_workouts', row(id))).rejects.toMatchObject({ status: 403, code: 'forbidden' });
    expect(await readSyncedRow(env.DB, b.userId, 'planned_workouts', id)).toBeNull();
  });
});

describe('writeSyncedRows', () => {
  it('writes rows of several tables in one batch with consecutive server_seqs', async () => {
    const { userId } = await createTestUser(env);
    const workoutId = crypto.randomUUID();
    const wexId = crypto.randomUUID();
    const written = await writeSyncedRows(env.DB, userId, [
      { table: 'workouts', row: { id: workoutId, name: 'W', started_at: '2026-10-01T00:00:00.000Z', ended_at: '2026-10-01T01:00:00.000Z', source: 'claude' } },
      { table: 'workout_exercises', row: { id: wexId, workout_id: workoutId, exercise_id: 'x', sort: 0 } },
    ]);
    expect(written.map((w) => w.server_seq)).toEqual([(written[0]!.server_seq as number), (written[0]!.server_seq as number) + 1]);
    expect((await liveRowsWhere(env.DB, userId, 'workout_exercises', 'workout_id', [workoutId])).map((r) => r.id)).toEqual([wexId]);
  });

  it("rejects another user's row and hides it from liveRowsWhere and requireLiveRow", async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    const id = crypto.randomUUID();
    await writeSyncedRows(env.DB, a.userId, [{ table: 'planned_workouts', row: row(id) }]);
    await expect(writeSyncedRows(env.DB, b.userId, [{ table: 'planned_workouts', row: row(id) }])).rejects.toMatchObject({ code: 'forbidden' });
    expect(await liveRowsWhere(env.DB, b.userId, 'planned_workouts', 'date', ['2026-10-01'])).toEqual([]);
    await expect(requireLiveRow(env.DB, b.userId, 'planned_workouts', id, 'gone; list them')).rejects.toMatchObject({ status: 404, message: 'gone; list them' });
  });
});

describe('resolveNamed', () => {
  const items = [{ id: 'a1', name: 'Chicken breast' }, { id: 'b2', name: 'Greek yoghurt' }, { id: 'c3', name: 'Oats' }, { id: 'c4', name: 'oats' }];
  it('matches ids and unique names case-insensitively', () => {
    expect(resolveNamed(items, 'b2', 'food', 'x').id).toBe('b2');
    expect(resolveNamed(items, 'chicken BREAST', 'food', 'x').id).toBe('a1');
  });
  it('explains ambiguous names and suggests close ones', () => {
    expect(() => resolveNamed(items, 'OATS', 'food', 'x')).toThrow(/ambiguous; pass one of these ids: c3, c4/);
    expect(() => resolveNamed(items, 'chiken brest', 'custom food', 'x')).toThrow(/custom food 'chiken brest' not found; did you mean 'Chicken breast' \(id a1\)/);
    expect(() => resolveNamed(items, 'zzzz', 'custom food', 'call list_x')).toThrow(/not found; call list_x/);
  });
});
