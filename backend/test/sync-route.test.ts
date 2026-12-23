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

  // Workers Free allows 10 ms of CPU per request: a reinstalled app pulls everything from cursor 0, so each page has to be small.
  it('sends a full download in pages of at most 250 rows, each row once', async () => {
    const u = await createTestUser();
    const ids = Array.from({ length: 600 }, () => uuidv7());
    await env.DB.batch(ids.map((id, i) =>
      env.DB.prepare(
        `INSERT INTO routine_folders (id, name, sort, user_id, created_at, updated_at, server_seq) VALUES (?, ?, 0, ?, 'x', 'x', ?)`,
      ).bind(id, `F${i}`, u.userId, 100 + i),
    ));
    const call = authed(api, u.accessToken);
    const sizes: number[] = [];
    const pulled: unknown[] = [];
    let cursor = 0;
    for (let more = true; more;) {
      const page = await (await call('/v1/sync', jsonBody({ cursor, changes: [] }))).json<SyncResponse>();
      sizes.push(page.changes.length);
      pulled.push(...page.changes.filter((c) => c.table === 'routine_folders').map((c) => c.row.id));
      cursor = page.cursor;
      more = page.has_more;
    }
    expect(sizes).toEqual([250, 250, 101]); // 600 folders and the settings row
    expect(pulled).toEqual(ids);
    expect(cursor).toBe(699);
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
