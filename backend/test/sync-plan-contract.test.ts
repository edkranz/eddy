import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { SyncRequest } from '../src/sync/protocol';
import { createTestUser } from './helpers';
import { apiFetch } from './m4-fixtures';

type SyncBody = { cursor: number; has_more: boolean; changes: { table: string; row: Record<string, unknown> }[] };

const docs = {
  strength: { v: 1, blocks: [{ kind: 'main', items: [] }] },
  run: { v: 1, type: 'easy', distance_km: 8 },
  rest: { v: 1, note: 'Walk 30 min' },
};

function planRow(id: string, kind: keyof typeof docs) {
  return {
    // A rest day must be the only plan on its date (spec 3.4), so it gets a date of its own.
    id, date: kind === 'rest' ? '2026-10-02' : '2026-10-01', name: kind, status: 'planned', created_by: 'claude', doc: docs[kind], engine_warnings: [], kind,
    created_at: '2026-09-30T21:00:00.000Z', updated_at: '2026-09-30T21:00:00.000Z',
  };
}

async function sync(token: string, body: Record<string, unknown>): Promise<SyncBody> {
  const res = await apiFetch('/v1/sync', token, { method: 'POST', body: JSON.stringify(body) });
  expect(res.status).toBe(200);
  return res.json<SyncBody>();
}

describe('sync contract version (spec 3.1)', () => {
  it('keeps contract optional on SyncRequest', () => {
    expect(SyncRequest.parse({ cursor: 0, changes: [] }).contract).toBeUndefined();
    expect(SyncRequest.parse({ cursor: 0, changes: [], contract: 4 }).contract).toBe(4);
  });

  it('leaves run and rest plans out of pulls for clients below contract 4, and moves their cursor past them', async () => {
    const { accessToken } = await createTestUser(env);
    const ids = { strength: uuidv7(), run: uuidv7(), rest: uuidv7() };
    // Written by a contract-4 client (or Claude).
    await sync(accessToken, {
      cursor: 0, contract: 4,
      changes: (['strength', 'run', 'rest'] as const).map((k) => ({ table: 'planned_workouts', row: planRow(ids[k], k) })),
    });

    const plansIn = (b: SyncBody) => b.changes.filter((c) => c.table === 'planned_workouts').map((c) => c.row.id).sort();
    const v4 = await sync(accessToken, { cursor: 0, changes: [], contract: 4 });
    expect(plansIn(v4)).toEqual(Object.values(ids).sort());
    expect(v4.changes.find((c) => c.row.id === ids.run)?.row).toMatchObject({ kind: 'run', doc: docs.run, activity_id: null, match_locked: 0 });

    for (const body of [{ cursor: 0, changes: [] }, { cursor: 0, changes: [], contract: 3 }]) {
      const old = await sync(accessToken, body);
      expect(plansIn(old)).toEqual([ids.strength]);
      expect(old.changes.find((c) => c.row.id === ids.strength)?.row.kind).toBe('strength');
      expect(old.cursor).toBe(v4.cursor);
    }
  });
});
