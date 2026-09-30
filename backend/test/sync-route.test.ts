import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import type { SyncResponse } from '../src/sync/protocol';
import { api, authed, createTestUser, jsonBody } from './helpers';

describe('POST /v1/sync', () => {
  it('requires auth', async () => {
    expect((await api('/v1/sync', jsonBody({ cursor: 0, changes: [] }))).status).toBe(401);
  });

  it('pushes then pulls, including the just-pushed row', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const id = uuidv7();
    const res = await call(
      '/v1/sync',
      jsonBody({ cursor: 0, changes: [{ table: 'routine_folders', row: { id, name: 'Upper', sort: 1, updated_at: '2026-09-30T10:00:00.000Z' } }] }),
    );
    expect(res.status).toBe(200);
    const body = await res.json<SyncResponse>();
    expect(body.rejected).toEqual([]);
    expect(body.has_more).toBe(false);
    expect(body.changes.map((c) => c.table)).toEqual(['user_settings', 'routine_folders']);
    expect(body.cursor).toBe(2);
    const again = await (await call('/v1/sync', jsonBody({ cursor: body.cursor, changes: [] }))).json<SyncResponse>();
    expect(again).toEqual({ cursor: 2, has_more: false, changes: [], rejected: [] });
  });

  it('pages past 1000 rows with has_more', async () => {
    const u = await createTestUser();
    const stmts = Array.from({ length: 1001 }, (_, i) =>
      env.DB.prepare(
        `INSERT INTO routine_folders (id, name, sort, user_id, created_at, updated_at, server_seq) VALUES (?, ?, 0, ?, 'x', 'x', ?)`,
      ).bind(uuidv7(), `F${i}`, u.userId, 100 + i),
    );
    await env.DB.batch(stmts);
    const call = authed(api, u.accessToken);
    const p1 = await (await call('/v1/sync', jsonBody({ cursor: 0, changes: [] }))).json<SyncResponse>();
    expect(p1.changes).toHaveLength(1000);
    expect(p1.has_more).toBe(true);
    const p2 = await (await call('/v1/sync', jsonBody({ cursor: p1.cursor, changes: [] }))).json<SyncResponse>();
    expect(p2.changes).toHaveLength(2);
    expect(p2.has_more).toBe(false);
    expect(p2.cursor).toBe(1100);
  });

  it('rejects malformed requests with 400', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    expect((await call('/v1/sync', jsonBody({ cursor: -1, changes: [] }))).status).toBe(400);
    const tooMany = Array.from({ length: 501 }, () => ({ table: 'routine_folders', row: {} }));
    const r = await call('/v1/sync', jsonBody({ cursor: 0, changes: tooMany }));
    expect(r.status).toBe(400);
    expect((await r.json<{ error: { code: string } }>()).error.code).toBe('bad_request');
  });
});
