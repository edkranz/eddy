import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { planDoc, seedTestExercises } from './m4-fixtures';

async function setup() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  return { ...u, ex, client: await connectDirect(u.userId) };
}

type Folder = { id: string; name: string; sort: number };
type List = { folders: Folder[]; routines: { id: string; name: string; folder_id: string | null }[] };

describe('routine folder and delete tools', () => {
  it('creates, renames and deletes folders, moving routines out', async () => {
    const { client, ex, userId } = await setup();
    const strength = await callJson<Folder>(client, 'create_routine_folder', { name: 'Strength' });
    expect(strength).toMatchObject({ name: 'Strength', sort: 0 });
    expect((await callJson<Folder>(client, 'create_routine_folder', { name: 'Mobility' })).sort).toBe(1);
    expect(await callError(client, 'create_routine_folder', { name: 'strength' })).toMatch(/already exists/);

    const renamed = await callJson<Folder>(client, 'rename_routine_folder', { folder: 'Strength', name: 'Strength 5x5' });
    expect(renamed).toMatchObject({ id: strength.id, name: 'Strength 5x5' });

    const r = await callJson<{ id: string }>(client, 'create_routine', { name: 'Upper A', folder_id: strength.id, doc: planDoc(ex.bench, 3) });
    const del = await callJson<{ routines: { moved_out_of_folder: string[] } }>(client, 'delete_routine_folder', { folder: strength.id });
    expect(del.routines.moved_out_of_folder).toEqual([r.id]);
    const list = await callJson<List>(client, 'list_routines');
    expect(list.folders.map((f) => f.name)).toEqual(['Mobility']);
    expect(list.routines).toMatchObject([{ id: r.id, folder_id: null }]);
    const row = await env.DB.prepare('SELECT deleted_at FROM routine_folders WHERE id = ? AND user_id = ?').bind(strength.id, userId).first<{ deleted_at: string | null }>();
    expect(row?.deleted_at).not.toBeNull();
  });

  it('deletes a folder with its routines, and single routines by name', async () => {
    const { client, ex } = await setup();
    const f = await callJson<Folder>(client, 'create_routine_folder', { name: 'Old' });
    await callJson(client, 'create_routine', { name: 'Old A', folder_id: f.id, doc: planDoc(ex.bench, 3) });
    await callJson(client, 'create_routine', { name: 'Keep', doc: planDoc(ex.squat, 3) });
    const solo = await callJson<{ id: string }>(client, 'create_routine', { name: 'Legs B', doc: planDoc(ex.squat, 3) });
    await callJson(client, 'delete_routine_folder', { folder: 'Old', delete_routines: true });
    await callJson(client, 'delete_routine', { routine: 'legs b' });
    expect((await callJson<List>(client, 'list_routines')).routines.map((r) => r.name)).toEqual(['Keep']);
    expect(await callError(client, 'delete_routine', { routine: solo.id })).toMatch(/not found/);
    expect(await callError(client, 'delete_routine', { routine: 'Kep' })).toMatch(/did you mean 'Keep'/);
    expect(await callError(client, 'rename_routine_folder', { folder: 'nope', name: 'x' })).toMatch(/routine folder 'nope' not found/);
  });

  it("never touches another user's routines or folders", async () => {
    const a = await setup();
    const b = await setup();
    const f = await callJson<Folder>(a.client, 'create_routine_folder', { name: 'Mine' });
    const r = await callJson<{ id: string }>(a.client, 'create_routine', { name: 'Mine A', doc: planDoc(a.ex.bench, 3) });
    expect(await callError(b.client, 'rename_routine_folder', { folder: f.id, name: 'Stolen' })).toMatch(/not found/);
    expect(await callError(b.client, 'delete_routine_folder', { folder: 'Mine' })).toMatch(/not found/);
    expect(await callError(b.client, 'delete_routine', { routine: r.id })).toMatch(/not found/);
    const list = await callJson<List>(a.client, 'list_routines');
    expect(list.folders.map((x) => x.name)).toEqual(['Mine']);
    expect(list.routines.map((x) => x.id)).toEqual([r.id]);
  });
});
