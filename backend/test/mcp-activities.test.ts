import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { loadEngineActivities } from '../src/activities/repo';
import { listActivities } from '../src/activities/service';
import { createTestUser } from './helpers';
import { insertActivity, setHealthSettings } from './health-helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

const NOW = Date.parse('2026-09-30T08:00:00.000Z');

describe('listActivities', () => {
  it('filters by local date in the user time zone and reports SE', async () => {
    const { userId } = await createTestUser(env);
    await setHealthSettings(userId, { timezone: 'Australia/Sydney', sex: 'male', hr_rest: 55, hr_max: 190 });
    // 2026-09-29T15:00Z = 2026-09-30 01:00 in Sydney
    await insertActivity(userId, { id: 'late', started_at: '2026-09-29T15:00:00.000Z', ended_at: '2026-09-29T15:50:00.000Z', distance_m: 10000, hr_avg: 165, ascent_m: 120 });
    await insertActivity(userId, { id: 'swim', type: 'swim', started_at: '2026-09-30T00:00:00.000Z', ended_at: '2026-09-30T00:45:00.000Z', distance_m: 2000 });
    await insertActivity(userId, { id: 'prev', started_at: '2026-09-28T20:00:00.000Z', ended_at: '2026-09-28T20:30:00.000Z' });

    const day = await listActivities(env.DB, userId, '2026-09-30', '2026-09-30', NOW);
    expect(day.map((a) => a.id)).toEqual(['late', 'swim']);
    const run = day[0]!;
    expect(run).toMatchObject({
      type: 'run', local_date: '2026-09-30', duration_min: 50, distance_km: 10, pace_min_per_km: 5,
      load_method: 'trimp', hard_or_long: true, affects_muscles: true,
    });
    expect(run.set_equivalents).toBeCloseTo(4.15, 2); // TRIMP fixture 'male 50 min tempo'
    expect(run.descent_damage_se).toBeCloseTo(0.6, 6); // ascent 120 m used as descent
    expect(day[1]).toMatchObject({ type: 'swim', affects_muscles: false });
    expect((await listActivities(env.DB, userId, '2026-09-29', '2026-09-29', NOW)).map((a) => a.id)).toEqual(['prev']);
  });
});

describe('get_activities MCP tool', () => {
  it('is listed as read-only and returns activities as JSON', async () => {
    const { userId } = await createTestUser(env);
    await setHealthSettings(userId, { timezone: 'UTC' });
    await insertActivity(userId, { id: 'r', started_at: '2026-09-29T20:00:00.000Z', ended_at: '2026-09-29T20:30:00.000Z', distance_m: 5000 });
    const client = await connectDirect(userId);
    const { tools } = await client.listTools();
    expect(tools.find((t) => t.name === 'get_activities')?.annotations?.readOnlyHint).toBe(true);
    const body = await callJson<{ activities: { id: string }[] }>(client, 'get_activities', { from: '2026-09-29', to: '2026-09-29' });
    expect(body.activities.map((a) => a.id)).toEqual(['r']);
    await client.close();
  });

  it('never shows another user\'s activities', async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    await insertActivity(a.userId, { id: 'mine', started_at: '2026-09-29T20:00:00.000Z', ended_at: '2026-09-29T20:30:00.000Z' });
    const client = await connectDirect(b.userId);
    const body = await callJson<{ activities: unknown[] }>(client, 'get_activities', { from: '2026-09-28', to: '2026-09-30' });
    expect(body.activities).toEqual([]);
    await client.close();
  });

  it('returns an actionable error when from > to', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    expect(await callError(client, 'get_activities', { from: '2026-09-30', to: '2026-09-01' })).toContain(
      "'from' (2026-09-30) must be on or before 'to' (2026-09-01)",
    );
    await client.close();
  });

  it('rejects ranges longer than 366 days', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    expect(await callError(client, 'get_activities', { from: '2024-01-01', to: '2026-01-01' })).toContain('366 days');
    await client.close();
  });
});

describe('duplicate activities (v1.1 §2)', () => {
  async function seed() {
    const { userId } = await createTestUser(env);
    await setHealthSettings(userId, { timezone: 'UTC' });
    await insertActivity(userId, {
      id: 'watch', started_at: '2026-09-29T20:00:00.000Z', ended_at: '2026-09-29T20:50:00.000Z', distance_m: 10000,
      meta: { source_name: 'Workout', device_model: 'Watch' },
    });
    await insertActivity(userId, {
      id: 'strava', started_at: '2026-09-29T20:02:00.000Z', ended_at: '2026-09-29T20:52:00.000Z', distance_m: 10000,
      meta: { source_bundle_id: 'com.strava.stravaride', source_name: 'Strava' }, duplicate_of: 'watch',
    });
    return userId;
  }

  it('listActivities leaves duplicates out unless asked, and labels them', async () => {
    const userId = await seed();
    expect((await listActivities(env.DB, userId, '2026-09-29', '2026-09-29', NOW)).map((a) => a.id)).toEqual(['watch']);
    const all = await listActivities(env.DB, userId, '2026-09-29', '2026-09-29', NOW, { includeDuplicates: true });
    expect(all.map((a) => [a.id, a.duplicate_of])).toEqual([['watch', null], ['strava', 'watch']]);
    expect(all[0]!.source_name).toBe('Workout');
    expect(all[1]!.source_name).toBe('Strava');
  });

  it('the engine never loads duplicates (training state, interference)', async () => {
    const userId = await seed();
    expect((await loadEngineActivities(env.DB, userId, NOW)).map((a) => a.id)).toEqual(['watch']);
  });

  it('get_activities takes include_duplicates', async () => {
    const userId = await seed();
    const client = await connectDirect(userId);
    const plain = await callJson<{ activities: { id: string }[] }>(client, 'get_activities', { from: '2026-09-29', to: '2026-09-29' });
    expect(plain.activities.map((a) => a.id)).toEqual(['watch']);
    const all = await callJson<{ activities: { id: string; duplicate_of: string | null }[] }>(
      client, 'get_activities', { from: '2026-09-29', to: '2026-09-29', include_duplicates: true },
    );
    expect(all.activities.map((a) => [a.id, a.duplicate_of])).toEqual([['watch', null], ['strava', 'watch']]);
    await client.close();
  });
});
