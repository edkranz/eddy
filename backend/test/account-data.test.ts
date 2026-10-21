import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { FOLLOWUP_QUERY_BUDGET, runImportFollowups } from '../src/account/followups';
import { COACH_SECTIONS, DOCUMENT_SECTIONS, EXPORT_CONTRACT, EXPORT_PAGE_ROWS, MAX_IMPORT_BYTES, MAX_IMPORT_ROWS, ROW_SECTIONS, SECTION_PART_ROWS } from '../src/account/format';
import { importDocument, parseImportDocument } from '../src/account/import';
import { uuidv7 } from '../src/lib/ids';
import { countQueries } from '../src/lib/query-count';
import type { SyncResponse } from '../src/sync/protocol';
import { applyChanges } from '../src/sync/service';
import { deleteBody, type Doc, exportOf, type Row, seedEverything } from './account-helpers';
import { api, authed, createTestUser, jsonBody } from './helpers';

type Summary = {
  sections: Record<string, { received: number; applied: number; skipped: number; rejected: number }>;
  totals: { received: number; applied: number; skipped: number; rejected: number };
  errors: { section: string; id: string; reason: string }[];
  errors_truncated: boolean;
  followups: boolean;
};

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

const counter = (userId: string) => env.DB.prepare('SELECT value FROM sync_counters WHERE user_id = ?').bind(userId).first<number>('value');
const T0 = Date.parse('2026-03-02T00:00:00.000Z');
const at = (days: number, minutes = 0) => new Date(T0 + days * 86_400_000 + minutes * 60_000).toISOString();

