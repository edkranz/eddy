import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { loadActivityRows, loadEngineActivities, toEngineActivity, type ActivityRow } from '../src/activities/repo';
import { loadEngineInput } from '../src/engine/load';
import { createTestUser } from './helpers';
import { insertActivity, setHealthSettings } from './health-helpers';

const NOW = Date.parse('2026-09-30T08:00:00.000Z');

function row(overrides: Partial<ActivityRow> = {}): ActivityRow {
  return {
    id: 'a', hk_uuid: 'hk', type: 'run', started_at: '2026-09-29T20:00:00.000Z', ended_at: '2026-09-29T20:50:00.000Z',
    distance_m: 10000, hr_avg: 165, hr_max: 182, ascent_m: 120, descent_m: null, intensity_override: null,
    meta: null, duplicate_of: null,
    ...overrides,
  };
}

describe('toEngineActivity sanitises bad rows', () => {
  it('converts a good row', () => {
    expect(toEngineActivity(row())).toEqual({
      id: 'a', type: 'run', startedAt: Date.parse('2026-09-29T20:00:00.000Z'), endedAt: Date.parse('2026-09-29T20:50:00.000Z'),
      distanceM: 10000, hrAvg: 165, hrMax: 182, ascentM: 120, descentM: null, intensityOverride: null,
    });
  });
  it('maps unknown type to other and unknown override to null', () => {
    const a = toEngineActivity(row({ type: 'kitesurf', intensity_override: 'extreme' }))!;
    expect(a.type).toBe('other');
    expect(a.intensityOverride).toBeNull();
  });
  it('drops rows whose end is before their start or unparsable', () => {
    expect(toEngineActivity(row({ ended_at: '2026-09-29T19:00:00.000Z' }))).toBeNull();
    expect(toEngineActivity(row({ started_at: 'not a date' }))).toBeNull();
  });
  it('nulls non-positive distance and HR, and negative elevation', () => {
    const a = toEngineActivity(row({ distance_m: 0, hr_avg: -1, ascent_m: -5, descent_m: -2 }))!;
    expect([a.distanceM, a.hrAvg, a.ascentM, a.descentM]).toEqual([null, null, null, null]);
  });
});

describe('loadActivityRows skips tombstones and other users', () => {
  it('returns only live rows for the user within the range', async () => {
    const { userId } = await createTestUser(env);
    const other = await createTestUser(env);
    await insertActivity(userId, { id: 'live', started_at: '2026-09-29T20:00:00.000Z', ended_at: '2026-09-29T20:50:00.000Z' });
    await insertActivity(userId, { id: 'gone', started_at: '2026-09-28T20:00:00.000Z', ended_at: '2026-09-28T20:50:00.000Z', deleted_at: '2026-09-29T00:00:00.000Z' });
    await insertActivity(userId, { id: 'old', started_at: '2026-05-01T20:00:00.000Z', ended_at: '2026-05-01T20:50:00.000Z' });
    await insertActivity(other.userId, { id: 'theirs', started_at: '2026-09-29T21:00:00.000Z', ended_at: '2026-09-29T21:50:00.000Z' });
    const rows = await loadActivityRows(env.DB, userId, '2026-07-01T00:00:00.000Z', '2026-09-30T08:00:00.000Z');
    expect(rows.map((r) => r.id)).toEqual(['live']);
    expect((await loadEngineActivities(env.DB, userId, NOW)).map((a) => a.id)).toEqual(['live']);
  });
});

describe('loadEngineInput (M6 fields)', () => {
  it('fills activities and defaults hr_max from birth_year', async () => {
    const { userId } = await createTestUser(env);
    await setHealthSettings(userId, { sex: 'male', birth_year: 1990, hr_rest: 52, hr_max: null });
    await insertActivity(userId, { id: 'r', started_at: '2026-09-29T20:00:00.000Z', ended_at: '2026-09-29T20:50:00.000Z', hr_avg: 160 });
    const input = await loadEngineInput(env.DB, userId, NOW);
    expect(input.activities.map((a) => a.id)).toEqual(['r']);
    expect(input.hrRest).toBe(52);
    expect(input.hrMax).toBeCloseTo(182.8, 6); // 208 - 0.7 x (2026 - 1990)
    expect(input.sex).toBe('male');
  });
});
