import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

async function setup() {
  const u = await createTestUser(env);
  return { ...u, client: await connectDirect(u.userId) };
}

type Settings = Record<string, unknown> & { equipment_profile_today: unknown; preferences: Record<string, unknown> };

describe('get_settings', () => {
  it("returns every user_settings field and today's equipment profile", async () => {
    const { client } = await setup();
    const s = await callJson<Settings>(client, 'get_settings');
    expect(s).toMatchObject({
      units: 'metric', timezone: 'Australia/Sydney', sex: null, birth_year: null, training_status: 'trained', preferred_training_time: '07:00',
      hr_rest: null, hr_max: null, protein_g_per_kg: 1.6, bar_kg: 20, dumbbell_increment_kg: 2, default_rest_s: 120, preferences: {}, today_profile: null, equipment_profile_today: null,
      cable_increment_kg: null, machine_increment_kg: null,
    });
    expect(s.plates).toContainEqual({ kg: 25, count: 2 });
    expect(s.bands).toContainEqual({ color: 'red', kg: 8 });
  });
});

describe('update_settings', () => {
  it('changes only the fields passed and syncs the row', async () => {
    const { client, userId } = await setup();
    const before = await env.DB.prepare('SELECT server_seq FROM user_settings WHERE id = ?').bind(userId).first<{ server_seq: number }>();
    const res = await callJson<Settings>(client, 'update_settings', {
      units: 'imperial', timezone: 'Europe/London', sex: 'female', birth_year: 1990, training_status: 'untrained',
      preferred_training_time: '18:30', hr_rest: 52, hr_max: 188, protein_g_per_kg: 2.0, bar_kg: 15, dumbbell_increment_kg: 2.5,
      plates: [{ kg: 20, count: 2 }, { kg: 1.25, count: 2 }], bands: [{ color: 'green', kg: 18 }], default_rest_s: 90,
      preferences: { goals: ['front lever'], notes: 'bad knee' },
    });
    expect(res).toMatchObject({
      units: 'imperial', timezone: 'Europe/London', sex: 'female', birth_year: 1990, training_status: 'untrained', preferred_training_time: '18:30',
      hr_rest: 52, hr_max: 188, protein_g_per_kg: 2.0, bar_kg: 15, dumbbell_increment_kg: 2.5, plates: [{ kg: 20, count: 2 }, { kg: 1.25, count: 2 }],
      bands: [{ color: 'green', kg: 18 }], default_rest_s: 90, preferences: { goals: ['front lever'], notes: 'bad knee' },
    });
    const after = await env.DB.prepare('SELECT server_seq, units FROM user_settings WHERE id = ?').bind(userId).first<{ server_seq: number; units: string }>();
    expect(after!.units).toBe('imperial');
    expect(after!.server_seq).toBeGreaterThan(before!.server_seq);

    // Preferences merge; null removes a key; nullable fields clear.
    const merged = await callJson<Settings>(client, 'update_settings', { preferences: { notes: null, days_per_week: 4 }, hr_rest: null, sex: null });
    expect(merged.preferences).toEqual({ goals: ['front lever'], days_per_week: 4 });
    expect(merged).toMatchObject({ hr_rest: null, sex: null, units: 'imperial' });
  });

  it('sets and clears the cable and machine load steps', async () => {
    const { client } = await setup();
    const set = await callJson<Settings>(client, 'update_settings', { cable_increment_kg: 5, machine_increment_kg: 10 });
    expect(set).toMatchObject({ cable_increment_kg: 5, machine_increment_kg: 10 });
    const cleared = await callJson<Settings>(client, 'update_settings', { cable_increment_kg: null });
    expect(cleared).toMatchObject({ cable_increment_kg: null, machine_increment_kg: 10 });
    const get = await callJson<Settings>(client, 'get_settings');
    expect(get).toMatchObject({ cable_increment_kg: null, machine_increment_kg: 10 });
  });

  it('validates every field with an actionable message', async () => {
    const { client } = await setup();
    const cases: [Record<string, unknown>, RegExp][] = [
      [{ timezone: 'Mars/Olympus' }, /timezone 'Mars\/Olympus' is not an IANA time zone/],
      [{ units: 'stone' }, /units/],
      [{ protein_g_per_kg: 3 }, /protein_g_per_kg/],
      [{ protein_g_per_kg: 1.1 }, /protein_g_per_kg/],
      [{ hr_max: 300 }, /hr_max/],
      [{ hr_rest: 20 }, /hr_rest/],
      [{ hr_rest: 110, hr_max: 105 }, /hr_rest .* below hr_max/],
      [{ preferred_training_time: '25:00' }, /preferred_training_time/],
      [{ plates: [{ kg: -5, count: 2 }] }, /plates/],
      [{ plates: [{ kg: 20 }] }, /plates/],
      [{ bands: [{ colour: 'red', kg: 8 }] }, /bands/],
      [{ birth_year: 1800 }, /birth_year/],
      [{ default_rest_s: 5000 }, /default_rest_s/],
      [{ dumbbell_increment_kg: 0 }, /dumbbell_increment_kg/],
      [{ dumbbell_increment_kg: 11 }, /dumbbell_increment_kg/],
      [{ cable_increment_kg: 0 }, /cable_increment_kg/],
      [{ cable_increment_kg: 21 }, /cable_increment_kg/],
      [{ machine_increment_kg: -1 }, /machine_increment_kg/],
      [{}, /pass at least one/],
    ];
    for (const [args, re] of cases) expect(await callError(client, 'update_settings', args), JSON.stringify(args)).toMatch(re);
  });

  it("only ever touches the caller's settings", async () => {
    const a = await setup();
    const b = await setup();
    await callJson(a.client, 'update_settings', { units: 'imperial', timezone: 'Asia/Tokyo' });
    const other = await callJson<Settings>(b.client, 'get_settings');
    expect(other).toMatchObject({ units: 'metric', timezone: 'Australia/Sydney' });
  });
});
