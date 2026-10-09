import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { EXPORT_PAGE_ROWS } from '../src/account/export';
import { ROW_SECTIONS } from '../src/account/format';
import { MAX_IMPORT_ROWS } from '../src/account/import';
import { uuidv7 } from '../src/lib/ids';
import type { SyncResponse } from '../src/sync/protocol';
import { applyChanges } from '../src/sync/service';
import { deleteBody, seedEverything } from './account-helpers';
import { api, authed, createTestUser, jsonBody } from './helpers';

type Doc = Record<string, unknown> & { settings: Record<string, unknown> | null; user: Record<string, unknown> };
type Summary = {
  sections: Record<string, { received: number; applied: number; skipped: number; rejected: number }>;
  totals: { received: number; applied: number; skipped: number; rejected: number };
  errors: { section: string; id: string; reason: string }[];
  errors_truncated: boolean;
};

async function exportOf(token: string): Promise<{ res: Response; doc: Doc }> {
  const res = await authed(api, token)('/v1/account/export');
  expect(res.status).toBe(200);
  return { res, doc: await res.json<Doc>() };
}

async function importInto(token: string, doc: unknown): Promise<Response> {
  return authed(api, token)('/v1/account/import', jsonBody(doc));
}

async function importOk(token: string, doc: unknown): Promise<Summary> {
  const res = await importInto(token, doc);
  expect(res.status).toBe(200);
  return res.json<Summary>();
}

/**
 * What a round trip keeps: everything but the account itself (user id and creation time), the export time, and the
 * settings row's own timestamps (the settings row belongs to the account; an import rewrites it with a new updated_at).
 * Sections are compared as sets of rows (an import gives rows new server_seqs, which order the export).
 */
function comparable(doc: Doc): Record<string, unknown> {
  const { exported_at: _e, user, settings, ...rest } = doc;
  const sections = Object.fromEntries(Object.entries(rest).map(([k, v]) => [
    k, Array.isArray(v) ? [...v].sort((a, b) => JSON.stringify(a).localeCompare(JSON.stringify(b))) : v,
  ]));
  const { created_at: _c, updated_at: _u, ...settingsValues } = settings ?? {};
  return { email: user.email, settings: settingsValues, ...sections };
}

describe('GET /v1/account/export', () => {
  it('needs a signed-in user', async () => {
    expect((await api('/v1/account/export')).status).toBe(401);
  });

  it('is one JSON document of the user\'s live rows, without secrets or other users\' rows', async () => {
    const u = await createTestUser();
    const other = await createTestUser();
    const pushed = await seedEverything(u.userId);
    await seedEverything(other.userId);
    const { res, doc } = await exportOf(u.accessToken);

    expect(res.headers.get('content-type')).toContain('application/json');
    expect(res.headers.get('content-disposition')).toMatch(/^attachment; filename="eddy-export-\d{4}-\d{2}-\d{2}\.json"$/);
    expect(res.headers.get('cache-control')).toBe('no-store');
    expect(doc).toMatchObject({ format: 'eddy-export', version: 1, user: { id: u.userId, email: null } });
    expect(Object.keys(doc)).toEqual(['format', 'version', 'exported_at', 'user', 'settings', ...ROW_SECTIONS, 'hevy_exercise_map']);
    expect(doc.settings).toMatchObject({ units: 'imperial', timezone: 'Europe/Berlin', default_rest_s: 150, preferences: { tracks_rir: true } });
    expect(doc.settings).not.toHaveProperty('id');

    const live = pushed.filter((c) => c.row.deleted_at === null);
    for (const section of ROW_SECTIONS) {
      const ids = (doc[section] as { id: string }[]).map((r) => r.id).sort();
      expect(ids, section).toEqual(live.filter((c) => c.table === section).map((c) => c.row.id as string).sort());
    }
    // Wire form: JSON columns are JSON, booleans are booleans, and no sync bookkeeping or storage paths.
    for (const section of ROW_SECTIONS) {
      for (const row of doc[section] as Record<string, unknown>[]) {
        expect(row).not.toHaveProperty('user_id');
        expect(row).not.toHaveProperty('server_seq');
        expect(row).not.toHaveProperty('deleted_at');
      }
    }
    expect((doc.sets as Record<string, unknown>[])[0]!.rir_estimated).toBe(false);
    expect((doc.routines as Record<string, unknown>[])[0]!.doc).toMatchObject({ v: 1 });
    expect(doc.progress_photos).toEqual([expect.not.objectContaining({ r2_key: expect.anything() })]);
    expect(doc.hevy_exercise_map).toEqual([{ hevy_name: 'Bench Press (Barbell)', exercise_id: 'barbell-bench-press' }]);

    const text = JSON.stringify(doc);
    const keyHash = await env.DB.prepare('SELECT key_hash FROM api_keys WHERE user_id = ?').bind(u.userId).first<string>('key_hash');
    expect(text).not.toContain(keyHash!);
    expect(text).not.toContain(other.userId);
    expect(text).not.toMatch(/refresh_hash|key_hash|access_token|refresh_token/);
  });

  it('reads a long history in pages', async () => {
    const u = await createTestUser();
    const n = EXPORT_PAGE_ROWS + 5;
    const t = '2026-09-01T00:00:00.000Z';
    const stmt = env.DB.prepare(
      `INSERT INTO body_measurements (id, kind, value, unit, source, at, user_id, created_at, updated_at, server_seq)
       VALUES (?, 'weight', ?, 'kg', 'manual', ?, ?, ?, ?, ?)`,
    );
    await env.DB.batch(Array.from({ length: n }, (_, i) => stmt.bind(uuidv7(), 80 + i / 1000, t, u.userId, t, t, 10 + i)));
    const { doc } = await exportOf(u.accessToken);
    const rows = doc.body_measurements as { id: string }[];
    expect(rows).toHaveLength(n);
    expect(new Set(rows.map((r) => r.id)).size).toBe(n);
  });
});

