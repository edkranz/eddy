import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

async function setup() {
  const u = await createTestUser(env);
  return { ...u, client: await connectDirect(u.userId) };
}

type Ex = { exercise_id: string; name: string; category: string; tracking_type: string; equipment: string[]; primary_muscles: string[]; secondary_muscles: string[]; straight_arm: boolean };
const base = { name: 'Zercher Good Morning X', category: 'strength', tracking_type: 'weight_reps', equipment: ['barbell'], primary_muscles: ['hamstrings'], secondary_muscles: ['glutes', 'lower_back'] };

describe('custom exercise tools', () => {
  it('creates an exercise usable in searches and logs, updates and deletes it', async () => {
    const { client, userId } = await setup();
    const { exercise } = await callJson<{ exercise: Ex }>(client, 'create_custom_exercise', base);
    expect(exercise).toMatchObject({ name: base.name, equipment: ['barbell'], primary_muscles: ['hamstrings'], secondary_muscles: ['glutes', 'lower_back'] });
    expect(exercise.exercise_id).toMatch(/^[0-9a-f-]{36}$/);
    const row = await env.DB.prepare('SELECT source, user_id, server_seq FROM exercises WHERE id = ?').bind(exercise.exercise_id).first<{ source: string; user_id: string; server_seq: number }>();
    expect(row).toMatchObject({ source: 'custom', user_id: userId });
    expect(row!.server_seq).toBeGreaterThan(0);

    const found = await callJson<{ results: { exercise_id: string }[] }>(client, 'search_exercises', { q: 'zercher good morning' });
    expect(found.results.map((r) => r.exercise_id)).toContain(exercise.exercise_id);
    await callJson(client, 'log_workout', { exercises: [{ exercise_id: exercise.exercise_id, sets: [{ weight_kg: 40, reps: 8 }] }] });

    const upd = await callJson<{ exercise: Ex }>(client, 'update_custom_exercise', { exercise: base.name, secondary_muscles: ['glutes'], straight_arm: false, name: 'Zercher GM X' });
    expect(upd.exercise).toMatchObject({ exercise_id: exercise.exercise_id, name: 'Zercher GM X', secondary_muscles: ['glutes'], primary_muscles: ['hamstrings'] });

    const del = await callJson<{ deleted: string }>(client, 'delete_custom_exercise', { exercise: exercise.exercise_id });
    expect(del.deleted).toBe(exercise.exercise_id);
    const after = await callJson<{ results: { exercise_id: string }[] }>(client, 'search_exercises', { q: 'zercher' });
    expect(after.results.map((r) => r.exercise_id)).not.toContain(exercise.exercise_id);
  });

  it('custom exercise stores normalised equipment_alternatives', async () => {
    const { client } = await setup();
    const { exercise } = await callJson<{ exercise: Ex & { equipment_alternatives: string[][] } }>(client, 'create_custom_exercise', {
      ...base, name: 'Alt Equipment Row X', equipment: ['barbell', 'Squat Rack'], equipment_alternatives: [['Rings'], ['TRX'], ['bodyweight']],
    });
    expect(exercise.equipment).toEqual(['barbell', 'squat_rack']);
    expect(exercise.equipment_alternatives).toEqual([['rings'], ['suspension_trainer'], []]);
    const row = await env.DB.prepare('SELECT equipment_alternatives FROM exercises WHERE id = ?').bind(exercise.exercise_id).first<{ equipment_alternatives: string }>();
    expect(JSON.parse(row!.equipment_alternatives)).toEqual([['rings'], ['suspension_trainer'], []]);
    const upd = await callJson<{ exercise: Ex & { equipment_alternatives: string[][] } }>(client, 'update_custom_exercise', {
      exercise: 'Alt Equipment Row X', equipment_alternatives: [['pull_up_bar']],
    });
    expect(upd.exercise.equipment_alternatives).toEqual([['pull_up_bar']]);
    expect(upd.exercise.equipment).toEqual(['barbell', 'squat_rack']);
    expect(await callError(client, 'create_custom_exercise', { ...base, name: 'Bad Alt X', equipment_alternatives: [['barbel']] })).toMatch(/did you mean 'barbell'/);
  });

  it('validates muscles, equipment, names and reference exercises', async () => {
    const { client } = await setup();
    expect(await callError(client, 'create_custom_exercise', { ...base, primary_muscles: ['hamstring'] })).toMatch(/unknown muscle 'hamstring'; did you mean 'hamstrings'/);
    expect(await callError(client, 'create_custom_exercise', { ...base, equipment: ['barbel'] })).toMatch(/did you mean 'barbell'/);
    expect(await callError(client, 'create_custom_exercise', { ...base, tracking_type: 'reps' })).toMatch(/Input validation error/);
    await callJson(client, 'create_custom_exercise', base);
    expect(await callError(client, 'create_custom_exercise', base)).toMatch(/already exists/);
    const ref = await env.DB.prepare('SELECT id FROM exercises WHERE user_id IS NULL LIMIT 1').first<{ id: string }>();
    expect(await callError(client, 'update_custom_exercise', { exercise: ref!.id, name: 'Mine' })).toMatch(/is a reference exercise/);
    expect(await callError(client, 'delete_custom_exercise', { exercise: 'Zercher Good Mornin' })).toMatch(/did you mean 'Zercher Good Morning X'/);
  });

  it("never touches another user's custom exercises", async () => {
    const a = await setup();
    const b = await setup();
    const { exercise } = await callJson<{ exercise: Ex }>(a.client, 'create_custom_exercise', base);
    expect(await callError(b.client, 'update_custom_exercise', { exercise: exercise.exercise_id, name: 'Stolen' })).toMatch(/not found/);
    expect(await callError(b.client, 'delete_custom_exercise', { exercise: base.name })).toMatch(/not found/);
    expect(await callError(b.client, 'log_workout', { exercises: [{ exercise_id: exercise.exercise_id, sets: [{ weight_kg: 1, reps: 1 }] }] })).toMatch(/not found/);
    const row = await env.DB.prepare('SELECT name, deleted_at FROM exercises WHERE id = ?').bind(exercise.exercise_id).first();
    expect(row).toEqual({ name: base.name, deleted_at: null });
  });
});
