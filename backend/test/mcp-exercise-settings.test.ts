import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { loadExerciseSettingsMap } from '../src/exercises/settings';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { seedTestExercises } from './m4-fixtures';

async function setup() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  return { ...u, ex, client: await connectDirect(u.userId) };
}

type Row = {
  exercise_id: string; reps_min: number | null; reps_max: number | null; load_increment_kg: number | null;
  ignore_next_target: boolean; suppress_warnings: string[]; preference: 'avoid' | 'prefer' | null;
  max_test_interval_days: number | null; reason: string | null;
};
type SetResult = { settings: Row | null; deleted?: boolean };
type GetResult = { exercise_settings: Row[] };

const liveCount = async (userId: string, exerciseId: string) =>
  (await env.DB.prepare('SELECT COUNT(*) AS n FROM user_exercise_settings WHERE user_id = ? AND exercise_id = ? AND deleted_at IS NULL').bind(userId, exerciseId).first<{ n: number }>())!.n;

describe('exercise settings tools', () => {
  it('sets and reads a rep range and load step', async () => {
    const { client, ex, userId } = await setup();
    const set = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_min: 6, reps_max: 10, load_increment_kg: 1.25 });
    expect(set.settings).toMatchObject({ exercise_id: ex.bench, reps_min: 6, reps_max: 10, load_increment_kg: 1.25, ignore_next_target: false, suppress_warnings: [], preference: null });
    // Only the fields passed change; a second call merges and keeps one live row.
    const merged = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.bench, preference: 'prefer', max_test_interval_days: 14 });
    expect(merged.settings).toMatchObject({ reps_min: 6, reps_max: 10, load_increment_kg: 1.25, preference: 'prefer', max_test_interval_days: 14 });
    expect(await liveCount(userId, ex.bench)).toBe(1);

    const all = await callJson<GetResult>(client, 'get_exercise_settings');
    expect(all.exercise_settings.map((r) => r.exercise_id)).toEqual([ex.bench]);
    expect((await callJson<GetResult>(client, 'get_exercise_settings', { exercise_id: ex.bench })).exercise_settings[0]).toMatchObject({ reps_min: 6, preference: 'prefer' });
    expect((await callJson<GetResult>(client, 'get_exercise_settings', { exercise_id: ex.squat })).exercise_settings).toEqual([]);
  });

  it('writes a synced row the phone can pull', async () => {
    const { client, ex, userId } = await setup();
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_min: 5 });
    const row = await env.DB.prepare('SELECT server_seq, updated_at FROM user_exercise_settings WHERE user_id = ? AND exercise_id = ?').bind(userId, ex.bench).first<{ server_seq: number; updated_at: string }>();
    expect(row!.server_seq).toBeGreaterThan(0);
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_max: 9 });
    const again = await env.DB.prepare('SELECT server_seq FROM user_exercise_settings WHERE user_id = ? AND exercise_id = ?').bind(userId, ex.bench).first<{ server_seq: number }>();
    expect(again!.server_seq).toBeGreaterThan(row!.server_seq);
  });

  it('ignores the next target and suppresses a warning, with a reason', async () => {
    const { client, ex } = await setup();
    const res = await callJson<SetResult>(client, 'set_exercise_settings', {
      exercise_id: ex.squat, ignore_next_target: true, suppress_warnings: ['e1rm_stall'], reason: 'Athlete confirmed: returning from a layoff, loads are deliberately light',
    });
    expect(res.settings).toMatchObject({ ignore_next_target: true, suppress_warnings: ['e1rm_stall'], reason: 'Athlete confirmed: returning from a layoff, loads are deliberately light' });
  });

  it('rejects suppress_warnings without reason', async () => {
    const { client, ex, userId } = await setup();
    expect(await callError(client, 'set_exercise_settings', { exercise_id: ex.bench, suppress_warnings: ['rir_drift'] })).toMatch(/reason is required/);
    expect(await callError(client, 'set_exercise_settings', { exercise_id: ex.bench, ignore_next_target: true, reason: '  ' })).toMatch(/reason is required/);
    expect(await liveCount(userId, ex.bench)).toBe(0);
  });

  it('rejects under_recovered in suppress_warnings', async () => {
    const { client, ex } = await setup();
    expect(await callError(client, 'set_exercise_settings', { exercise_id: ex.bench, suppress_warnings: ['under_recovered'], reason: 'x' })).toMatch(/Input validation error|invalid/i);
  });

  it('rejects an inverted rep range and an out-of-range interval, also against stored values', async () => {
    const { client, ex } = await setup();
    expect(await callError(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_min: 10, reps_max: 6 })).toMatch(/reps_min must not exceed reps_max/);
    expect(await callError(client, 'set_exercise_settings', { exercise_id: ex.bench, max_test_interval_days: 3 })).toMatch(/Input validation error|invalid/i);
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_min: 6, reps_max: 8 });
    expect(await callError(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_max: 4 })).toMatch(/reps_min must not exceed reps_max/);
    expect(await callError(client, 'set_exercise_settings', { exercise_id: ex.bench })).toMatch(/pass at least one/);
  });

  it('does not reuse a stale reason for a later suppression', async () => {
    const { client, ex } = await setup();
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.squat, reps_min: 5 });
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.squat, suppress_warnings: ['e1rm_stall'], reason: 'Athlete confirmed: returning from a layoff' });
    const off = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.squat, suppress_warnings: [] });
    expect(off.settings).toMatchObject({ reps_min: 5, suppress_warnings: [], reason: null });
    expect(await callError(client, 'set_exercise_settings', { exercise_id: ex.squat, suppress_warnings: ['rir_drift'] })).toMatch(/athlete's confirmation and a reason/);
    expect(await callError(client, 'set_exercise_settings', { exercise_id: ex.squat, ignore_next_target: true })).toMatch(/athlete's confirmation and a reason/);
  });

  it('adding a second code needs a new reason', async () => {
    const { client, ex } = await setup();
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.squat, suppress_warnings: ['e1rm_stall'], reason: 'Athlete confirmed: deliberate light block' });
    expect(await callError(client, 'set_exercise_settings', { exercise_id: ex.squat, suppress_warnings: ['e1rm_stall', 'rir_drift'] })).toMatch(/athlete's confirmation and a reason/);
    const ok = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.squat, suppress_warnings: ['e1rm_stall', 'rir_drift'], reason: 'Athlete confirmed: RIR is hard to judge on this lift' });
    expect(ok.settings).toMatchObject({ suppress_warnings: ['e1rm_stall', 'rir_drift'], reason: 'Athlete confirmed: RIR is hard to judge on this lift' });
    // Removing a code adds no new decision, so it needs no reason and keeps the stored one.
    const less = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.squat, suppress_warnings: ['rir_drift'] });
    expect(less.settings).toMatchObject({ suppress_warnings: ['rir_drift'], reason: 'Athlete confirmed: RIR is hard to judge on this lift' });
  });

  it('turning both switches off clears the reason', async () => {
    const { client, ex } = await setup();
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.squat, reps_min: 4, ignore_next_target: true, suppress_warnings: ['no_deload_8w'], reason: 'Athlete confirmed: peaking block' });
    const half = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.squat, ignore_next_target: false });
    expect(half.settings).toMatchObject({ suppress_warnings: ['no_deload_8w'], reason: 'Athlete confirmed: peaking block' });
    const off = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.squat, suppress_warnings: [] });
    expect(off.settings).toMatchObject({ reps_min: 4, ignore_next_target: false, reason: null });
  });

  it('dedupes suppress codes', async () => {
    const { client, ex } = await setup();
    const res = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.squat, suppress_warnings: ['rir_drift', 'rir_drift', 'e1rm_stall'], reason: 'Athlete confirmed: noisy RIR' });
    expect(res.settings!.suppress_warnings).toEqual(['rir_drift', 'e1rm_stall']);
  });

  it('trims the reason', async () => {
    const { client, ex } = await setup();
    const res = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.squat, ignore_next_target: true, reason: '  Athlete confirmed: rehab  ' });
    expect(res.settings!.reason).toBe('Athlete confirmed: rehab');
  });

  it('clearing every field deletes the row', async () => {
    const { client, ex, userId } = await setup();
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_min: 6, preference: 'avoid', suppress_warnings: ['equipment_missing'], reason: 'No bench at the gym' });
    const part = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_min: null, suppress_warnings: [] });
    expect(part.settings).toMatchObject({ reps_min: null, preference: 'avoid', suppress_warnings: [] });
    const cleared = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.bench, preference: null });
    expect(cleared.settings).toBeNull();
    expect(cleared.deleted).toBe(true);
    expect(await liveCount(userId, ex.bench)).toBe(0);
    const tomb = await env.DB.prepare('SELECT deleted_at, server_seq FROM user_exercise_settings WHERE user_id = ? AND exercise_id = ?').bind(userId, ex.bench).first<{ deleted_at: string | null; server_seq: number }>();
    expect(tomb!.deleted_at).not.toBeNull();
    expect((await callJson<GetResult>(client, 'get_exercise_settings')).exercise_settings).toEqual([]);
    // A new row for the same exercise is allowed after the tombstone (the unique index covers live rows only).
    const again = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_max: 12 });
    expect(again.settings).toMatchObject({ reps_max: 12 });
    expect(await liveCount(userId, ex.bench)).toBe(1);
  });

  it('clearing a field on an exercise with no row is a no-op', async () => {
    const { client, ex } = await setup();
    const res = await callJson<SetResult>(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_min: null });
    expect(res.settings).toBeNull();
  });

  it('unknown exercise_id is a 400 with a did-you-mean', async () => {
    const { client, ex } = await setup();
    const msg = await callError(client, 'set_exercise_settings', { exercise_id: ex.bench.slice(0, -1), reps_min: 5 });
    expect(msg).toMatch(/not found; did you mean/);
    expect(await callError(client, 'get_exercise_settings', { exercise_id: 'zzzz-nothing' })).toMatch(/not found/);
  });

  it("accepts the user's own custom exercise and never shows another user's settings", async () => {
    const a = await setup();
    const b = await setup();
    const { exercise } = await callJson<{ exercise: { exercise_id: string } }>(a.client, 'create_custom_exercise', {
      name: 'Zercher Good Morning Z', category: 'strength', tracking_type: 'weight_reps', equipment: ['barbell'], primary_muscles: ['hamstrings'],
    });
    await callJson(a.client, 'set_exercise_settings', { exercise_id: exercise.exercise_id, reps_min: 5 });
    await callJson(a.client, 'set_exercise_settings', { exercise_id: a.ex.bench, reps_min: 6 });
    expect(await callError(b.client, 'set_exercise_settings', { exercise_id: exercise.exercise_id, reps_min: 5 })).toMatch(/not found/);
    expect((await callJson<GetResult>(b.client, 'get_exercise_settings')).exercise_settings).toEqual([]);
    expect((await callJson<GetResult>(a.client, 'get_exercise_settings')).exercise_settings).toHaveLength(2);
  });

  it('loadExerciseSettingsMap returns live rows keyed by exercise in camelCase', async () => {
    const { client, ex, userId } = await setup();
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_min: 6, load_increment_kg: 2.5, preference: 'prefer' });
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.squat, reps_min: 4 });
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.squat, reps_min: null });
    const map = await loadExerciseSettingsMap(env.DB, userId);
    expect([...map.keys()]).toEqual([ex.bench]);
    expect(map.get(ex.bench)).toEqual({
      exerciseId: ex.bench, repsMin: 6, repsMax: null, loadIncrementKg: 2.5, ignoreNextTarget: false, suppressWarnings: [],
      preference: 'prefer', maxTestIntervalDays: null, reason: null,
      athleteNote: null, athleteNoteAt: null, athleteNoteAckAt: null,
    });
  });

  it('descriptions tell the coach to confirm with the athlete and list the suppressible codes', async () => {
    const { client } = await setup();
    const tool = (await client.listTools()).tools.find((t) => t.name === 'set_exercise_settings')!;
    expect(tool.description).toMatch(/athlete's confirmation/);
    expect(tool.description).toMatch(/reason naming why/);
    for (const code of ['equipment_missing', 'e1rm_stall', 'rir_drift', 'no_deload_8w']) expect(tool.description).toContain(code);
    expect((await client.listTools()).tools.find((t) => t.name === 'get_exercise_settings')?.annotations?.readOnlyHint).toBe(true);
  });

  it('get_training_state returns exercise_settings', async () => {
    const { client, ex } = await setup();
    expect((await callJson<{ exercise_settings: Row[] }>(client, 'get_training_state')).exercise_settings).toEqual([]);
    await callJson(client, 'set_exercise_settings', { exercise_id: ex.bench, reps_min: 6, reps_max: 10 });
    const state = await callJson<{ exercise_settings: Row[] }>(client, 'get_training_state');
    expect(state.exercise_settings).toHaveLength(1);
    expect(state.exercise_settings[0]).toMatchObject({ exercise_id: ex.bench, reps_min: 6, reps_max: 10 });
  });
});
