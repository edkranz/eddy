import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { readSyncedRow, writeSyncedRow } from '../src/db/server-write';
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
