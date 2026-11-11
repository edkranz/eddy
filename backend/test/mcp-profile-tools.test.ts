import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertEquipmentProfile, setUserSettings } from './m4-fixtures';

describe('list_equipment_profiles', () => {
  it("returns the user's profiles with equipment", async () => {
    const { userId } = await createTestUser(env);
    const gym = await insertEquipmentProfile(userId, { name: 'Gym', equipment: ['barbell', 'cable'], defaultWeekdays: [1, 3, 5] });
    const client = await connectDirect(userId);
    const r = await callJson<{ equipment_profiles: { id: string; name: string; equipment: string[]; default_weekdays: number[] }[] }>(client, 'list_equipment_profiles');
    expect(r.equipment_profiles).toEqual([{ id: gym, name: 'Gym', equipment: ['barbell', 'cable'], default_weekdays: [1, 3, 5], available_loads: { stacks: [], dumbbells_kg: [] } }]);
  });
});

describe('set_training_preferences', () => {
  it('merges preferences, sets the training time and syncs the row', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { goals: ['planche'], notes: 'old' } });
    const before = await env.DB.prepare('SELECT server_seq FROM user_settings WHERE id = ?').bind(userId).first<{ server_seq: number }>();
    const client = await connectDirect(userId);
    const r = await callJson<{ preferences: Record<string, unknown>; preferred_training_time: string }>(client, 'set_training_preferences', {
      days_per_week: 4, notes: 'Mornings only', preferred_training_time: '06:15',
    });
    expect(r.preferences).toEqual({ goals: ['planche'], notes: 'Mornings only', days_per_week: 4 });
    expect(r.preferred_training_time).toBe('06:15');
    const after = await env.DB.prepare('SELECT server_seq, preferred_training_time FROM user_settings WHERE id = ?').bind(userId).first<{ server_seq: number; preferred_training_time: string }>();
    expect(after?.preferred_training_time).toBe('06:15');
    expect(after!.server_seq).toBeGreaterThan(before!.server_seq);
  });

  it('stores coach_notes up to 3000 characters and rejects more', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { notes: 'short' } });
    const client = await connectDirect(userId);
    const long = 'Pull-ups: sets of 5, never to failure. '.repeat(75).slice(0, 3000); // over the 2000-ish notes a day-to-day edit needs
    const r = await callJson<{ preferences: Record<string, unknown> }>(client, 'set_training_preferences', { coach_notes: long });
    expect(r.preferences).toEqual({ notes: 'short', coach_notes: long });
    expect(await callError(client, 'set_training_preferences', { coach_notes: 'x'.repeat(3001) })).toMatch(/3000/);
  });

  it('explains empty calls, bad times and missing settings', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId);
    const client = await connectDirect(userId);
    expect(await callError(client, 'set_training_preferences', {})).toMatch(/pass at least one of/);
    expect(await callError(client, 'set_training_preferences', { preferred_training_time: '7am' })).toMatch(/HH:MM/);
    await env.DB.prepare('DELETE FROM user_settings WHERE id = ?').bind(userId).run();
    expect(await callError(client, 'set_training_preferences', { notes: 'x' })).toMatch(/open the Eddy app once/);
  });
});