describe('POST /v1/account/import', () => {
  it('round trip: export, delete the account, import into a new one, export again: the same data', async () => {
    const original = await createTestUser();
    await seedEverything(original.userId);
    const { doc: before } = await exportOf(original.accessToken);
    expect((await authed(api, original.accessToken)('/v1/account', deleteBody())).status).toBe(200);

    const fresh = await createTestUser();
    const summary = await importOk(fresh.accessToken, before);
    expect(summary.errors).toEqual([]);
    expect(summary.totals.rejected).toBe(0);
    expect(summary.sections.workouts).toEqual({ received: 1, applied: 1, skipped: 0, rejected: 0 });
    expect(summary.sections.sets).toEqual({ received: 2, applied: 2, skipped: 0, rejected: 0 });
    expect(summary.sections.settings).toEqual({ received: 1, applied: 1, skipped: 0, rejected: 0 });
    expect(summary.sections.hevy_exercise_map).toEqual({ received: 1, applied: 1, skipped: 0, rejected: 0 });
    // Photos are listed in the export, but the images are not in the file: never imported.
    expect(summary.sections.progress_photos).toEqual({ received: 1, applied: 0, skipped: 1, rejected: 0 });

    const { doc: after } = await exportOf(fresh.accessToken);
    expect(after.user.id).toBe(fresh.userId);
    expect(comparable(after)).toEqual(comparable({ ...before, progress_photos: [] }));
  });

  it('is idempotent: the same file again writes nothing', async () => {
    const source = await createTestUser();
    await seedEverything(source.userId);
    const { doc } = await exportOf(source.accessToken);
    await authed(api, source.accessToken)('/v1/account', deleteBody());

    const u = await createTestUser();
    await importOk(u.accessToken, doc);
    const counter = () => env.DB.prepare('SELECT value FROM sync_counters WHERE user_id = ?').bind(u.userId).first<number>('value');
    const seqBefore = await counter();
    const again = await importOk(u.accessToken, doc);
    expect(again.totals.applied).toBe(0);
    expect(again.totals.rejected).toBe(0);
    expect(again.totals.skipped).toBe(again.totals.received);
    expect(await counter()).toBe(seqBefore);
  });

  it('merges by updated_at: a newer account row is kept, an older one is replaced, and new rows are added', async () => {
    const u = await createTestUser();
    const [newer, older] = [uuidv7(), uuidv7()];
    const row = (id: string, name: string, at: string) => ({ table: 'routine_folders', row: { id, name, sort: 0, created_at: at, updated_at: at } });
    await applyChanges(env.DB, u.userId, [row(newer, 'Mine (newer)', '2026-10-05T00:00:00.000Z'), row(older, 'Mine (older)', '2026-09-01T00:00:00.000Z')]);
    const added = uuidv7();
    const file = {
      format: 'eddy-export', version: 1,
      routine_folders: [newer, older, added].map((id) => ({ id, name: `File ${id === added ? 'new' : ''}`, sort: 3, created_at: '2026-09-15T00:00:00.000Z', updated_at: '2026-09-15T00:00:00.000Z' })),
    };
    const summary = await importOk(u.accessToken, file);
    expect(summary.sections.routine_folders).toEqual({ received: 3, applied: 2, skipped: 1, rejected: 0 });
    const names = async (id: string) => env.DB.prepare('SELECT name FROM routine_folders WHERE id = ?').bind(id).first<string>('name');
    expect(await names(newer)).toBe('Mine (newer)');
    expect(await names(older)).toBe('File ');
    expect(await names(added)).toBe('File new');
  });

  it('is pulled by the next sync: imported rows get fresh server_seqs', async () => {
    const u = await createTestUser();
    const sync = (cursor: number) => authed(api, u.accessToken)('/v1/sync', jsonBody({ cursor, changes: [], contract: 4 }));
    const first = await (await sync(0)).json<SyncResponse>();
    const folder = { id: uuidv7(), name: 'Imported', sort: 0, created_at: '2025-01-01T00:00:00.000Z', updated_at: '2025-01-01T00:00:00.000Z' };
    await importOk(u.accessToken, { format: 'eddy-export', version: 1, routine_folders: [folder] });
    const next = await (await sync(first.cursor)).json<SyncResponse>();
    expect(next.changes).toEqual([{ table: 'routine_folders', row: expect.objectContaining({ ...folder, deleted_at: null }) }]);
  });

  it('never touches another account: rows whose ids belong to someone else are rejected', async () => {
    const owner = await createTestUser();
    await seedEverything(owner.userId);
    const { doc } = await exportOf(owner.accessToken);
    const ownerRows = (await env.DB.prepare('SELECT id, name, updated_at, server_seq FROM workouts WHERE user_id = ?').bind(owner.userId).all()).results;

    const intruder = await createTestUser();
    const summary = await importOk(intruder.accessToken, doc);
    expect(summary.sections.workouts).toEqual({ received: 1, applied: 0, skipped: 0, rejected: 1 });
    expect(summary.errors).toContainEqual({ section: 'workouts', id: (doc.workouts as { id: string }[])[0]!.id, reason: 'id_used_by_another_account' });
    expect(summary.totals.applied).toBe(2); // only the settings and the Hevy name match: neither has an id of its own
    expect((await env.DB.prepare('SELECT id, name, updated_at, server_seq FROM workouts WHERE user_id = ?').bind(owner.userId).all()).results).toEqual(ownerRows);
    expect(await env.DB.prepare('SELECT COUNT(*) AS n FROM workouts WHERE user_id = ?').bind(intruder.userId).first('n')).toBe(0);
  });

  it('rejects files that are not an Eddy export, other versions and oversized requests', async () => {
    const u = await createTestUser();
    const code = async (body: unknown) => {
      const res = await importInto(u.accessToken, body);
      return [res.status, (await res.json<{ error: { code: string } }>()).error.code];
    };
    expect(await code({ format: 'hevy', version: 1 })).toEqual([400, 'bad_request']);
    expect(await code({ format: 'eddy-export', version: 2 })).toEqual([400, 'unsupported_version']);
    expect(await code({ format: 'eddy-export', version: 1, workouts: [{ name: 'no id' }] })).toEqual([400, 'bad_request']);
    expect(await code({ format: 'eddy-export', version: 1, workouts: 'nope' })).toEqual([400, 'bad_request']);
    const many = Array.from({ length: MAX_IMPORT_ROWS + 1 }, () => ({ id: uuidv7(), name: 'F', sort: 0, updated_at: '2026-01-01T00:00:00.000Z' }));
    expect(await code({ format: 'eddy-export', version: 1, routine_folders: many })).toEqual([413, 'too_large']);
    const raw = await authed(api, u.accessToken)('/v1/account/import', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{' });
    expect(raw.status).toBe(400);
    expect((await api('/v1/account/import', jsonBody({ format: 'eddy-export', version: 1 }))).status).toBe(401);
  });

  it('reports rows the sync rules refuse and imports the rest', async () => {
    const u = await createTestUser();
    const good = { id: uuidv7(), name: 'Good', sort: 0, updated_at: '2026-01-01T00:00:00.000Z' };
    const summary = await importOk(u.accessToken, {
      format: 'eddy-export', version: 1,
      routine_folders: [good, { id: 'not-a-uuid', name: 'Bad', sort: 0, updated_at: '2026-01-01T00:00:00.000Z' }],
      routines: [{ id: uuidv7(), folder_id: null, name: 'Broken', notes: null, doc: { v: 9 }, sort: 0, updated_at: '2026-01-01T00:00:00.000Z' }],
    });
    expect(summary.sections.routine_folders).toEqual({ received: 2, applied: 1, skipped: 0, rejected: 1 });
    expect(summary.errors).toEqual([
      { section: 'routine_folders', id: 'not-a-uuid', reason: 'invalid_id' },
      { section: 'routines', id: expect.any(String), reason: 'invalid_doc' },
    ]);
  });
});
