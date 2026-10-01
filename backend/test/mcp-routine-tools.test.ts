import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { planDoc, seedTestExercises } from './m4-fixtures';

async function setup() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  const folderId = crypto.randomUUID();
  const now = new Date().toISOString();
  await env.DB.prepare(`INSERT INTO routine_folders (id, name, sort, user_id, created_at, updated_at, deleted_at, server_seq) VALUES (?, 'Strength', 0, ?, ?, ?, NULL, 1)`)
    .bind(folderId, u.userId, now, now).run();
  return { ...u, ex, folderId, client: await connectDirect(u.userId) };
}

type Routine = { id: string; name: string; folder_id: string | null; notes: string | null; doc: { blocks: { items: { exercise_id: string }[] }[] }; sort: number };

describe('routine tools', () => {
  it('creates, lists and updates a routine', async () => {
    const { client, ex, folderId, userId } = await setup();
    const created = await callJson<Routine>(client, 'create_routine', { name: 'Upper A', folder_id: folderId, doc: planDoc(ex.bench, 3) });
    expect(created).toMatchObject({ name: 'Upper A', folder_id: folderId, sort: 0 });

    const list = await callJson<{ folders: { id: string; name: string }[]; routines: Routine[] }>(client, 'list_routines');
    expect(list.folders).toEqual([{ id: folderId, name: 'Strength', sort: 0 }]);
    expect(list.routines.map((r) => r.id)).toEqual([created.id]);

    const updated = await callJson<Routine>(client, 'update_routine', { id: created.id, name: 'Upper A (v2)', notes: 'Pause reps', doc: planDoc(ex.pushup, 4) });
    expect(updated).toMatchObject({ name: 'Upper A (v2)', notes: 'Pause reps', folder_id: folderId });
    expect(updated.doc.blocks[0]!.items[0]!.exercise_id).toBe(ex.pushup);

    const row = await env.DB.prepare('SELECT user_id, server_seq FROM routines WHERE id = ?').bind(created.id).first<{ user_id: string; server_seq: number }>();
    expect(row?.user_id).toBe(userId);
    expect(row?.server_seq).toBeGreaterThan(0);
  });

  it('explains unknown exercises, folders and routines', async () => {
    const { client, ex } = await setup();
    expect(await callError(client, 'create_routine', { name: 'X', doc: planDoc('bench-pres', 3) })).toMatch(/exercise 'bench-pres' not found; did you mean/);
    expect(await callError(client, 'create_routine', { name: 'X', folder_id: 'nope', doc: planDoc(ex.bench, 3) })).toMatch(/routine folder 'nope' not found; list_routines shows folder ids/);
    expect(await callError(client, 'update_routine', { id: 'nope', name: 'Y' })).toMatch(/routine 'nope' not found; call list_routines/);
  });

  it('rejects a doc without sets through schema validation', async () => {
    const { client, ex } = await setup();
    const bad = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: ex.bench, sets: [] }] }] };
    expect(await callError(client, 'create_routine', { name: 'X', doc: bad })).toMatch(/Input validation error/);
  });
});