describe('GET /v1/account/export', () => {
  it('needs a signed-in user', async () => {
    expect((await api('/v1/account/export')).status).toBe(401);
    expect((await api('/v1/account/export?cursor=x')).status).toBe(401);
  });

  it('pages one document of the user\'s live rows, without secrets or other users\' rows', async () => {
    const u = await createTestUser();
    const other = await createTestUser();
    const pushed = await seedEverything(u.userId);
    await seedEverything(other.userId);
    const { doc, pages } = await exportOf(u.accessToken);

    expect(doc).toMatchObject({ format: 'eddy-export', version: 1, user: { id: u.userId, email: null } });
    expect(Object.keys(doc)).toEqual(['format', 'version', 'exported_at', 'user', 'settings', ...ROW_SECTIONS, 'hevy_exercise_map', ...COACH_SECTIONS]);
    expect(doc.settings).toMatchObject({ units: 'imperial', timezone: 'Europe/Berlin', default_rest_s: 150, preferences: { tracks_rir: true } });
    expect(doc.settings).not.toHaveProperty('id');
    // Sections come in document order, and empty ones are passed over without a page of their own.
    const named = pages.map((p) => p.section).filter((s) => s !== null);
    expect(named).toEqual(DOCUMENT_SECTIONS.filter((s) => named.includes(s)));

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
    expect(doc.hevy_exercise_map).toEqual([{ hevy_name: 'Bench Press (Barbell)', exercise_id: 'barbell-bench-press-medium-grip' }]);

    const text = JSON.stringify(doc);
    const keyHash = await env.DB.prepare('SELECT key_hash FROM api_keys WHERE user_id = ?').bind(u.userId).first<string>('key_hash');
    expect(text).not.toContain(keyHash!);
    expect(text).not.toContain(other.userId);
    expect(text).not.toMatch(/refresh_hash|key_hash|access_token|refresh_token/);
  });

  it('an app from before export contracts gets only the sections it knows; one that sends the contract gets all', async () => {
    const u = await createTestUser();
    await seedEverything(u.userId);
    const newer = ['user_exercise_settings', ...COACH_SECTIONS];
    const old = await exportOf(u.accessToken, { contract: null });
    expect(Object.keys(old.doc)).toEqual(['format', 'version', 'exported_at', 'user', 'settings', ...ROW_SECTIONS.filter((s) => !newer.includes(s)), 'hevy_exercise_map']);
    expect(old.pages.map((p) => p.section).filter((s) => s !== null && newer.includes(s))).toEqual([]);
    expect((await exportOf(u.accessToken, { contract: 1 })).doc).toEqual({ ...old.doc, exported_at: expect.any(String) });
    const current = await exportOf(u.accessToken, { contract: EXPORT_CONTRACT });
    for (const s of newer) expect((current.doc[s] as unknown[]).length, s).toBeGreaterThan(0);
    // The contract rides in the cursor: page requests need not repeat it.
    expect((await authed(api, u.accessToken)('/v1/account/export?contract=x')).status).toBe(400);
  });

  it('keeps the payload last in every body, so the app copies it into the file as sent', async () => {
    const u = await createTestUser();
    await seedEverything(u.userId);
    const get = authed(api, u.accessToken);
    const head = await (await get('/v1/account/export')).text();
    expect(head.startsWith('{"document":{"format":"eddy-export","version":1,')).toBe(true);
    expect(head).toMatch(/\},"next":"[A-Za-z0-9_-]+"\}$/);
    const page = await (await get(`/v1/account/export?cursor=${JSON.parse(head).next}`)).text();
    expect(page.startsWith('{"section":"equipment_profiles","rows":[')).toBe(true);
    expect(page).toMatch(/\],"next":("[A-Za-z0-9_-]+"|null)\}$/);
  });

  it('reads a long history in pages, each bounded by the server_seq when the export began', async () => {
    const u = await createTestUser();
    const n = EXPORT_PAGE_ROWS + 5;
    const t = '2026-09-01T00:00:00.000Z';
    const stmt = env.DB.prepare(
      `INSERT INTO body_measurements (id, kind, value, unit, source, at, user_id, created_at, updated_at, server_seq)
       VALUES (?, 'weight', ?, 'kg', 'manual', ?, ?, ?, ?, ?)`,
    );
    const ids = Array.from({ length: n }, () => uuidv7());
    await env.DB.batch([
      ...ids.map((id, i) => stmt.bind(id, 80 + i / 1000, t, u.userId, t, t, 10 + i)),
      env.DB.prepare('UPDATE sync_counters SET value = ? WHERE user_id = ?').bind(10 + n, u.userId),
    ]);
    // A tombstone is never read.
    await env.DB.prepare('UPDATE body_measurements SET deleted_at = ? WHERE id = ?').bind(t, ids[3]).run();

    const get = authed(api, u.accessToken);
    const { next } = await (await get('/v1/account/export')).json<{ next: string }>();
    // The equipment_profiles … skill_measurements sections before it are empty: the first page is body_measurements.
    const first = await (await get(`/v1/account/export?cursor=${next}`)).json<{ section: string; rows: Row[]; next: string }>();
    expect(first.section).toBe('body_measurements');
    expect(first.rows).toHaveLength(EXPORT_PAGE_ROWS); // the tombstone is skipped, not counted

    // While the export runs: a row already exported is edited (its seq moves past the bound) and a row is added.
    const edited = ids[0]!;
    await applyChanges(env.DB, u.userId, [
      { table: 'body_measurements', row: { id: edited, kind: 'weight', value: 99, unit: 'kg', source: 'manual', at: t, updated_at: '2026-10-01T00:00:00.000Z' } },
      { table: 'body_measurements', row: { id: uuidv7(), kind: 'weight', value: 70, unit: 'kg', source: 'manual', at: t, updated_at: '2026-10-01T00:00:00.000Z' } },
    ]);

    const rows = [...first.rows];
    let cursor: string | null = first.next;
    while (cursor !== null) {
      const page: { section: string | null; rows: Row[]; next: string | null } =
        await (await get(`/v1/account/export?cursor=${cursor}`)).json();
      if (page.section === 'body_measurements') rows.push(...page.rows);
      cursor = page.next;
    }
    expect(rows.map((r) => r.id)).toEqual(ids.filter((id) => id !== ids[3]));
    expect(rows.find((r) => r.id === edited)!.value).toBe(80);
  });

  it('refuses a cursor it did not write', async () => {
    const u = await createTestUser();
    const res = await authed(api, u.accessToken)('/v1/account/export?cursor=bm90LWEtY3Vyc29y');
    expect(res.status).toBe(400);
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
    expect(summary.followups).toBe(true);
    const finish = await authed(api, fresh.accessToken)('/v1/account/import/finish', { method: 'POST' });
    expect(await finish.json()).toEqual({ done: true });

    const { doc: after } = await exportOf(fresh.accessToken);
    expect(after.user.id).toBe(fresh.userId);
    expect(comparable(after)).toEqual(comparable({ ...before, progress_photos: [] }));
  });

  it('is idempotent: the same file again writes nothing and fails nothing', async () => {
    const source = await createTestUser();
    await seedEverything(source.userId);
    const { doc } = await exportOf(source.accessToken);
    await authed(api, source.accessToken)('/v1/account', deleteBody());

    const u = await createTestUser();
    await importOk(u.accessToken, doc);
    const seqBefore = await counter(u.userId);
    const again = await importOk(u.accessToken, doc);
    expect(again.totals.applied).toBe(0);
    expect(again.totals.rejected).toBe(0);
    expect(again.totals.skipped).toBe(again.totals.received);
    expect(again.followups).toBe(false);
    expect(await counter(u.userId)).toBe(seqBefore);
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

  it('tells an id of the reference library apart from another account\'s', async () => {
    const u = await createTestUser();
    const id = uuidv7();
    const now = '2026-01-01T00:00:00.000Z';
    await env.DB.prepare(`INSERT INTO foods (id, user_id, source, name, protein_per_100g, created_at, updated_at) VALUES (?, NULL, 'afcd', 'Oats', 12, ?, ?)`)
      .bind(id, now, now).run();
    const summary = await importOk(u.accessToken, {
      format: 'eddy-export', version: 1,
      foods: [{ id, name: 'Mine', brand: null, barcode: null, protein_per_100g: 10, kcal_per_100g: null, servings: [], updated_at: now }],
    });
    expect(summary.errors).toEqual([{ section: 'foods', id, reason: 'id_used_by_reference_data' }]);
  });

  it('adds Hevy matches only for exercises the account can see', async () => {
    const u = await createTestUser();
    const custom = uuidv7();
    const now = '2026-01-01T00:00:00.000Z';
    const summary = await importOk(u.accessToken, {
      format: 'eddy-export', version: 1,
      exercises: [{
        id: custom, name: 'Towel row', source: 'custom', category: 'strength', equipment: [], mechanic: null, force: null, level: null,
        instructions: [], tracking_type: 'bodyweight_reps', bw_factor: 0.6, eccentric_heavy: false, straight_arm: false,
        muscles: [{ muscle_id: 'lats', role: 'primary' }], media: [], aliases: [], ref_version: null, created_at: now, updated_at: now,
      }],
      hevy_exercise_map: [
        { hevy_name: 'Towel Row', exercise_id: custom },
        { hevy_name: 'Bench Press (Barbell)', exercise_id: 'barbell-bench-press-medium-grip' },
        { hevy_name: 'Nope', exercise_id: 'not-an-exercise' },
      ],
    });
    expect(summary.sections.hevy_exercise_map).toEqual({ received: 3, applied: 2, skipped: 0, rejected: 1 });
    expect(summary.errors).toEqual([{ section: 'hevy_exercise_map', id: 'Nope', reason: 'unknown_exercise' }]);
  });

  it('rejects files that are not an Eddy export, other versions, unknown sections and oversized requests', async () => {
    const u = await createTestUser();
    const code = async (body: unknown) => {
      const res = await importInto(u.accessToken, body);
      return [res.status, (await res.json<{ error: { code: string; message: string } }>()).error.code];
    };
    expect(await code({ format: 'hevy', version: 1 })).toEqual([400, 'bad_request']);
    expect(await code({ format: 'eddy-export', version: 2 })).toEqual([400, 'unsupported_version']);
    expect(await code({ format: 'eddy-export', version: 1, workouts: [{ name: 'no id' }] })).toEqual([400, 'bad_request']);
    expect(await code({ format: 'eddy-export', version: 1, workouts: 'nope' })).toEqual([400, 'bad_request']);
    const typo = await importInto(u.accessToken, { format: 'eddy-export', version: 1, workout: [] });
    expect(typo.status).toBe(400);
    expect((await typo.json<{ error: { message: string } }>()).error.message).toContain('workout');
    const many = Array.from({ length: MAX_IMPORT_ROWS + 1 }, () => ({ id: uuidv7(), name: 'F', sort: 0, updated_at: '2026-01-01T00:00:00.000Z' }));
    expect(await code({ format: 'eddy-export', version: 1, routine_folders: many })).toEqual([413, 'too_large']);
    const routines = Array.from({ length: SECTION_PART_ROWS.routines! + 1 }, () => ({ id: uuidv7(), updated_at: '2026-01-01T00:00:00.000Z' }));
    expect(await code({ format: 'eddy-export', version: 1, routines })).toEqual([413, 'too_large']);
    const raw = await authed(api, u.accessToken)('/v1/account/import', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{' });
    expect(raw.status).toBe(400);
    expect((await api('/v1/account/import', jsonBody({ format: 'eddy-export', version: 1 }))).status).toBe(401);
  });

  it('refuses a body over the byte limit before reading it', async () => {
    const u = await createTestUser();
    const body = JSON.stringify({ format: 'eddy-export', version: 1, exported_at: 'x'.repeat(MAX_IMPORT_BYTES) });
    const res = await authed(api, u.accessToken)('/v1/account/import', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body });
    expect(res.status).toBe(413);
    expect((await res.json<{ error: { code: string } }>()).error.code).toBe('too_large');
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

  it('checks unique columns up front and caps the row-by-row retry of a failed batch', async () => {
    const u = await createTestUser();
    const now = '2026-01-01T00:00:00.000Z';
    const workout = (externalRef: string | null) => ({
      id: uuidv7(), name: 'W', started_at: now, ended_at: now, routine_id: null, planned_workout_id: null,
      equipment_profile_id: null, source: 'hevy', notes: null, external_ref: externalRef, created_at: now, updated_at: now,
    });
    const first = workout('hevy:1');
    await importOk(u.accessToken, { format: 'eddy-export', version: 1, workouts: [first] });
    // Clashes with the stored row and with each other: refused without failing the batch.
    const clash = [workout('hevy:1'), workout('hevy:2'), workout('hevy:2')];
    const counted = countQueries(env.DB);
    const summary = await importDocument(counted.db, u.userId, parseImportDocument({ format: 'eddy-export', version: 1, workouts: clash }));
    expect(summary.sections.workouts).toEqual({ received: 3, applied: 1, skipped: 0, rejected: 2 });
    expect(summary.errors.map((e) => e.reason)).toEqual([
      `duplicate: external_ref already used by ${first.id}`, `duplicate: external_ref already used by ${clash[1]!.id}`,
    ]);
    expect(counted.queries).toBe(3); // existing ids, the external_ref lookup, one write batch

    // Rows the database refuses (name, NOT NULL, left out): the retry stops after a few rows, whatever the part size.
    const broken = Array.from({ length: 300 }, () => ({ id: uuidv7(), sort: 0, updated_at: now }));
    const counted2 = countQueries(env.DB);
    const result = await importDocument(counted2.db, u.userId, parseImportDocument({ format: 'eddy-export', version: 1, routine_folders: broken }));
    expect(result.sections.routine_folders!.rejected).toBe(300);
    // 100 errors listed: the 10 rows retried (their constraint messages), then rows not written.
    expect(result.errors.filter((e) => e.reason === 'not_written')).toHaveLength(90);
    expect(counted2.queries).toBeLessThan(20);
  });
});

describe('import budget: a full part stays far inside a Worker invocation', () => {
  /** Imports `doc` through the route's own code with every D1 query counted. */
  async function countedImport(userId: string, doc: unknown) {
    const counted = countQueries(env.DB);
    const summary = await importDocument(counted.db, userId, parseImportDocument(doc));
    return { summary, queries: counted.queries };
  }

  it('a full part of GTG sets: a handful of queries, and the same part again writes nothing', async () => {
    const u = await createTestUser();
    const program = uuidv7();
    const doc = {
      format: 'eddy-export', version: 1,
      gtg_programs: [{
        id: program, exercise_id: 'pullups', reps_per_set: 5, window_start: '09:00', window_end: '17:00', interval_min: 60,
        weekdays: [1, 2, 3, 4, 5], active: true, current_max: 10, max_tested_at: null, paused_until: null, schedule_mode: 'rest',
        min_spacing_min: 30, created_at: at(0), updated_at: at(0),
      }],
      // Answers to prompts an hour apart: the prompt race checks would be ~3 queries per row.
      gtg_sets: Array.from({ length: MAX_IMPORT_ROWS - 1 }, (_, i) => ({
        id: uuidv7(), program_id: program, exercise_id: 'pullups', reps: 5, status: 'done', at: at(0, 60 * i + 5),
        prompt_at: at(0, 60 * i), created_at: at(0, 60 * i + 5), updated_at: at(0, 60 * i + 5),
      })),
    };
    const first = await countedImport(u.userId, doc);
    expect(first.summary.totals).toEqual({ received: MAX_IMPORT_ROWS, applied: MAX_IMPORT_ROWS, skipped: 0, rejected: 0 });
    expect(first.queries).toBe(5); // program: ids, write; sets: ids, prompt keys, write (the old path: ~3 per set)
    const again = await countedImport(u.userId, doc);
    expect(again.summary.totals).toEqual({ received: MAX_IMPORT_ROWS, applied: 0, skipped: MAX_IMPORT_ROWS, rejected: 0 });
    expect(again.queries).toBe(3); // the lookups only
  });

  it('a part of runs and run plans on 200 dates: no per-date matching in the request', async () => {
    const u = await createTestUser();
    const activities = Array.from({ length: MAX_IMPORT_ROWS - SECTION_PART_ROWS.planned_workouts! }, (_, i) => ({
      id: uuidv7(), hk_uuid: `hk-${uuidv7()}`, type: 'run', started_at: at(i, 600), ended_at: at(i, 640), distance_m: 8000, hr_avg: 150,
      hr_max: 170, ascent_m: null, descent_m: null, intensity_override: null, meta: {}, created_at: at(i, 640), updated_at: at(i, 640),
    }));
    const plans = Array.from({ length: SECTION_PART_ROWS.planned_workouts! }, (_, i) => ({
      id: uuidv7(), date: at(i).slice(0, 10), name: 'Easy run', status: 'done', created_by: 'claude', rationale: null,
      equipment_profile_id: null, variant_group: null, doc: { v: 1, type: 'easy', distance_km: 8 }, engine_warnings: [],
      start_time: null, remind_before_min: null, kind: 'run', activity_id: activities[i]!.id, match_locked: 0,
      created_at: at(i), updated_at: at(i),
    }));
    const { summary, queries } = await countedImport(u.userId, { format: 'eddy-export', version: 1, activities, planned_workouts: plans });
    expect(summary.errors).toEqual([]);
    expect(summary.totals.applied).toBe(MAX_IMPORT_ROWS);
    expect(queries).toBe(9); // runs: ids, hk_uuids, write; plans: ids, stored plans, linked runs, settings, rest days, write
  });
});

describe('POST /v1/account/import/finish: the work an import leaves for later', () => {
  it('matches runs to plans and hides duplicate activities in bounded steps until done', async () => {
    const u = await createTestUser();
    const weeks = 30;
    // One week apart: every week is its own window. A run, the same run from a second source, and an unmatched run plan.
    const runs = Array.from({ length: weeks }, (_, w) => ({
      id: uuidv7(), hk_uuid: `hk-${uuidv7()}`, type: 'run', started_at: at(7 * w, 0), ended_at: at(7 * w, 40), distance_m: 8000,
      hr_avg: null, hr_max: null, ascent_m: null, descent_m: null, intensity_override: null, meta: { product_type: 'Watch6,1' },
      created_at: at(7 * w, 40), updated_at: at(7 * w, 40),
    }));
    const copies = runs.map((r) => ({
      ...r, id: uuidv7(), hk_uuid: `hk-${uuidv7()}`, started_at: new Date(Date.parse(r.started_at) + 60_000).toISOString(),
      meta: { source_bundle_id: 'com.other' },
    }));
    const plans = runs.map((r) => ({
      id: uuidv7(), date: r.started_at.slice(0, 10), name: 'Run', status: 'planned', created_by: 'claude', rationale: null,
      equipment_profile_id: null, variant_group: null, doc: { v: 1, type: 'easy', distance_km: 8 }, engine_warnings: [], start_time: null,
      remind_before_min: null, kind: 'run', activity_id: null, match_locked: 0, created_at: r.started_at, updated_at: r.started_at,
    }));
    const summary = await importOk(u.accessToken, { format: 'eddy-export', version: 1, activities: [...runs, ...copies], planned_workouts: plans });
    expect(summary.totals.rejected).toBe(0);
    expect(summary.followups).toBe(true);
    const matched = async () => (await env.DB.prepare(`SELECT COUNT(*) AS n FROM planned_workouts WHERE user_id = ? AND activity_id IS NOT NULL AND status = 'done'`)
      .bind(u.userId).first<number>('n'));
    const hidden = async () => (await env.DB.prepare('SELECT COUNT(*) AS n FROM activities WHERE user_id = ? AND duplicate_of IS NOT NULL')
      .bind(u.userId).first<number>('n'));
    expect(await matched()).toBe(0);
    expect(await hidden()).toBe(0);

    let calls = 0;
    for (let done = false; !done; calls++) {
      expect(calls).toBeLessThan(20);
      const progress = await runImportFollowups(env.DB, u.userId);
      expect(progress.queries).toBeLessThanOrEqual(FOLLOWUP_QUERY_BUDGET);
      done = progress.done;
    }
    expect(calls).toBeGreaterThan(1); // bounded: one call does not walk 30 weeks of run matching
    expect(await matched()).toBe(weeks);
    expect(await hidden()).toBe(weeks);
    const res = await authed(api, u.accessToken)('/v1/account/import/finish', { method: 'POST' });
    expect(await res.json()).toEqual({ done: true });
  });

  it('is finished by the cron when the app never calls it', async () => {
    const u = await createTestUser();
    const run = {
      id: uuidv7(), hk_uuid: `hk-${uuidv7()}`, type: 'run', started_at: at(0, 0), ended_at: at(0, 40), distance_m: 8000, hr_avg: null,
      hr_max: null, ascent_m: null, descent_m: null, intensity_override: null, meta: {}, created_at: at(0, 40), updated_at: at(0, 40),
    };
    const plan = {
      id: uuidv7(), date: at(0).slice(0, 10), name: 'Run', status: 'planned', created_by: 'claude', rationale: null,
      equipment_profile_id: null, variant_group: null, doc: { v: 1, type: 'easy', distance_km: 8 }, engine_warnings: [], start_time: null,
      remind_before_min: null, kind: 'run', activity_id: null, match_locked: 0, created_at: at(0), updated_at: at(0),
    };
    await importOk(u.accessToken, { format: 'eddy-export', version: 1, activities: [run], planned_workouts: [plan] });
    const { runQuarterHour } = await import('../src/cron');
    // Other users' followups from earlier tests may be first in line: run until this one is done.
    for (let i = 0; i < 30 && await env.DB.prepare('SELECT 1 FROM import_followups WHERE user_id = ?').bind(u.userId).first(); i++) {
      await runQuarterHour(env, Date.now());
    }
    expect(await env.DB.prepare('SELECT activity_id FROM planned_workouts WHERE id = ?').bind(plan.id).first('activity_id')).toBe(run.id);
  });
});
