import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

async function setup() {
  const u = await createTestUser(env);
  return { ...u, client: await connectDirect(u.userId) };
}

type Profile = { id: string; name: string; equipment: string[]; default_weekdays: number[]; sort: number };
const todaySydney = () => new Intl.DateTimeFormat('en-CA', { timeZone: 'Australia/Sydney' }).format(new Date());

describe('equipment profile tools', () => {
  it('creates, updates and deletes profiles', async () => {
    const { client, userId } = await setup();
    const gym = await callJson<{ equipment_profile: Profile }>(client, 'create_equipment_profile', {
      name: 'Gym', equipment: ['barbell', 'Pull-up bar', 'dumbbells', 'bench'], default_weekdays: [5, 1, 3, 3],
    });
    expect(gym.equipment_profile).toMatchObject({ name: 'Gym', equipment: ['barbell', 'dumbbell', 'bench', 'pull_up_bar'], default_weekdays: [1, 3, 5], sort: 0 });
    const home = await callJson<{ equipment_profile: Profile }>(client, 'create_equipment_profile', { name: 'Home', equipment: ['bodyweight'] });
    expect(home.equipment_profile).toMatchObject({ equipment: [], default_weekdays: [], sort: 1 });

    const upd = await callJson<{ equipment_profile: Profile }>(client, 'update_equipment_profile', { profile: 'home', name: 'Home gym', equipment: ['rings', 'bands'] });
    expect(upd.equipment_profile).toMatchObject({ id: home.equipment_profile.id, name: 'Home gym', equipment: ['bands', 'rings'], default_weekdays: [] });

    const list = await callJson<{ equipment_profiles: Profile[] }>(client, 'list_equipment_profiles');
    expect(list.equipment_profiles.map((p) => p.name)).toEqual(['Gym', 'Home gym']);

    await callJson(client, 'delete_equipment_profile', { profile: gym.equipment_profile.id });
    const row = await env.DB.prepare('SELECT deleted_at, server_seq FROM equipment_profiles WHERE id = ? AND user_id = ?').bind(gym.equipment_profile.id, userId)
      .first<{ deleted_at: string | null; server_seq: number }>();
    expect(row?.deleted_at).not.toBeNull();
    expect(row!.server_seq).toBeGreaterThan(0);
    expect((await callJson<{ equipment_profiles: Profile[] }>(client, 'list_equipment_profiles')).equipment_profiles.map((p) => p.name)).toEqual(['Home gym']);
  });

  it('gives actionable errors', async () => {
    const { client } = await setup();
    await callJson(client, 'create_equipment_profile', { name: 'Gym', equipment: ['barbell'] });
    expect(await callError(client, 'create_equipment_profile', { name: 'gym', equipment: [] })).toMatch(/already exists/);
    expect(await callError(client, 'create_equipment_profile', { name: 'Park', equipment: ['kettlebel'] })).toMatch(/did you mean 'kettlebell'/);
    expect(await callError(client, 'update_equipment_profile', { profile: 'Gim', name: 'x' })).toMatch(/equipment profile 'Gim' not found; available profiles: Gym/);
    expect(await callError(client, 'delete_equipment_profile', { profile: 'nope' })).toMatch(/not found/);
    expect(await callError(client, 'create_equipment_profile', { name: 'Bad days', equipment: [], default_weekdays: [8] })).toMatch(/Input validation error/);
  });

  it("set_today_equipment_profile writes today_profile and drives equipment_profile_today", async () => {
    const { client, userId } = await setup();
    const gym = (await callJson<{ equipment_profile: Profile }>(client, 'create_equipment_profile', { name: 'Gym', equipment: ['barbell'] })).equipment_profile;
    const res = await callJson<{ today_profile: { date: string; profile_id: string }; equipment_profile_today: { id: string; name: string; source: string } }>(
      client, 'set_today_equipment_profile', { profile: 'Gym' });
    expect(res.today_profile).toEqual({ date: todaySydney(), profile_id: gym.id });
    expect(res.equipment_profile_today).toEqual({ id: gym.id, name: 'Gym', source: 'picked' });
    const state = await callJson<{ equipment_profile_today: string | null }>(client, 'get_training_state');
    expect(state.equipment_profile_today).toBe(gym.id);
    const stored = await env.DB.prepare('SELECT today_profile FROM user_settings WHERE id = ?').bind(userId).first<{ today_profile: string }>();
    expect(JSON.parse(stored!.today_profile)).toEqual({ date: todaySydney(), profile_id: gym.id });

    const cleared = await callJson<{ today_profile: unknown; equipment_profile_today: unknown }>(client, 'set_today_equipment_profile', { profile: null });
    expect(cleared).toMatchObject({ today_profile: null, equipment_profile_today: null });
    expect(await callError(client, 'set_today_equipment_profile', { profile: 'Moon' })).toMatch(/available profiles: Gym/);
    expect(await callError(client, 'set_today_equipment_profile', { profile: 'Gym', date: '2026-02-30' })).toMatch(/date/);
  });

  it("never sees or changes another user's profiles", async () => {
    const a = await setup();
    const b = await setup();
    const gym = (await callJson<{ equipment_profile: Profile }>(a.client, 'create_equipment_profile', { name: 'Gym', equipment: ['barbell'] })).equipment_profile;
    expect(await callError(b.client, 'update_equipment_profile', { profile: gym.id, name: 'Mine' })).toMatch(/not found/);
    expect(await callError(b.client, 'delete_equipment_profile', { profile: gym.id })).toMatch(/not found/);
    expect(await callError(b.client, 'set_today_equipment_profile', { profile: gym.id })).toMatch(/not found/);
    expect((await callJson<{ equipment_profiles: Profile[] }>(b.client, 'list_equipment_profiles')).equipment_profiles).toEqual([]);
    const row = await env.DB.prepare('SELECT name, deleted_at FROM equipment_profiles WHERE id = ?').bind(gym.id).first();
    expect(row).toEqual({ name: 'Gym', deleted_at: null });
  });
});
